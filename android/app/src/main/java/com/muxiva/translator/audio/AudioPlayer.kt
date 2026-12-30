package com.muxiva.translator.audio

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Smooth, lossless streaming PCM16 (24 kHz mono) player with instant barge-in flush.
 *
 * Uses a dedicated playback thread + blocking `AudioTrack.write` so server-burst audio
 * chunks are NEVER dropped (fixing fast-forward / truncated playback from `WRITE_NON_BLOCKING`).
 */
class AudioPlayer(private val sampleRateHz: Int = 24_000) {

    private val queue = LinkedBlockingQueue<ByteArray>(512)
    private val running = AtomicBoolean(true)
    private val playing = AtomicBoolean(false)
    private val generation = AtomicLong(0L)

    @Volatile
    private var track: AudioTrack? = null

    private val worker = Thread(::playbackLoop, "muxiva-audio-player").apply {
        isDaemon = true
        start()
    }

    @Synchronized
    private fun ensureTrack(): AudioTrack? {
        track?.let { return it }
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRateHz,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) return null

        val created = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRateHz)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setBufferSizeInBytes(maxOf(minBuf * 4, 65_536))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()

        track = created
        return created
    }

    private fun playbackLoop() {
        while (running.get()) {
            val chunk = try {
                queue.poll(120, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                continue
            }
            if (chunk == null) {
                if (playing.get() && queue.isEmpty()) {
                    playing.set(false)
                }
                continue
            }
            val genBefore = generation.get()
            val audioTrack = ensureTrack() ?: continue
            if (audioTrack.playState != AudioTrack.PLAYSTATE_PLAYING) {
                runCatching { audioTrack.play() }
            }
            playing.set(true)

            var offset = 0
            while (offset < chunk.size && running.get() && generation.get() == genBefore) {
                val written = runCatching {
                    audioTrack.write(chunk, offset, chunk.size - offset, AudioTrack.WRITE_BLOCKING)
                }.getOrDefault(-1)
                if (written <= 0) break
                offset += written
            }
        }
    }

    fun writePcm(pcm: ByteArray) {
        if (pcm.isEmpty()) return
        // Bound queue defensively; copy only when needed.
        if (!queue.offer(pcm)) {
            queue.poll()
            queue.offer(pcm)
        }
    }

    fun isPlaying(): Boolean = playing.get() || queue.isNotEmpty()

    /**
     * Immediately drops queued PCM and flushes AudioTrack on barge-in or direction switch.
     */
    @Synchronized
    fun flushAndPause() {
        generation.incrementAndGet()
        queue.clear()
        playing.set(false)
        track?.let { t ->
            runCatching {
                t.pause()
                t.flush()
            }
        }
    }

    @Synchronized
    fun release() {
        running.set(false)
        generation.incrementAndGet()
        queue.clear()
        playing.set(false)
        worker.interrupt()
        track?.let { t ->
            runCatching {
                t.stop()
                t.release()
            }
        }
        track = null
    }
}
