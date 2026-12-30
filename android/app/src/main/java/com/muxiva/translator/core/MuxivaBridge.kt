package com.muxiva.translator.core

import android.content.Context
import com.muxiva.translator.model.Direction
import com.muxiva.translator.model.TargetLang
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicLong

/**
 * JNI bindings to `libmuxiva_translator_jni.so` (built from `rust-core/`).
 */
object MuxivaNative {
    @JvmStatic
    val loaded: Boolean = runCatching {
        System.loadLibrary("muxiva_translator_jni")
        true
    }.getOrDefault(false)

    external fun nativeInit(graphJson: String, halfDuplexGuardMs: Long): Int
    external fun nativeSetDirection(isMeToThem: Boolean): Long
    external fun nativeSetTargetLang(isEnglish: Boolean)
    external fun nativeSetPlayInboundZh(enabled: Boolean)
    external fun nativeSetOutboundSpeaking(speaking: Boolean)
    external fun nativeBumpGeneration(): Long
    external fun nativeGateMicChunk(): String
    external fun nativeAcceptGeneration(frameGeneration: Long): Boolean
    external fun nativeShouldPlayAudio(isMeToThem: Boolean): Boolean
}

enum class MicGateDecision {
    FORWARD_THEM_TO_ME,
    FORWARD_ME_TO_THEM,
    SUPPRESS_ECHO,
}

data class GateDecision(
    val decision: MicGateDecision,
    val generation: Long,
    val sequence: Long,
)

/**
 * Unified runtime bridge backed by the real Muxiva Rust core when `libmuxiva_translator_jni.so`
 * is present, and an identical Kotlin state-machine fallback so the Android UI compiles and runs
 * cleanly even before native cross-compilation.
 */
class MuxivaBridge(context: Context, private val halfDuplexGuardMs: Long = 250L) {

    val usingRustCore: Boolean

    // Fallback state mirror used only when the native .so has not been built yet.
    private var activeDirection = Direction.THEM_TO_ME
    private var playInboundZh = false
    private var outboundSpeaking = false
    private var guardUntilMs = 0L
    private val generation = AtomicLong(1L)
    private val sequence = AtomicLong(0L)

    init {
        val graphJson = runCatching {
            context.assets.open("de-zh-translator.v1.json").bufferedReader().use { it.readText() }
        }.getOrDefault("")
        usingRustCore = if (MuxivaNative.loaded && graphJson.isNotBlank()) {
            MuxivaNative.nativeInit(graphJson, halfDuplexGuardMs) == 0
        } else {
            false
        }
    }

    fun setDirection(direction: Direction): Long {
        if (usingRustCore) {
            return MuxivaNative.nativeSetDirection(direction == Direction.ME_TO_THEM)
        }
        if (activeDirection != direction) {
            activeDirection = direction
            return generation.incrementAndGet()
        }
        return generation.get()
    }

    fun setTargetLang(lang: TargetLang) {
        if (usingRustCore) {
            MuxivaNative.nativeSetTargetLang(lang == TargetLang.EN)
        }
    }

    fun setPlayInboundZh(enabled: Boolean) {
        if (usingRustCore) {
            MuxivaNative.nativeSetPlayInboundZh(enabled)
        } else {
            playInboundZh = enabled
        }
    }

    fun setOutboundSpeaking(speaking: Boolean) {
        if (usingRustCore) {
            MuxivaNative.nativeSetOutboundSpeaking(speaking)
        } else {
            outboundSpeaking = speaking
            if (!speaking) {
                guardUntilMs = System.currentTimeMillis() + halfDuplexGuardMs
            }
        }
    }

    fun bumpGeneration(): Long {
        return if (usingRustCore) {
            MuxivaNative.nativeBumpGeneration()
        } else {
            generation.incrementAndGet()
        }
    }

    fun gateMicChunk(): GateDecision {
        if (usingRustCore) {
            val raw = runCatching { JSONObject(MuxivaNative.nativeGateMicChunk()) }.getOrNull()
            val decision = when (raw?.optString("decision")) {
                "forward_them_to_me" -> MicGateDecision.FORWARD_THEM_TO_ME
                "forward_me_to_them" -> MicGateDecision.FORWARD_ME_TO_THEM
                else -> MicGateDecision.SUPPRESS_ECHO
            }
            return GateDecision(
                decision = decision,
                generation = raw?.optLong("generation", 0L) ?: 0L,
                sequence = raw?.optLong("sequence", 0L) ?: 0L,
            )
        }

        val now = System.currentTimeMillis()
        val suppressed = outboundSpeaking || now < guardUntilMs
        val decision = when {
            suppressed -> MicGateDecision.SUPPRESS_ECHO
            activeDirection == Direction.THEM_TO_ME -> MicGateDecision.FORWARD_THEM_TO_ME
            else -> MicGateDecision.FORWARD_ME_TO_THEM
        }
        return GateDecision(
            decision = decision,
            generation = generation.get(),
            sequence = sequence.incrementAndGet(),
        )
    }

    fun acceptGeneration(frameGeneration: Long): Boolean {
        return if (usingRustCore) {
            MuxivaNative.nativeAcceptGeneration(frameGeneration)
        } else {
            frameGeneration == generation.get()
        }
    }

    fun shouldPlayAudio(direction: Direction): Boolean {
        return if (usingRustCore) {
            MuxivaNative.nativeShouldPlayAudio(direction == Direction.ME_TO_THEM)
        } else {
            when (direction) {
                Direction.THEM_TO_ME -> playInboundZh
                Direction.ME_TO_THEM -> true
            }
        }
    }
}
