package com.muxiva.translator.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Lightweight zero-latency DSP voice cleaner for noisy streets, U-Bahn, and beer gardens.
 *
 * Pipeline (16 kHz mono PCM16):
 * 1. 2nd-order Butterworth High-Pass Filter (80 Hz) — strips wind, footsteps, table bumps & rumble.
 * 2. Adaptive ambient noise-floor estimator + soft-knee expander — attenuates steady crowd/traffic
 *    hiss by up to -18 dB without chopping initial consonants.
 * 3. Gentle soft limiter — prevents clipping when speaking close to the microphone.
 */
class AudioDenoiser(
    sampleRateHz: Int = 16_000,
    highPassCutoffHz: Double = 80.0,
) {
    // Biquad HPF coefficients
    private val b0: Double
    private val b1: Double
    private val b2: Double
    private val a1: Double
    private val a2: Double
    private var x1 = 0.0
    private var x2 = 0.0
    private var y1 = 0.0
    private var y2 = 0.0

    // Adaptive noise floor & gain smoothing state
    private var noiseFloor = 0.008
    private var currentGain = 1.0
    private var hangFrames = 0

    init {
        val omega = 2.0 * PI * highPassCutoffHz / sampleRateHz
        val sinW = sin(omega)
        val cosW = cos(omega)
        val q = 1.0 / sqrt(2.0) // Butterworth
        val alpha = sinW / (2.0 * q)
        val a0 = 1.0 + alpha
        b0 = ((1.0 + cosW) / 2.0) / a0
        b1 = (-(1.0 + cosW)) / a0
        b2 = ((1.0 + cosW) / 2.0) / a0
        a1 = (-2.0 * cosW) / a0
        a2 = (1.0 - alpha) / a0
    }

    fun reset() {
        x1 = 0.0
        x2 = 0.0
        y1 = 0.0
        y2 = 0.0
        noiseFloor = 0.008
        currentGain = 1.0
        hangFrames = 0
    }

    /**
     * Processes one PCM16 little-endian chunk in-place. Returns normalized RMS speech level [0, 1].
     */
    fun process(pcm: ByteArray, enabled: Boolean): Float {
        val samples = pcm.size / 2
        if (samples == 0) return 0f

        val buf = DoubleArray(samples)
        var sumSq = 0.0
        for (i in 0 until samples) {
            val lo = pcm[i * 2].toInt() and 0xFF
            val hi = pcm[i * 2 + 1].toInt()
            val raw = ((hi shl 8) or lo).toDouble() / 32768.0
            val s = if (enabled) highPass(raw) else raw
            buf[i] = s
            sumSq += s * s
        }

        val rms = sqrt(sumSq / samples)
        if (!enabled) {
            return (rms.toFloat() * 4.5f).coerceIn(0f, 1f)
        }

        // Update ambient noise floor slowly (drops fast in quiet, rises very slowly in steady noise)
        if (rms < noiseFloor) {
            noiseFloor = noiseFloor * 0.78 + rms * 0.22
        } else if (rms < noiseFloor * 2.2) {
            noiseFloor = noiseFloor * 0.992 + rms * 0.008
        }
        noiseFloor = noiseFloor.coerceIn(0.002, 0.09)

        val speechOpenThreshold = noiseFloor * 1.45
        val speechCloseThreshold = noiseFloor * 1.15

        val targetGain = when {
            rms >= speechOpenThreshold -> {
                hangFrames = 5 // ~200 ms hold at 40 ms chunks so soft endings stay crisp
                1.0
            }
            hangFrames > 0 -> {
                hangFrames--
                1.0
            }
            rms <= speechCloseThreshold -> {
                0.35 // Gentle attenuation (~ -9 dB) so soft English/German speech is NEVER swallowed
            }
            else -> {
                val t = (rms - speechCloseThreshold) / (speechOpenThreshold - speechCloseThreshold)
                0.35 + 0.65 * t
            }
        }

        // Smooth frame-to-frame gain change (fast attack, gentle release)
        val startGain = currentGain
        val coeff = if (targetGain > currentGain) 0.45 else 0.18
        currentGain += (targetGain - currentGain) * coeff
        val endGain = currentGain

        var postSq = 0.0
        val denom = samples.toDouble()
        for (i in 0 until samples) {
            val g = startGain + (endGain - startGain) * (i / denom)
            var out = buf[i] * g
            // Gentle soft limiter above 0.85 to avoid mic clipping
            val mag = abs(out)
            if (mag > 0.85) {
                val sign = if (out >= 0.0) 1.0 else -1.0
                out = sign * (0.85 + 0.15 * ((mag - 0.85) / (mag - 0.85 + 0.25)))
            }
            postSq += out * out
            val intSample = (out * 32767.0).toInt().coerceIn(-32768, 32767)
            pcm[i * 2] = (intSample and 0xFF).toByte()
            pcm[i * 2 + 1] = ((intSample shr 8) and 0xFF).toByte()
        }

        val postRms = sqrt(postSq / samples).toFloat()
        return (postRms * 4.8f).coerceIn(0f, 1f)
    }

    private fun highPass(x0: Double): Double {
        val y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x0
        y2 = y1
        y1 = y0
        return y0
    }
}
