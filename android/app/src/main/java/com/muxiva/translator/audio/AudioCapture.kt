package com.muxiva.translator.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Captures 16 kHz mono PCM s16le audio in 100 ms chunks with dual-stage noise suppression:
 * - Hardware layer: `VOICE_COMMUNICATION` + AEC + NS + AGC
 * - Software DSP layer: `AudioDenoiser` (80 Hz Butterworth HPF + adaptive -18 dB noise gate + limiter)
 */
class AudioCapture(
    private val sampleRateHz: Int = 16_000,
    private val chunkMs: Int = 40,
) {
    private var recorder: AudioRecord? = null
    private var aec: AcousticEchoCanceler? = null
    private var ns: NoiseSuppressor? = null
    private var agc: AutomaticGainControl? = null
    private var captureJob: Job? = null
    private val denoiser = AudioDenoiser(sampleRateHz = sampleRateHz)

    @Volatile
    var denoiseEnabled: Boolean = true

    private val chunkBytes: Int = (sampleRateHz * 2 * chunkMs) / 1000

    fun isRunning(): Boolean = captureJob?.isActive == true

    @SuppressLint("MissingPermission")
    fun start(
        scope: CoroutineScope,
        onChunk: (pcm: ByteArray, level: Float) -> Unit,
        onError: (String) -> Unit,
    ) {
        if (isRunning()) return
        stop()
        denoiser.reset()

        val minBuf = AudioRecord.getMinBufferSize(
            sampleRateHz,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) {
            onError("无法初始化麦克风缓冲")
            return
        }
        val bufferSize = maxOf(minBuf * 2, chunkBytes * 4)
        val record = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                sampleRateHz,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize,
            )
        } catch (t: Throwable) {
            onError("麦克风启动失败：${t.message ?: "未知错误"}")
            return
        }

        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            onError("麦克风初始化失败，请检查权限")
            return
        }

        recorder = record
        val sessionId = record.audioSessionId
        captureJob = scope.launch(Dispatchers.IO) {
            if (AcousticEchoCanceler.isAvailable()) {
                aec = runCatching {
                    AcousticEchoCanceler.create(sessionId)?.apply { enabled = true }
                }.getOrNull()
            }
            if (NoiseSuppressor.isAvailable()) {
                ns = runCatching {
                    NoiseSuppressor.create(sessionId)?.apply { enabled = true }
                }.getOrNull()
            }
            if (AutomaticGainControl.isAvailable()) {
                agc = runCatching {
                    AutomaticGainControl.create(sessionId)?.apply { enabled = true }
                }.getOrNull()
            }
            runCatching { record.startRecording() }

            val buffer = ByteArray(chunkBytes)
            while (isActive && record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                var filled = 0
                while (filled < chunkBytes && isActive) {
                    val read = record.read(buffer, filled, chunkBytes - filled)
                    if (read <= 0) break
                    filled += read
                }
                if (filled >= 2) {
                    val chunk = if (filled == chunkBytes) buffer.copyOf() else buffer.copyOf(filled)
                    val level = denoiser.process(chunk, enabled = denoiseEnabled)
                    onChunk(chunk, level)
                }
            }
        }
    }

    fun stop() {
        captureJob?.cancel()
        captureJob = null

        runCatching { recorder?.stop() }
        runCatching { aec?.release() }
        runCatching { ns?.release() }
        runCatching { agc?.release() }
        runCatching { recorder?.release() }

        aec = null
        ns = null
        agc = null
        recorder = null
    }
}
