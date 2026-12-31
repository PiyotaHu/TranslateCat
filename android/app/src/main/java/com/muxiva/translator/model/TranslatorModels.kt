package com.muxiva.translator.model

import kotlinx.serialization.Serializable

/**
 * Available Alibaba Cloud Model Studio (DashScope) regions.
 *
 * When physically in Germany, `EU_CENTRAL_1` (Frankfurt) cuts network RTT to ~10-30ms
 * compared to ~180-260ms for Beijing (`CN_BEIJING`). API Key and Workspace ID must
 * match the selected region.
 */
@Serializable
enum class AliyunRegion(
    val displayName: String,
    val regionCode: String,
    val defaultHttpBaseUrl: String,
) {
    CN_BEIJING(
        displayName = "华北2（北京）· cn-beijing",
        regionCode = "cn-beijing",
        defaultHttpBaseUrl = "https://dashscope.aliyuncs.com/compatible-mode/v1",
    ),
    EU_CENTRAL_1(
        displayName = "德国（法兰克福）· eu-central-1",
        regionCode = "eu-central-1",
        defaultHttpBaseUrl = "https://dashscope-eu.aliyuncs.com/compatible-mode/v1",
    ),
    AP_SOUTHEAST_1(
        displayName = "新加坡 · ap-southeast-1",
        regionCode = "ap-southeast-1",
        defaultHttpBaseUrl = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
    );

    fun realtimeWsUrl(workspaceId: String, model: String): String {
        val cleanWs = workspaceId.trim()
        val encodedModel = java.net.URLEncoder.encode(model, "UTF-8")
        if (cleanWs.isBlank()) {
            val host = when (this) {
                CN_BEIJING -> "dashscope.aliyuncs.com"
                EU_CENTRAL_1 -> "dashscope-eu.aliyuncs.com"
                AP_SOUTHEAST_1 -> "dashscope-intl.aliyuncs.com"
            }
            return "wss://$host/api-ws/v1/realtime?model=$encodedModel"
        }
        return "wss://$cleanWs.$regionCode.maas.aliyuncs.com/api-ws/v1/realtime?model=$encodedModel"
    }

    fun httpChatCompletionsUrl(customBaseUrl: String, workspaceId: String): String {
        val cleanWs = workspaceId.trim()
        val base = customBaseUrl.trim().trimEnd('/').ifBlank {
            if (cleanWs.isBlank() || this == CN_BEIJING) {
                defaultHttpBaseUrl
            } else {
                "https://$cleanWs.$regionCode.maas.aliyuncs.com/compatible-mode/v1"
            }
        }
        return "$base/chat/completions"
    }
}

/**
 * Selectable translation model profiles exposed in the Settings sheet.
 */
@Serializable
enum class TranslatorModelProfile(
    val displayName: String,
    val modelId: String,
    val isCascade: Boolean,
    val isFunAsr: Boolean = false,
) {
    FUN_ASR_TURBO(
        displayName = "超速流式：fun-asr + qwen-mt-flash + TTS（最快推荐）",
        modelId = "fun-asr-realtime",
        isCascade = true,
        isFunAsr = true,
    ),
    CASCADE_FAST(
        displayName = "级联模式：qwen3-asr + qwen-mt-flash + TTS",
        modelId = "qwen-mt-flash",
        isCascade = true,
        isFunAsr = false,
    ),
    LIVETRANSLATE_3_8(
        displayName = "qwen3.8-livetranslate-flash-realtime",
        modelId = "qwen3.8-livetranslate-flash-realtime",
        isCascade = false,
    ),
    OMNI_3_8(
        displayName = "qwen3.8-omni-flash-realtime",
        modelId = "qwen3.8-omni-flash-realtime",
        isCascade = false,
    ),
}

@Serializable
enum class TargetLang(val code: String, val label: String, val zhName: String) {
    DE("de", "DE", "德语"),
    EN("en", "EN", "英语"),
}

enum class Direction {
    THEM_TO_ME,
    ME_TO_THEM,
}

@Serializable
enum class TtsVoice(val voiceId: String, val displayName: String) {
    FEMALE("Serena", "女声 · 沉稳 (Serena)"),
    MALE("Ethan", "男声 · 沉稳 (Ethan)"),
}

data class TranslatorConfig(
    val region: AliyunRegion = AliyunRegion.CN_BEIJING,
    val modelProfile: TranslatorModelProfile = TranslatorModelProfile.FUN_ASR_TURBO,
    val apiKey: String = "",
    val workspaceId: String = "",
    val customBaseUrl: String = "",
    val targetLang: TargetLang = TargetLang.DE,
    val ttsVoice: TtsVoice = TtsVoice.FEMALE,
    val inboundThreshold: Float = 0.06f,
    val playInboundZhAudio: Boolean = false,
    val enhancedDenoise: Boolean = true,
) {
    val isConfigured: Boolean
        get() = apiKey.isNotBlank()
}

data class TranslatorUiState(
    val config: TranslatorConfig = TranslatorConfig(),
    val isListeningThem: Boolean = false,
    val isSpeakingMe: Boolean = false,
    val isPlayingOutput: Boolean = false,
    val themZhSubtitle: String = "",
    val themZhHistory: List<String> = emptyList(),
    val themSourcePreview: String = "",
    val meTranslatedText: String = "",
    val meOriginalText: String = "",
    val canReplayLastOutbound: Boolean = false,
    val connectionError: String? = null,
    val audioLevel: Float = 0f,
    val waveBars: List<Float> = List(7) { 0f },
    val usingRustCore: Boolean = false,
)
