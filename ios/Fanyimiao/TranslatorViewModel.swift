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
    @Published var connectionError: String?
    @Published var audioLevel: Float = 0
    @Published var waveBars: [Float] = Array(repeating: 0, count: 7)

    private let settings = KeychainSettings()
    private let audio = AudioEngine()
    private var inboundClient: AliyunClient?
    private var outboundClient: AliyunClient?
    private var activeDirection: Direction = .themToMe
    private var echoGuardUntil = Date.distantPast
    private var releaseTask: Task<Void, Never>?
    private var guardTask: Task<Void, Never>?

    init() {
        let loaded = settings.load()
        self.config = loaded
        audio.denoiseEnabled = loaded.enhancedDenoise
    }

    func requestPermissionAndStart() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                if granted && self?.config.isConfigured == true {
                    self?.startListeningThem()
                }
            }
        }
    }

    func saveConfig(_ newConfig: TranslatorConfig) {
        let needsReconnect = config.apiKey != newConfig.apiKey ||
            config.region != newConfig.region ||
            config.workspaceId != newConfig.workspaceId ||
            config.customBaseUrl != newConfig.customBaseUrl ||
            config.modelProfile != newConfig.modelProfile
        config = newConfig
        settings.save(newConfig)
        audio.denoiseEnabled = newConfig.enhancedDenoise
        connectionError = nil
        if needsReconnect {
            disconnectAll()
            if newConfig.isConfigured {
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
            audio.stopCapture()
            audio.flushPlayback()
            isListeningThem = false
            audioLevel = 0
            waveBars = Array(repeating: 0, count: 7)
        } else {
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
        guard config.isConfigured else { return }
        if inboundClient?.isConnected == false { inboundClient?.connect() }
        if outboundClient?.isConnected == false { outboundClient?.connect() }
        startListeningThem()
    }

    func onPressSpeakMe() {
        guard config.isConfigured else {
            connectionError = "请先在右上角设置中填写 API Key"
            return
        }
        releaseTask?.cancel()
        guardTask?.cancel()
        audio.flushPlayback()
        echoGuardUntil = .distantPast
        activeDirection = .meToThem
        if outboundClient == nil {
            outboundClient = AliyunClient(config: config, direction: .meToThem, delegate: self)
            outboundClient?.connect()
        }
        ensureCapture()
        isSpeakingMe = true
        isListeningThem = false
        meTranslatedText = ""
        meOriginalText = ""
        connectionError = nil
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
            // Return to listening top card WITHOUT flushing outbound DE/EN TTS playback
            self?.activeDirection = .themToMe
            self?.isListeningThem = true
            self?.isSpeakingMe = false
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
                    let gated = level < 0.025 ? 0 : min(1, (level - 0.025) / 0.55)
                    let punchy = sqrt(gated)
                    self.audioLevel = punchy
                    self.waveBars = Array(self.waveBars.dropFirst()) + [punchy]

                    if self.audio.isPlaying() || Date() < self.echoGuardUntil {
                        return
                    }
                    if self.activeDirection == .themToMe {
                        self.inboundClient?.sendAudioChunk(pcm)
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

    nonisolated func onAudioDelta(direction: Direction, pcm24k: Data) {
        guard direction == .meToThem else { return }
        Task { @MainActor in
            self.echoGuardUntil = Date().addingTimeInterval(1.0)
            self.audio.writePcm24k(pcm24k)
        }
    }

    nonisolated func onError(_ message: String) {
        Task { @MainActor in self.connectionError = message }
    }
}
