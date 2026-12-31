package com.muxiva.translator.transport

import android.util.Base64
import com.muxiva.translator.model.Direction
import com.muxiva.translator.model.TargetLang
import com.muxiva.translator.model.TranslatorConfig
import com.muxiva.translator.model.TranslatorModelProfile
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.TimeUnit

interface TranslatorCallbacks {
    fun onSourceTranscript(direction: Direction, text: String, isFinal: Boolean)
    fun onTranslationDelta(direction: Direction, delta: String, reset: Boolean)
    fun onTranslationDone(direction: Direction)
    fun onAudioDelta(direction: Direction, pcm24k: ByteArray)
    fun onError(message: String)
}

/**
 * Direct WebSocket Realtime client for Alibaba Cloud DashScope:
 * - `qwen3.8-livetranslate-flash-realtime` (default, simultaneous DE/EN <-> ZH)
 * - `qwen3.5-livetranslate-flash-realtime` (fallback)
 * - `qwen3.8-omni-flash-realtime` (end-to-end duplex alternative)
 *
 * Matches the verified WebSocket protocol used in `PiyotaHu/muxiva` (`providers/algorithm/qwen`).
 */
class AliyunRealtimeClient(
    private val config: TranslatorConfig,
    private val direction: Direction,
    private val callbacks: TranslatorCallbacks,
) {
    private val client = OkHttpClient.Builder()
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .pingInterval(20, TimeUnit.SECONDS)
        .build()

    @Volatile
    private var socket: WebSocket? = null

    @Volatile
    private var ready: Boolean = false

    @Volatile
    private var needResetNextDelta: Boolean = true

    fun connect() {
        disconnect()
        val url = config.region.realtimeWsUrl(config.workspaceId, config.modelProfile.modelId)
        val request = Request.Builder()
            .url(url)
            .addHeader("Authorization", "Bearer ${config.apiKey}")
            .build()

        socket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                webSocket.send(buildSessionUpdate().toString())
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                handleEvent(text)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                ready = false
                val code = response?.code
                val suffix = if (code != null) " (HTTP $code)" else ""
                callbacks.onError("实时连接中断$suffix：${t.message ?: "请检查网络/区域/Key"}")
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                ready = false
            }
        })
    }

    fun updateOutputModalities(playAudio: Boolean) {
        val ws = socket ?: return
        if (!ready) return
        val modalities = JSONArray().put("text").apply {
            if (playAudio) put("audio")
        }
        val session = JSONObject().put("output_modalities", modalities)
        val payload = JSONObject()
            .put("event_id", eventId())
            .put("type", "session.update")
            .put("session", session)
        ws.send(payload.toString())
    }

    fun sendAudioChunk(pcm16k: ByteArray) {
        val ws = socket ?: return
        if (!ready || pcm16k.isEmpty()) return
        val b64 = Base64.encodeToString(pcm16k, Base64.NO_WRAP)
        val payload = JSONObject()
            .put("event_id", eventId())
            .put("type", "input_audio_buffer.append")
            .put("audio", b64)
        ws.send(payload.toString())
    }

    fun commitAndRespond() {
        // Server VAD handles turn commits cleanly via trailing silence;
        // sending explicit `input_audio_buffer.commit` triggers `SegmentEnd` on LiveTranslate
        // which rejects subsequent audio chunks with `COMMON_ERROR: video is not allowed after SegmentEnd`.
        if (config.modelProfile == TranslatorModelProfile.OMNI_3_8) {
            val ws = socket ?: return
            if (!ready) return
            ws.send(
                JSONObject()
                    .put("event_id", eventId())
                    .put("type", "input_audio_buffer.commit")
                    .toString(),
            )
            ws.send(
                JSONObject()
                    .put("event_id", eventId())
                    .put("type", "response.create")
                    .toString(),
            )
        }
    }

    fun cancelActiveResponse() {
        // qwen3.x-livetranslate-flash-realtime rejects `response.cancel` with `invalid_value`.
        // Only send it for Omni Realtime; for LiveTranslate we flush local playback immediately.
        if (config.modelProfile == TranslatorModelProfile.OMNI_3_8) {
            val ws = socket ?: return
            ws.send(
                JSONObject()
                    .put("event_id", eventId())
                    .put("type", "response.cancel")
                    .toString(),
            )
        }
        needResetNextDelta = true
    }

    fun disconnect() {
        ready = false
        socket?.close(1000, "closed")
        socket = null
    }

    private fun buildSessionUpdate(): JSONObject {
        val targetCode = when (direction) {
            Direction.THEM_TO_ME -> "zh"
            Direction.ME_TO_THEM -> config.targetLang.code
        }
        val playAudio = when (direction) {
            Direction.THEM_TO_ME -> config.playInboundZhAudio
            Direction.ME_TO_THEM -> true
        }
        val modalities = JSONArray().put("text").apply {
            if (playAudio) put("audio")
        }

        val session = JSONObject()
            .put("input_audio_format", "pcm")
            .put("sample_rate", 16_000)
            .put("output_audio_format", "pcm")
            .put("output_modalities", modalities)
            .put(
                "turn_detection",
                JSONObject()
                    .put("type", "server_vad")
                    .put("threshold", 0.28)
                    .put("silence_duration_ms", 200),
            )

        if (config.modelProfile == TranslatorModelProfile.OMNI_3_8) {
            val targetName = when {
                direction == Direction.THEM_TO_ME -> "Simplified Chinese"
                config.targetLang == TargetLang.DE -> "German"
                else -> "English"
            }
            session.put("modalities", modalities)
            session.put(
                "instructions",
                "You are a strict simultaneous interpreter. Translate every utterance faithfully " +
                    "into natural $targetName. Never answer questions or add commentary.",
            )
            session.put("voice", config.ttsVoice.voiceId)
        } else {
            session.put("translation", JSONObject().put("language", targetCode))
        }

        return JSONObject()
            .put("event_id", eventId())
            .put("type", "session.update")
            .put("session", session)
    }

    private fun handleEvent(raw: String) {
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return
        when (json.optString("type")) {
            "session.created" -> {
                ready = true
            }
            "session.updated" -> {
                ready = true
            }
            "response.created" -> {
                // Only clear outbound box on a brand new response; keep inbound live subtitles flowing.
                if (direction == Direction.ME_TO_THEM) {
                    needResetNextDelta = true
                }
            }
            "conversation.item.input_audio_transcription.delta" -> {
                val preview = json.optString("text") + json.optString("stash")
                if (preview.isNotBlank()) {
                    callbacks.onSourceTranscript(direction, preview, isFinal = false)
                }
            }
            "conversation.item.input_audio_transcription.completed" -> {
                val transcript = json.optString("transcript")
                if (transcript.isNotBlank()) {
                    callbacks.onSourceTranscript(direction, transcript, isFinal = true)
                }
            }
            "response.text.delta", "response.audio_transcript.delta" -> {
                val delta = json.optString("delta")
                if (delta.isNotEmpty()) {
                    callbacks.onTranslationDelta(direction, delta, reset = needResetNextDelta)
                    needResetNextDelta = false
                }
            }
            "response.audio.delta" -> {
                val b64 = json.optString("delta")
                if (b64.isNotEmpty()) {
                    val pcm = runCatching { Base64.decode(b64, Base64.DEFAULT) }.getOrNull()
                    if (pcm != null && pcm.isNotEmpty() && pcm.size % 2 == 0) {
                        callbacks.onAudioDelta(direction, pcm)
                    }
                }
            }
            "response.done", "response.inference_unit_finished" -> {
                callbacks.onTranslationDone(direction)
            }
            "error" -> {
                val err = json.optJSONObject("error")
                val code = err?.optString("code").orEmpty()
                val msg = err?.optString("message").orEmpty()
                if (msg.contains("SegmentEnd", ignoreCase = true)) {
                    // Server sealed this segment; seamlessly reconnect for the next turn
                    connect()
                    return
                }
                if (!code.contains("cancel", ignoreCase = true) &&
                    !msg.contains("response.cancel", ignoreCase = true)
                ) {
                    callbacks.onError("模型错误 [$code]：$msg")
                }
            }
        }
    }

    private fun eventId(): String = "evt_${UUID.randomUUID().toString().replace("-", "")}"
}
