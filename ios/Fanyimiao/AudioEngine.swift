import AVFoundation
import Foundation

/// Full-duplex iOS audio engine:
/// - Capture: 16 kHz mono PCM16 in 40 ms chunks with Apple hardware VoiceProcessingIO (AEC + NS + AGC) + `AudioDenoiser`
/// - Playback: lossless queued 24 kHz mono PCM16 streaming via `AVAudioPlayerNode` with instant barge-in flush
final class AudioEngine {
    private let captureEngine = AVAudioEngine()
    private let playbackEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let denoiser = AudioDenoiser(sampleRate: 16_000)
    private let audioQueue = DispatchQueue(label: "fanyimiao.audio.lifecycle", qos: .userInteractive)

    private var converter: AVAudioConverter?
    private let targetCaptureFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private let playbackFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!

    private var isCapturing = false
    private var sessionPrepared = false
    private var pendingBuffers = 0
    private let lock = NSLock()
    private var chunkBuffer = [Int16]()
    private let chunkSamples = 640 // 40 ms @ 16 kHz

    var denoiseEnabled = true

    init() {
        playbackEngine.attach(playerNode)
        playbackEngine.connect(playerNode, to: playbackEngine.mainMixerNode, format: playbackFormat)
    }

    func isPlaying() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pendingBuffers > 0
    }

    /// Pre-warms AVAudioSession + hardware VoiceProcessingIO ONCE (without starting recording or
    /// turning on the orange mic dot) so pressing the mic button starts REAL capture in ~20 ms!
    func prewarmSession() {
        audioQueue.async { [weak self] in
            guard let self, !self.sessionPrepared else { return }
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
                try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                try session.setActive(true)
                let inputNode = self.captureEngine.inputNode
                try? inputNode.setVoiceProcessingEnabled(true)
                self.captureEngine.prepare()
                self.sessionPrepared = true
            } catch {}
        }
    }

    func startCapture(onChunk: @escaping (Data, Float) -> Void, onError: @escaping (String) -> Void) {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let already = self.isCapturing
            if !already { self.isCapturing = true }
            self.lock.unlock()
            guard !already else { return }

            self.denoiser.reset()

            if !self.sessionPrepared {
                let session = AVAudioSession.sharedInstance()
                do {
                    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
                    try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    try session.setActive(true)
                    let inputNode = self.captureEngine.inputNode
                    try? inputNode.setVoiceProcessingEnabled(true) // Apple hardware AEC + NS + AGC
                    self.sessionPrepared = true
                } catch {
                    self.lock.lock(); self.isCapturing = false; self.lock.unlock()
                    onError("音频会话启动失败：\(error.localizedDescription)")
                    return
                }
            }

            let inputNode = self.captureEngine.inputNode
            let hwFormat = inputNode.outputFormat(forBus: 0)
            guard hwFormat.sampleRate > 0 else {
                self.lock.lock(); self.isCapturing = false; self.lock.unlock()
                onError("麦克风格式不可用")
                return
            }
            self.converter = AVAudioConverter(from: hwFormat, to: self.targetCaptureFormat)
            inputNode.removeTap(onBus: 0)

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
                guard let self, let converter = self.converter else { return }
                let ratio = 16_000.0 / hwFormat.sampleRate
                let outFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
                guard let converted = AVAudioPCMBuffer(pcmFormat: self.targetCaptureFormat, frameCapacity: outFrames) else { return }
                var error: NSError?
                var provided = false
                converter.convert(to: converted, error: &error) { _, outStatus in
                    if provided {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    provided = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                guard error == nil, let ptr = converted.int16ChannelData?[0] else { return }
                let count = Int(converted.frameLength)
                let incoming = Array(UnsafeBufferPointer(start: ptr, count: count))

                self.lock.lock()
                self.chunkBuffer.append(contentsOf: incoming)
                var readyChunks = [[Int16]]()
                while self.chunkBuffer.count >= self.chunkSamples {
                    readyChunks.append(Array(self.chunkBuffer.prefix(self.chunkSamples)))
                    self.chunkBuffer.removeFirst(self.chunkSamples)
                }
                self.lock.unlock()

                for var chunk in readyChunks {
                    let level = self.denoiser.process(samples: &chunk, enabled: self.denoiseEnabled)
                    let data = chunk.withUnsafeBytes { Data($0) }
                    onChunk(data, level)
                }
            }

            do {
                self.captureEngine.prepare()
                try self.captureEngine.start()
            } catch {
                inputNode.removeTap(onBus: 0)
                self.lock.lock(); self.isCapturing = false; self.lock.unlock()
                onError("麦克风启动失败：\(error.localizedDescription)")
            }
        }
    }

    func stopCapture() {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let wasCapturing = self.isCapturing
            self.isCapturing = false
            self.chunkBuffer.removeAll()
            self.lock.unlock()
            guard wasCapturing else { return }
            self.captureEngine.inputNode.removeTap(onBus: 0)
            self.captureEngine.stop()
        }
    }

    func writePcm24k(_ data: Data) {
        let sampleCount = data.count / 2
        guard sampleCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(sampleCount)),
              let dst = buffer.floatChannelData?[0]
        else { return }

        buffer.frameLength = AVAudioFrameCount(sampleCount)
        data.withUnsafeBytes { raw in
            guard let src = raw.bindMemory(to: Int16.self).baseAddress else { return }
            for i in 0..<sampleCount {
                dst[i] = Float(src[i]) / 32768.0
            }
        }

        if !playbackEngine.isRunning {
            try? playbackEngine.start()
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }

        lock.lock()
        pendingBuffers += 1
        lock.unlock()

        playerNode.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingBuffers = max(0, self.pendingBuffers - 1)
            self.lock.unlock()
        }
    }

    func flushPlayback() {
        playerNode.stop()
        lock.lock()
        pendingBuffers = 0
        lock.unlock()
    }
}
