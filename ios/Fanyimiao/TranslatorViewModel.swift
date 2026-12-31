import AVFoundation
import Foundation
import SwiftUI

@MainActor
final class TranslatorViewModel: ObservableObject, AliyunTranslatorDelegate {
    @Published var config: TranslatorConfig
    @Published var isListeningThem = false
    @Published var isSpeakingMe = false
    @Published var themZhHistory: [String] = []
    @Published var themZhCurrent = ""
    @Published var themSourcePreview = ""
    @Published var meTranslatedText = ""
    @Published var meOriginalText = ""
    @Published var canReplayLastOutbound = false
    @Published var connectionError: String?
    @Published var audioLevel: Float = 0
    @Published var waveBars: [Float] = Array(repeating: 0, count: 7)

    private let settings = KeychainSettings()
    private let audio = AudioEngine()
    private var inboundClient: AliyunClient?
    private var outboundClient: AliyunClient?
    private var activeDirection: Direction = .themToMe
    private var userPausedThem = true // Default top card OFF on cold launch until user taps Play
    private var echoGuardUntil = Date.distantPast
    private var releaseTask: Task<Void, Never>?
    private var guardTask: Task<Void, Never>?
    private var inboundGateOpenUntil = Date.distantPast
    private var inboundSilenceTailLeft = 0
    private let silenceChunk = Data(count: 1280)

