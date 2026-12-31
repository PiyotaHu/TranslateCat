import Foundation

protocol AliyunTranslatorDelegate: AnyObject {
    func onSourceTranscript(direction: Direction, text: String, isFinal: Bool)
    func onTranslationDelta(direction: Direction, delta: String, reset: Bool)
    func onTranslationDone(direction: Direction)
    func onAudioDelta(direction: Direction, pcm24k: Data)
    func onError(_ message: String)
}

/// Unified Alibaba Cloud DashScope client matching Android `v0.5.0`:
/// - Default `funAsrTurbo`: raw binary `fun-asr-realtime` + warm SSE `qwen-mt-flash` + persistent `qwen3-tts-flash-realtime`
/// - Transparent auto-reconnect whenever a task finishes or times out
final class AliyunClient {
    private let config: TranslatorConfig
    private let direction: Direction
    private weak var delegate: AliyunTranslatorDelegate?

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: cfg)
    }()

    private var asrTask: URLSessionWebSocketTask?
    private var ttsTask: URLSessionWebSocketTask?
    private var asrReady = false
    private var asrConnecting = false
    private var ttsReady = false
    private var manuallyClosed = false
    private var taskId = ""
    private var lastReconnect = Date.distantPast
    private var lastPreviewMs = Date.distantPast
    private var lastPreviewText = ""
    private var streamGen = 0
    private var pendingAudio: [Data] = [] // Real PCM buffer while WebSocket handshakes so zero opening syllables drop!
    private let lock = NSLock()

    var isConnected: Bool { asrReady && asrTask != nil }

    init(config: TranslatorConfig, direction: Direction, delegate: AliyunTranslatorDelegate) {
        self.config = config
        self.direction = direction
        self.delegate = delegate
    }

    func connect() {
        disconnect()
        manuallyClosed = false
        asrConnecting = true
        lastReconnect = Date()
        Task.detached { [weak self] in await self?.prewarmMT() }
        if direction == .meToThem {
            ensureTTSSocket()
        }

        let url = config.region.inferenceWsUrl()
        var req = URLRequest(url: url)
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        let ws = session.webSocketTask(with: req)
        asrTask = ws
        taskId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))
        ws.resume()

        var parameters: [String: Any] = [
            "format": "pcm",
            "sample_rate": 16_000,
            "semantic_punctuation_enabled": false,
            "max_sentence_silence": 250,
        ]
        // Only hint "zh" on outbound PTT; omit hints on THEM_TO_ME so EN is never biased into DE.
        if direction == .meToThem {
            parameters["language_hints"] = ["zh"]
        }

        let start: [String: Any] = [
            "header": ["action": "run-task", "task_id": taskId, "streaming": "duplex"],
            "payload": [
                "task_group": "audio",
                "task": "asr",
                "function": "recognition",
                "model": "fun-asr-realtime",
                "parameters": parameters,
                "input": [:] as [String: Any],
            ],
        ]
        sendJSON(ws, start)
        receiveLoop(ws)
    }

    func sendAudioChunk(_ pcm16k: Data) {
        guard !pcm16k.isEmpty else { return }
        guard let ws = asrTask, asrReady else {
            // Buffer REAL opening audio while connecting so pressing Mic captures from millisecond 0!
            lock.lock()
            if pendingAudio.count < 100 { // up to 4 s @ 40 ms
                pendingAudio.append(pcm16k)
            }
            lock.unlock()
            if !manuallyClosed && !asrConnecting && asrTask == nil && Date().timeIntervalSince(lastReconnect) > 1.0 {
                lastReconnect = Date()
                connect()
            }
            return
        }
        ws.send(.data(pcm16k)) { _ in }
    }

    func cancelActive() {
        lock.lock()
        streamGen += 1
        lock.unlock()
    }

    func disconnect() {
        let wasReady = asrReady
        let oldWs = asrTask
        manuallyClosed = true
        asrReady = false
        asrConnecting = false
        ttsReady = false
        asrTask = nil
        cancelActive()
        lock.lock()
        pendingAudio.removeAll()
        lock.unlock()
        if let ws = oldWs {
            if wasReady {
                let finish: [String: Any] = [
                    "header": ["action": "finish-task", "task_id": taskId, "streaming": "duplex"],
                    "payload": ["input": [:] as [String: Any]],
                ]
                sendJSON(ws, finish)
            }
            ws.cancel(with: .normalClosure, reason: nil)
        }
        ttsTask?.cancel(with: .normalClosure, reason: nil)
        ttsTask = nil
    }

    private func receiveLoop(_ ws: URLSessionWebSocketTask) {
        ws.receive { [weak self] result in
            guard let self, self.asrTask === ws else { return }
            switch result {
            case .success(let message):
                if case .string(let text) = message {
                    self.handleASREvent(ws, text)
                }
                if self.asrTask === ws {
                    self.receiveLoop(ws)
                }
            case .failure(let error):
                self.asrReady = false
                self.asrConnecting = false
                self.asrTask = nil
                if !self.manuallyClosed {
                    self.delegate?.onError("ASR 连接中断：\(error.localizedDescription)")
                }
            }
        }
    }

    private func handleASREvent(_ ws: URLSessionWebSocketTask, _ raw: String) {
        guard self.asrTask === ws else { return }
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let header = json["header"] as? [String: Any],
              let event = header["event"] as? String
        else { return }

        switch event {
        case "task-started":
            asrConnecting = false
            asrReady = true
            // Flush every buffered opening syllable straight into ASR immediately!
            lock.lock()
            let buffered = pendingAudio
            pendingAudio.removeAll()
            lock.unlock()
            for chunk in buffered {
                ws.send(.data(chunk)) { _ in }
            }
        case "result-generated":
            guard let payload = json["payload"] as? [String: Any],
                  let output = payload["output"] as? [String: Any],
                  let sentence = output["sentence"] as? [String: Any],
                  let text = (sentence["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { return }
            let isEnd = (sentence["sentence_end"] as? Bool) ?? false
            if isEnd {
                lastPreviewText = ""
                // Skip 1-char / digit-only noise clicks (e.g., "7", ".") so they don't trigger MT 400 errors
                guard text.count >= 2, text.contains(where: { $0.isLetter }) else { return }
                delegate?.onSourceTranscript(direction: direction, text: text, isFinal: true)
                Task.detached { [weak self] in
                    await self?.streamTranslate(text, isFinal: true)
                }
            } else {
                guard text.contains(where: { $0.isLetter }) else { return }
                delegate?.onSourceTranscript(direction: direction, text: text, isFinal: false)
                let now = Date()
                if text.count >= 2 && (text.count - lastPreviewText.count >= 2 || now.timeIntervalSince(lastPreviewMs) >= 0.28) {
                    lastPreviewMs = now
                    lastPreviewText = text
                    Task.detached { [weak self] in
                        await self?.streamTranslate(text, isFinal: false)
                    }
                }
            }
        case "task-finished":
            asrReady = false
            asrConnecting = false
            asrTask = nil
        case "task-failed":
            asrReady = false
            asrConnecting = false
            asrTask = nil
            let errMsg = (header["error_message"] as? String) ?? "识别失败"
            let lower = errMsg.lowercased()
            // DashScope closes idle ASR tasks after ~23s of silence; reconnect silently next speech!
            let isIdleTimeout = lower.contains("timeout") || lower.contains("idle") || lower.contains("finish-task")
            if !manuallyClosed && !isIdleTimeout {
                delegate?.onError("ASR 错误：\(errMsg)")
            }
        default:
            break
        }
    }

    private func streamTranslate(_ sourceText: String, isFinal: Bool) async {
        lock.lock()
        streamGen += 1
        let myGen = streamGen
        lock.unlock()

        let targetName = direction == .themToMe ? "Chinese" : config.targetLang.mtName
        let url = config.region.chatCompletionsUrl(customBase: config.customBaseUrl, workspaceId: config.workspaceId)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "qwen-mt-flash",
            "stream": true,
            "messages": [["role": "user", "content": sourceText]],
            "translation_options": ["source_lang": "auto", "target_lang": targetName],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        var full = ""
        var firstDelta = true
        do {
            let (bytes, response) = try await session.bytes(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                if isFinal && sourceText.count >= 3 && code != 400 {
                    delegate?.onError("翻译请求失败 (HTTP \(code))")
                }
                return
            }
            for try await line in bytes.lines {
                lock.lock()
                let valid = (streamGen == myGen)
                lock.unlock()
                if !valid { return }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let d = payload.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let choices = obj["choices"] as? [[String: Any]],
                      let deltaObj = choices.first?["delta"] as? [String: Any],
                      let delta = deltaObj["content"] as? String,
                      !delta.isEmpty
                else { continue }
                full += delta
                delegate?.onTranslationDelta(direction: direction, delta: delta, reset: firstDelta)
                firstDelta = false
            }
        } catch {
            if isFinal { delegate?.onError("翻译失败：\(error.localizedDescription)") }
            return
        }

        lock.lock()
        let stillValid = (streamGen == myGen)
        lock.unlock()
        guard isFinal && stillValid && !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        delegate?.onTranslationDone(direction: direction)
        if direction == .meToThem {
            synthesizeTTS(full.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func prewarmMT() async {
        let url = config.region.chatCompletionsUrl(customBase: config.customBaseUrl, workspaceId: config.workspaceId)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "qwen-mt-flash",
            "messages": [["role": "user", "content": "Hi"]],
            "translation_options": ["source_lang": "auto", "target_lang": "Chinese"],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await session.data(for: req)
    }

    private func ensureTTSSocket() {
        if ttsTask != nil && ttsReady { return }
        let url = config.region.realtimeWsUrl(model: "qwen3-tts-flash-realtime", workspaceId: config.workspaceId)
        var req = URLRequest(url: url)
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        if !config.workspaceId.isEmpty {
            req.setValue(config.workspaceId, forHTTPHeaderField: "X-DashScope-WorkSpace")
        }
        let ws = session.webSocketTask(with: req)
        ttsTask = ws
        ws.resume()
        sendJSON(ws, [
            "event_id": "evt_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))",
            "type": "session.update",
            "session": [
                "voice": config.ttsVoice.voiceId,
                "instructions": "Speak calmly, steadily, and naturally in a composed, polite tone. Do not sound overly excited.",
                "mode": "commit",
                "language_type": "Auto",
                "response_format": "pcm",
                "sample_rate": 24_000,
            ],
        ])
        ttsReady = true
        ttsReceiveLoop(ws)
    }

    private func ttsReceiveLoop(_ ws: URLSessionWebSocketTask) {
        ws.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let msg):
                if case .string(let text) = msg,
                   let data = text.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   (obj["type"] as? String) == "response.audio.delta",
                   let b64 = obj["delta"] as? String,
                   let pcm = Data(base64Encoded: b64) {
                    self.delegate?.onAudioDelta(direction: self.direction, pcm24k: pcm)
                }
                if self.ttsTask === ws {
                    self.ttsReceiveLoop(ws)
                }
            case .failure:
                self.ttsReady = false
                self.ttsTask = nil
            }
        }
    }

    private func synthesizeTTS(_ text: String) {
        ensureTTSSocket()
        guard let ws = ttsTask else { return }
        sendJSON(ws, ["event_id": "evt_\(UUID().uuidString)", "type": "input_text_buffer.append", "text": text])
        sendJSON(ws, ["event_id": "evt_\(UUID().uuidString)", "type": "input_text_buffer.commit"])
    }

    private func sendJSON(_ ws: URLSessionWebSocketTask, _ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let str = String(data: data, encoding: .utf8)
        else { return }
        ws.send(.string(str)) { _ in }
    }
}
