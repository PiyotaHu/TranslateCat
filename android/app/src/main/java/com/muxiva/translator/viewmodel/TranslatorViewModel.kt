package com.muxiva.translator.viewmodel

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.muxiva.translator.audio.AudioCapture
import com.muxiva.translator.audio.AudioPlayer
import com.muxiva.translator.core.MicGateDecision
import com.muxiva.translator.core.MuxivaBridge
import com.muxiva.translator.data.AppSettings
import com.muxiva.translator.model.Direction
import com.muxiva.translator.model.TargetLang
import com.muxiva.translator.model.TranslatorConfig
import com.muxiva.translator.model.TranslatorUiState
import com.muxiva.translator.transport.AliyunCascadeClient
import com.muxiva.translator.transport.AliyunFunAsrClient
import com.muxiva.translator.transport.AliyunRealtimeClient
import com.muxiva.translator.transport.TranslatorCallbacks
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Coordinates AudioCapture -> MuxivaBridge (audio gate + generation fence) ->
 * Aliyun transport -> AudioPlayer / subtitle UI.
 */
class TranslatorViewModel(application: Application) : AndroidViewModel(application),
    TranslatorCallbacks {

    private val settings = AppSettings(application)
    private val bridge = MuxivaBridge(application)
    private val capture = AudioCapture()
    private val player = AudioPlayer()

    private var realtimeInbound: AliyunRealtimeClient? = null
    private var realtimeOutbound: AliyunRealtimeClient? = null
    private var cascadeInbound: AliyunCascadeClient? = null
    private var cascadeOutbound: AliyunCascadeClient? = null
    private var funAsrInbound: AliyunFunAsrClient? = null
    private var funAsrOutbound: AliyunFunAsrClient? = null

    private var outboundEndGuardJob: Job? = null
    private var pttReleaseJob: Job? = null
    private var wavSaveJob: Job? = null
    private var userPausedThem = true // Default top card OFF on cold launch until user taps Play
    private var hasPermission = false

    // Local 3-turn WAV cache for instant zero-cost replay of what I just said
    private val currentOutboundPcm = ByteArrayOutputStream()
    private var lastOutboundWavFile: File? = null
    private val maxCachedWavs = 3
    private val ttsCacheDir: File = File(application.cacheDir, "tts_history").apply { mkdirs() }

    private val _uiState = MutableStateFlow(
        TranslatorUiState(
            config = settings.load(),
            usingRustCore = bridge.usingRustCore,
        ),
    )
    val uiState: StateFlow<TranslatorUiState> = _uiState.asStateFlow()

    init {
        val cfg = _uiState.value.config
        bridge.setTargetLang(cfg.targetLang)
        bridge.setPlayInboundZh(cfg.playInboundZhAudio)
        capture.denoiseEnabled = cfg.enhancedDenoise
    }

    fun onMicPermissionChanged(granted: Boolean) {
        hasPermission = granted
        // Stay paused by default on cold launch until user taps the center Play button.
    }

    fun saveConfig(newConfig: TranslatorConfig) {
        val previous = _uiState.value.config
        settings.save(newConfig)
        bridge.setTargetLang(newConfig.targetLang)
        bridge.setPlayInboundZh(newConfig.playInboundZhAudio)
        capture.denoiseEnabled = newConfig.enhancedDenoise
        _uiState.update { it.copy(config = newConfig, connectionError = null) }

        val needsReconnect = previous.apiKey != newConfig.apiKey ||
            previous.workspaceId != newConfig.workspaceId ||
            previous.region != newConfig.region ||
            previous.modelProfile != newConfig.modelProfile ||
            previous.customBaseUrl != newConfig.customBaseUrl ||
            previous.ttsVoice != newConfig.ttsVoice

        if (needsReconnect) {
            disconnectAll()
            if (hasPermission && newConfig.isConfigured && !userPausedThem) {
                startListeningThem()
            }
        }
    }

    /**
     * Toggle optional Chinese audio playback for incoming DE/EN speech (default OFF).
     * Reconnects the inbound session cleanly (~170 ms) because qwen3.x-livetranslate-flash-realtime
     * forbids `session.update` after streaming has already started.
     */
    fun toggleInboundZhAudio() {
        val next = !_uiState.value.config.playInboundZhAudio
        val updated = _uiState.value.config.copy(playInboundZhAudio = next)
        settings.save(updated)
        bridge.setPlayInboundZh(next)
        _uiState.update { it.copy(config = updated, connectionError = null) }
        if (!next) {
            player.flushAndPause()
        }
        // Reconnect inbound realtime session cleanly so output_modalities takes effect with zero error
        if (realtimeInbound != null) {
            realtimeInbound?.disconnect()
            realtimeInbound = AliyunRealtimeClient(updated, Direction.THEM_TO_ME, this)
                .also { it.connect() }
        }
    }

    /**
     * Switch outbound translation target between German (DE) and English (EN).
     */
    fun setTargetLang(lang: TargetLang) {
        if (_uiState.value.config.targetLang == lang) return
        val updated = _uiState.value.config.copy(targetLang = lang)
        settings.save(updated)
        bridge.setTargetLang(lang)
        _uiState.update { it.copy(config = updated) }
        reconnectOutboundIfActive()
    }

    /**
     * Pause microphone capture while using Open-Eye camera mode (saves battery & API usage).
     */
    fun pauseForOpenEye() {
        pttReleaseJob?.cancel()
        outboundEndGuardJob?.cancel()
        capture.stop()
        player.flushAndPause()
        bridge.setOutboundSpeaking(false)
        _uiState.update {
            it.copy(
                isListeningThem = false,
                isSpeakingMe = false,
                audioLevel = 0f,
                waveBars = List(7) { 0f },
            )
        }
    }

    /**
     * Cleanly resume live listening & reconnect any stale sockets upon returning from Open-Eye mode.
     */
    fun resumeAfterOpenEye() {
        if (!hasPermission || !_uiState.value.config.isConfigured || userPausedThem) return
        // Force fresh socket handshake if closed while in camera mode
        funAsrInbound?.let { if (!it.isConnected()) it.connect() }
        funAsrOutbound?.let { if (!it.isConnected()) it.connect() }
        startListeningThem()
    }

    /**
     * Push-to-Talk press (bottom mic button): immediately route mic to ME_TO_THEM (Chinese -> DE/EN).
     */
    fun onPressSpeakMe() {
        if (!_uiState.value.config.isConfigured) {
            _uiState.update { it.copy(connectionError = "请先在右上角设置中填写 API Key") }
            return
        }
        pttReleaseJob?.cancel()
        startSpeakingMe()
    }

    /**
     * Push-to-Talk release: flush trailing silence to commit the Chinese sentence immediately,
     * then smoothly return mic routing to THEM_TO_ME WITHOUT flushing outbound DE/EN TTS playback!
     */
    fun onReleaseSpeakMe() {
        if (!_uiState.value.isSpeakingMe) return
        pttReleaseJob?.cancel()
        pttReleaseJob = viewModelScope.launch {
            val tailSilence = ByteArray(1280) // 40 ms PCM16 silence chunk
            repeat(9) { // 360 ms total > max_sentence_silence (250 ms)
                funAsrOutbound?.sendAudioChunk(tailSilence)
                cascadeOutbound?.sendAudioChunk(tailSilence)
                delay(30L)
            }
            realtimeOutbound?.commitAndRespond()
            // Switch back to top-box listening while letting outbound TTS play out smoothly!
            resumeListeningThemKeepPlayback()
        }
    }

    /**
     * Toggle top-card live listening (Pause || / Resume ▶).
     */
    fun toggleListenThem() {
        if (!_uiState.value.config.isConfigured) {
            _uiState.update { it.copy(connectionError = "请先在右上角设置中填写 API Key") }
            return
        }
        pttReleaseJob?.cancel()
        if (_uiState.value.isListeningThem && !_uiState.value.isSpeakingMe) {
            userPausedThem = true
            stopAllAudio()
        } else {
            userPausedThem = false
            startListeningThem()
        }
    }

    private fun startListeningThem() {
        if (!hasPermission) return
        player.flushAndPause()
        bridge.setOutboundSpeaking(false)
        bridge.setDirection(Direction.THEM_TO_ME)

        val cfg = _uiState.value.config
        when {
            cfg.modelProfile.isFunAsr -> {
                if (funAsrInbound == null) {
                    funAsrInbound = AliyunFunAsrClient(cfg, Direction.THEM_TO_ME, viewModelScope, this)
                        .also { it.connect() }
                }
            }
            cfg.modelProfile.isCascade -> {
                if (cascadeInbound == null) {
                    cascadeInbound = AliyunCascadeClient(cfg, Direction.THEM_TO_ME, viewModelScope, this)
                        .also { it.connect() }
                }
            }
            else -> {
                if (realtimeInbound == null) {
                    realtimeInbound = AliyunRealtimeClient(cfg, Direction.THEM_TO_ME, this)
                        .also { it.connect() }
                }
            }
        }

        // Pre-warm outbound Chinese ASR + TTS socket so Push-to-Talk responds in 0 ms on first press!
        if (cfg.modelProfile.isFunAsr && funAsrOutbound == null) {
            funAsrOutbound = AliyunFunAsrClient(cfg, Direction.ME_TO_THEM, viewModelScope, this)
                .also { it.connect() }
        } else if (cfg.modelProfile.isCascade && cascadeOutbound == null) {
            cascadeOutbound = AliyunCascadeClient(cfg, Direction.ME_TO_THEM, viewModelScope, this)
                .also { it.connect() }
        }

        ensureCaptureRunning()
        _uiState.update {
            it.copy(isListeningThem = true, isSpeakingMe = false, connectionError = null)
        }
    }

    private fun resumeListeningThemKeepPlayback() {
        if (!hasPermission) return
        if (userPausedThem) {
            // Respect user's explicit pause on the top card; stop mic while letting outbound TTS finish!
            capture.stop()
            _uiState.update {
                it.copy(
                    isListeningThem = false,
                    isSpeakingMe = false,
                    audioLevel = 0f,
                    waveBars = List(7) { 0f },
                )
            }
            return
        }
        bridge.setDirection(Direction.THEM_TO_ME)
        _uiState.update {
            it.copy(isListeningThem = true, isSpeakingMe = false, connectionError = null)
        }
    }

    private fun startSpeakingMe() {
        if (!hasPermission) return
        // Barge-in: stop any playing audio immediately when the user starts speaking.
        player.flushAndPause()
        realtimeInbound?.cancelActiveResponse()
        cascadeInbound?.cancelActiveTts()
        funAsrInbound?.cancelActiveTts()
        bridge.setOutboundSpeaking(false)
        bridge.setDirection(Direction.ME_TO_THEM)

        val cfg = _uiState.value.config
        when {
            cfg.modelProfile.isFunAsr -> {
                if (funAsrOutbound == null) {
                    funAsrOutbound = AliyunFunAsrClient(cfg, Direction.ME_TO_THEM, viewModelScope, this)
                        .also { it.connect() }
                }
            }
            cfg.modelProfile.isCascade -> {
                if (cascadeOutbound == null) {
                    cascadeOutbound = AliyunCascadeClient(cfg, Direction.ME_TO_THEM, viewModelScope, this)
                        .also { it.connect() }
                }
            }
            else -> {
                if (realtimeOutbound == null) {
                    realtimeOutbound = AliyunRealtimeClient(cfg, Direction.ME_TO_THEM, this)
                        .also { it.connect() }
                }
            }
        }

        synchronized(currentOutboundPcm) { currentOutboundPcm.reset() }
        wavSaveJob?.cancel()
        ensureCaptureRunning()
        _uiState.update {
            it.copy(
                isSpeakingMe = true,
                isListeningThem = false,
                meTranslatedText = "",
                meOriginalText = "",
                canReplayLastOutbound = false,
                connectionError = null,
            )
        }
    }

    private fun stopSpeakingMeAndListenThem() {
        realtimeOutbound?.cancelActiveResponse()
        cascadeOutbound?.cancelActiveTts()
        funAsrOutbound?.cancelActiveTts()
        startListeningThem()
    }

    private var inboundGateOpenUntilMs = 0L
    private var inboundSilenceTailLeft = 0
    private val silenceChunk = ByteArray(1280)

    private fun ensureCaptureRunning() {
        capture.start(
            scope = viewModelScope,
            onChunk = { pcm, level ->
                val th = _uiState.value.config.inboundThreshold.coerceIn(0.02f, 0.18f)
                val barDeadzone = (th * 0.65f).coerceIn(0.015f, 0.10f)
                val gated = if (level < barDeadzone) 0f else ((level - barDeadzone) / 0.55f).coerceIn(0f, 1f)
                val punchy = kotlin.math.sqrt(gated.toDouble()).toFloat()
                _uiState.update { state ->
                    val nextBars = if (state.waveBars.size >= 7) {
                        state.waveBars.drop(1) + punchy
                    } else {
                        List(6) { 0f } + punchy
                    }
                    state.copy(audioLevel = punchy, waveBars = nextBars)
                }
                val gate = bridge.gateMicChunk()
                when (gate.decision) {
                    MicGateDecision.FORWARD_THEM_TO_ME -> {
                        val now = System.currentTimeMillis()
                        if (level >= th) {
                            inboundGateOpenUntilMs = now + 450L
                            inboundSilenceTailLeft = 8 // 320 ms silence flush after speech ends
                        }
                        when {
                            now < inboundGateOpenUntilMs -> {
                                funAsrInbound?.sendAudioChunk(pcm)
                                realtimeInbound?.sendAudioChunk(pcm)
                                cascadeInbound?.sendAudioChunk(pcm)
                            }
                            inboundSilenceTailLeft > 0 -> {
                                inboundSilenceTailLeft -= 1
                                funAsrInbound?.sendAudioChunk(silenceChunk)
                                realtimeInbound?.sendAudioChunk(silenceChunk)
                                cascadeInbound?.sendAudioChunk(silenceChunk)
                            }
                        }
                    }
                    MicGateDecision.FORWARD_ME_TO_THEM -> {
                        funAsrOutbound?.sendAudioChunk(pcm)
                        realtimeOutbound?.sendAudioChunk(pcm)
                        cascadeOutbound?.sendAudioChunk(pcm)
                    }
                    MicGateDecision.SUPPRESS_ECHO -> {
                        // Drop mic frame during speaker playback + guard tail window.
                    }
                }
            },
            onError = { msg ->
                _uiState.update { it.copy(connectionError = msg) }
            },
        )
    }

    private fun reconnectOutboundIfActive() {
        realtimeOutbound?.disconnect()
        realtimeOutbound = null
        cascadeOutbound?.disconnect()
        cascadeOutbound = null
        funAsrOutbound?.disconnect()
        funAsrOutbound = null
        if (_uiState.value.isSpeakingMe) {
            startSpeakingMe()
        }
    }

    private fun stopAllAudio() {
        capture.stop()
        player.flushAndPause()
        bridge.setOutboundSpeaking(false)
        _uiState.update {
            it.copy(
                isListeningThem = false,
                isSpeakingMe = false,
                audioLevel = 0f,
                waveBars = List(7) { 0f },
            )
        }
    }

    private fun disconnectAll() {
        stopAllAudio()
        realtimeInbound?.disconnect()
        realtimeOutbound?.disconnect()
        cascadeInbound?.disconnect()
        cascadeOutbound?.disconnect()
        funAsrInbound?.disconnect()
        funAsrOutbound?.disconnect()
        realtimeInbound = null
        realtimeOutbound = null
        cascadeInbound = null
        cascadeOutbound = null
        funAsrInbound = null
        funAsrOutbound = null
    }

    override fun onSourceTranscript(direction: Direction, text: String, isFinal: Boolean) {
        _uiState.update { state ->
            when (direction) {
                Direction.THEM_TO_ME -> state.copy(themSourcePreview = text)
                Direction.ME_TO_THEM -> state.copy(meOriginalText = text)
            }
        }
    }

    override fun onTranslationDelta(direction: Direction, delta: String, reset: Boolean) {
        _uiState.update { state ->
            when (direction) {
                Direction.THEM_TO_ME -> {
                    val next = if (reset) delta else state.themZhSubtitle + delta
                    state.copy(themZhSubtitle = next, connectionError = null)
                }
                Direction.ME_TO_THEM -> state.copy(
                    meTranslatedText = if (reset) delta else state.meTranslatedText + delta,
                    connectionError = null,
                )
            }
        }
    }

    override fun onTranslationDone(direction: Direction) {
        if (direction == Direction.THEM_TO_ME) {
            // Commit finished sentence onto its own clean line in the top box
            _uiState.update { state ->
                val doneLine = state.themZhSubtitle.trim()
                if (doneLine.isBlank()) {
                    state
                } else {
                    val nextHistory = (state.themZhHistory + doneLine).takeLast(6)
                    state.copy(themZhHistory = nextHistory, themZhSubtitle = "")
                }
            }
        }
        if (direction == Direction.ME_TO_THEM || _uiState.value.config.playInboundZhAudio) {
            outboundEndGuardJob?.cancel()
            outboundEndGuardJob = viewModelScope.launch {
                // Wait until the blocking AudioPlayer queue finishes draining before lifting echo guard
                while (player.isPlaying()) {
                    delay(120L)
                }
                delay(350L)
                bridge.setOutboundSpeaking(false)
                _uiState.update { it.copy(isPlayingOutput = false) }
            }
        }
    }

    fun replayLastOutbound() {
        val file = lastOutboundWavFile ?: return
        if (!file.exists()) return
        viewModelScope.launch {
            val wavBytes = runCatching { file.readBytes() }.getOrNull() ?: return@launch
            if (wavBytes.size <= 44) return@launch
            val pcm = wavBytes.copyOfRange(44, wavBytes.size)
            player.flushAndPause()
            outboundEndGuardJob?.cancel()
            bridge.setOutboundSpeaking(true)
            _uiState.update { it.copy(isPlayingOutput = true) }
            var offset = 0
            while (offset < pcm.size) {
                val end = minOf(pcm.size, offset + 4096)
                player.writePcm(pcm.copyOfRange(offset, end))
                offset = end
            }
            outboundEndGuardJob = viewModelScope.launch {
                while (player.isPlaying()) {
                    delay(120L)
                }
                delay(350L)
                bridge.setOutboundSpeaking(false)
                _uiState.update { it.copy(isPlayingOutput = false) }
            }
        }
    }

    private fun scheduleWavSave() {
        wavSaveJob?.cancel()
        wavSaveJob = viewModelScope.launch {
            delay(450L)
            val pcm = synchronized(currentOutboundPcm) { currentOutboundPcm.toByteArray() }
            if (pcm.isNotEmpty()) {
                saveAndPruneWav(pcm)
            }
        }
    }

    private fun saveAndPruneWav(pcm24k: ByteArray) {
        runCatching {
            val wav = buildWav(pcm24k, sampleRate = 24_000, channels = 1, bitsPerSample = 16)
            val file = File(ttsCacheDir, "turn_${System.currentTimeMillis()}.wav")
            file.writeBytes(wav)
            lastOutboundWavFile = file
            _uiState.update { it.copy(canReplayLastOutbound = true) }

            // Keep ONLY the latest 3 WAV files; delete older turns automatically
            val allWavs = ttsCacheDir.listFiles { f -> f.extension.equals("wav", ignoreCase = true) }
                ?.sortedByDescending { it.name }
                ?: emptyList()
            if (allWavs.size > maxCachedWavs) {
                allWavs.drop(maxCachedWavs).forEach { it.delete() }
            }
        }
    }

    private fun buildWav(pcm: ByteArray, sampleRate: Int, channels: Int, bitsPerSample: Int): ByteArray {
        val byteRate = sampleRate * channels * (bitsPerSample / 8)
        val blockAlign = (channels * (bitsPerSample / 8)).toShort()
        val buf = ByteBuffer.allocate(44 + pcm.size).order(ByteOrder.LITTLE_ENDIAN)
        buf.put("RIFF".toByteArray(Charsets.US_ASCII))
        buf.putInt(36 + pcm.size)
        buf.put("WAVE".toByteArray(Charsets.US_ASCII))
        buf.put("fmt ".toByteArray(Charsets.US_ASCII))
        buf.putInt(16)
        buf.putShort(1.toShort()) // PCM
        buf.putShort(channels.toShort())
        buf.putInt(sampleRate)
        buf.putInt(byteRate)
        buf.putShort(blockAlign)
        buf.putShort(bitsPerSample.toShort())
        buf.put("data".toByteArray(Charsets.US_ASCII))
        buf.putInt(pcm.size)
        buf.put(pcm)
        return buf.array()
    }

    override fun onAudioDelta(direction: Direction, pcm24k: ByteArray) {
        if (!bridge.shouldPlayAudio(direction)) return
        if (direction == Direction.ME_TO_THEM) {
            synchronized(currentOutboundPcm) {
                if (currentOutboundPcm.size() < 3_000_000) {
                    currentOutboundPcm.write(pcm24k)
                }
            }
            scheduleWavSave()
        }
        // Suppress mic echo for BOTH outbound DE/EN speech AND optional inbound Chinese playback
        outboundEndGuardJob?.cancel()
        bridge.setOutboundSpeaking(true)
        _uiState.update { it.copy(isPlayingOutput = true) }
        player.writePcm(pcm24k)
    }

    override fun onError(message: String) {
        _uiState.update { it.copy(connectionError = message) }
    }

    override fun onCleared() {
        super.onCleared()
        outboundEndGuardJob?.cancel()
        pttReleaseJob?.cancel()
        disconnectAll()
        player.release()
    }
}