    // Local 3-turn WAV cache for instant zero-cost replay of what I just said
    private var currentOutboundPcm = Data()
    private var lastOutboundWavURL: URL?
    private var wavFlushTask: Task<Void, Never>?
    private let maxCachedWavs = 3
    private var ttsCacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tts_history", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        let loaded = settings.load()
        self.config = loaded
        audio.denoiseEnabled = loaded.enhancedDenoise
    }

    func requestPermissionAndStart() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            guard granted else { return }
            // Pre-warm audio DSP session ONCE (NO mic recording / NO orange dot while idle!)
            // so pressing the bottom Mic button begins REAL recording in ~20 ms.
            self?.audio.prewarmSession()
        }
    }

    func saveConfig(_ newConfig: TranslatorConfig) {
        let needsReconnect = config.apiKey != newConfig.apiKey ||
            config.region != newConfig.region ||
            config.workspaceId != newConfig.workspaceId ||
            config.customBaseUrl != newConfig.customBaseUrl ||
            config.modelProfile != newConfig.modelProfile ||
            config.ttsVoice != newConfig.ttsVoice
        config = newConfig
        settings.save(newConfig)
        audio.denoiseEnabled = newConfig.enhancedDenoise
        connectionError = nil
        if needsReconnect {
            disconnectAll()
            if newConfig.isConfigured && !userPausedThem {
                startListeningThem()
            }
        }
    }

    func setTargetLang(_ lang: TargetLang) {
        guard config.targetLang != lang else { return }
        config.targetLang = lang
        settings.save(config)
        outboundClient?.disconnect()
        outboundClient = nil
        if config.isConfigured {
            outboundClient = AliyunClient(config: config, direction: .meToThem, delegate: self)
            outboundClient?.connect()
        }
    }

    func toggleListenThem() {
        guard config.isConfigured else {
            connectionError = "请先在右上角设置中填写 API Key"
            return
        }
        releaseTask?.cancel()
        if isListeningThem && !isSpeakingMe {
            userPausedThem = true
            audio.stopCapture()
            audio.flushPlayback()
            isListeningThem = false
            audioLevel = 0
            waveBars = Array(repeating: 0, count: 7)
        } else {
            userPausedThem = false
            startListeningThem()
        }
    }

    func pauseForOpenEye() {
        releaseTask?.cancel()
        guardTask?.cancel()
        audio.stopCapture()
        audio.flushPlayback()
        isListeningThem = false
        isSpeakingMe = false
        audioLevel = 0
        waveBars = Array(repeating: 0, count: 7)
    }

    func resumeAfterOpenEye() {
        guard config.isConfigured, !userPausedThem else { return }
        if inboundClient?.isConnected == false { inboundClient?.connect() }
        if outboundClient?.isConnected == false { outboundClient?.connect() }
        startListeningThem()
    }

    func pauseForBackground() {
        releaseTask?.cancel()
        guardTask?.cancel()
        audio.stopCapture()
        audio.flushPlayback()
        isListeningThem = false
        isSpeakingMe = false
        audioLevel = 0
        waveBars = Array(repeating: 0, count: 7)
    }

    func onPressSpeakMe() {
        guard config.isConfigured else {
            connectionError = "请先在右上角设置中填写 API Key"
            return
        }
        // Frame-0 instant visual state so ripples & mic scale NEVER wait for audio hardware!
        isSpeakingMe = true
        isListeningThem = false
        meTranslatedText = ""
        meOriginalText = ""
        currentOutboundPcm.removeAll(keepingCapacity: true)
        wavFlushTask?.cancel()
        canReplayLastOutbound = false
        connectionError = nil

        releaseTask?.cancel()
        guardTask?.cancel()
        audio.flushPlayback()
        echoGuardUntil = .distantPast
        activeDirection = .meToThem
        ensureCapture()
        if outboundClient == nil {
            outboundClient = AliyunClient(config: config, direction: .meToThem, delegate: self)
            outboundClient?.connect()
        } else if outboundClient?.isConnected == false {
            outboundClient?.connect()
        }
    }

    func onReleaseSpeakMe() {
        guard isSpeakingMe else { return }
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            let silence = Data(count: 1280) // 40 ms PCM16 silence
            for _ in 0..<9 {
                guard !Task.isCancelled else { return }
                self?.outboundClient?.sendAudioChunk(silence)
                do {
                    try await Task.sleep(nanoseconds: 30_000_000)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.isSpeakingMe = false
            if self.userPausedThem {
                // Respect user's explicit pause on the top card; stop mic while letting outbound TTS finish!
                self.audio.stopCapture()
                self.isListeningThem = false
                self.audioLevel = 0
                self.waveBars = Array(repeating: 0, count: 7)
            } else {
                // Return to listening top card WITHOUT flushing outbound DE/EN TTS playback
                self.activeDirection = .themToMe
                self.isListeningThem = true
            }
        }
    }

    private func startListeningThem() {
        activeDirection = .themToMe
        if inboundClient == nil {
            inboundClient = AliyunClient(config: config, direction: .themToMe, delegate: self)
            inboundClient?.connect()
        }
        if outboundClient == nil {
            outboundClient = AliyunClient(config: config, direction: .meToThem, delegate: self)
            outboundClient?.connect()
        }
        ensureCapture()
        isListeningThem = true
        isSpeakingMe = false
        connectionError = nil
    }

    private func ensureCapture() {
        audio.startCapture(
            onChunk: { [weak self] pcm, level in
                Task { @MainActor in
                    guard let self else { return }
                    let th = Float(min(0.18, max(0.02, self.config.inboundThreshold)))
                    let barDeadzone = min(0.10, max(0.015, th * 0.65))
                    let gated = level < barDeadzone ? 0 : min(1, (level - barDeadzone) / 0.55)
                    let punchy = sqrt(gated)
                    self.audioLevel = punchy
                    self.waveBars = Array(self.waveBars.dropFirst()) + [punchy]

                    if self.audio.isPlaying() || Date() < self.echoGuardUntil {
                        return
                    }
                    if self.activeDirection == .themToMe {
                        let now = Date()
                        if level >= th {
                            self.inboundGateOpenUntil = now.addingTimeInterval(0.45)
                            self.inboundSilenceTailLeft = 8
                        }
                        if now < self.inboundGateOpenUntil {
                            self.inboundClient?.sendAudioChunk(pcm)
                        } else if self.inboundSilenceTailLeft > 0 {
                            self.inboundSilenceTailLeft -= 1
                            self.inboundClient?.sendAudioChunk(self.silenceChunk)
                        }
                    } else {
                        self.outboundClient?.sendAudioChunk(pcm)
                    }
                }
            },
            onError: { [weak self] msg in
                Task { @MainActor in self?.connectionError = msg }
            }
        )
    }

    private func disconnectAll() {
        audio.stopCapture()
        audio.flushPlayback()
        inboundClient?.disconnect()
        outboundClient?.disconnect()
        inboundClient = nil
        outboundClient = nil
        isListeningThem = false
        isSpeakingMe = false
    }

    // MARK: - AliyunTranslatorDelegate
    nonisolated func onSourceTranscript(direction: Direction, text: String, isFinal: Bool) {
        Task { @MainActor in
            if direction == .themToMe {
                self.themSourcePreview = text
            } else {
                self.meOriginalText = text
            }
        }
    }

    nonisolated func onTranslationDelta(direction: Direction, delta: String, reset: Bool) {
        Task { @MainActor in
            self.connectionError = nil
            if direction == .themToMe {
                self.themZhCurrent = reset ? delta : self.themZhCurrent + delta
            } else {
                self.meTranslatedText = reset ? delta : self.meTranslatedText + delta
            }
        }
    }

    nonisolated func onTranslationDone(direction: Direction) {
        Task { @MainActor in
            if direction == .themToMe {
                let done = self.themZhCurrent.trimmingCharacters(in: .whitespacesAndNewlines)
                if !done.isEmpty {
                    self.themZhHistory = Array((self.themZhHistory + [done]).suffix(6))
                    self.themZhCurrent = ""
                }
            } else {
                self.guardTask?.cancel()
                self.guardTask = Task {
                    while self.audio.isPlaying() {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                    }
                    self.echoGuardUntil = Date().addingTimeInterval(0.35)
                }
            }
        }
    }

    func replayLastOutbound() {
        guard let url = lastOutboundWavURL,
              let wav = try? Data(contentsOf: url),
              wav.count > 44
        else { return }
        let pcm = wav.subdata(in: 44..<wav.count)
        audio.flushPlayback()
        echoGuardUntil = Date().addingTimeInterval(1.0)
        // Play in ~4096-byte chunks so AudioEngine queues smoothly
        var offset = 0
        while offset < pcm.count {
            let end = min(pcm.count, offset + 4096)
            audio.writePcm24k(pcm.subdata(in: offset..<end))
            offset = end
        }
        guardTask?.cancel()
        guardTask = Task {
            while self.audio.isPlaying() {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            self.echoGuardUntil = Date().addingTimeInterval(0.35)
        }
    }

    private func scheduleWavSave() {
        wavFlushTask?.cancel()
        wavFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self, !self.currentOutboundPcm.isEmpty else { return }
            self.saveAndPruneWav(pcm24k: self.currentOutboundPcm)
        }
    }

    private func saveAndPruneWav(pcm24k: Data) {
        let wav = Self.makeWavData(pcm24k: pcm24k, sampleRate: 24_000, channels: 1, bitsPerSample: 16)
        let filename = String(format: "turn_%.0f.wav", Date().timeIntervalSince1970 * 1000)
        let fileURL = ttsCacheDir.appendingPathComponent(filename)
        do {
            try wav.write(to: fileURL, options: .atomic)
            lastOutboundWavURL = fileURL
            canReplayLastOutbound = true
        } catch {
            return
        }
        // Keep ONLY the newest 3 WAV files; prune older turns immediately
        if let files = try? FileManager.default.contentsOfDirectory(
            at: ttsCacheDir,
            includingPropertiesForKeys: nil
        ) {
            let sorted = files
                .filter { $0.pathExtension.lowercased() == "wav" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            if sorted.count > maxCachedWavs {
                for old in sorted.dropFirst(maxCachedWavs) {
                    try? FileManager.default.removeItem(at: old)
                }
            }
        }
    }

    private static func makeWavData(pcm24k: Data, sampleRate: UInt32, channels: UInt16, bitsPerSample: UInt16) -> Data {
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcm24k.count)
        let chunkSize = 36 + dataSize

        var h = Data(capacity: 44 + pcm24k.count)
        h.append(contentsOf: "RIFF".utf8)
        withUnsafeBytes(of: chunkSize.littleEndian) { h.append(contentsOf: $0) }
        h.append(contentsOf: "WAVE".utf8)
        h.append(contentsOf: "fmt ".utf8)
        withUnsafeBytes(of: UInt32(16).littleEndian) { h.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { h.append(contentsOf: $0) } // PCM
        withUnsafeBytes(of: channels.littleEndian) { h.append(contentsOf: $0) }
        withUnsafeBytes(of: sampleRate.littleEndian) { h.append(contentsOf: $0) }
        withUnsafeBytes(of: byteRate.littleEndian) { h.append(contentsOf: $0) }
        withUnsafeBytes(of: blockAlign.littleEndian) { h.append(contentsOf: $0) }
        withUnsafeBytes(of: bitsPerSample.littleEndian) { h.append(contentsOf: $0) }
        h.append(contentsOf: "data".utf8)
        withUnsafeBytes(of: dataSize.littleEndian) { h.append(contentsOf: $0) }
        h.append(pcm24k)
        return h
    }

    nonisolated func onAudioDelta(direction: Direction, pcm24k: Data) {
        guard direction == .meToThem else { return }
        Task { @MainActor in
            self.echoGuardUntil = Date().addingTimeInterval(1.0)
            if self.currentOutboundPcm.count < 3_000_000 {
                self.currentOutboundPcm.append(pcm24k)
                self.scheduleWavSave()
            }
            self.audio.writePcm24k(pcm24k)
        }
    }

    nonisolated func onError(_ message: String) {
        Task { @MainActor in self.connectionError = message }
    }
}
