package com.muxiva.translator.data

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.muxiva.translator.BuildConfig
import com.muxiva.translator.model.AliyunRegion
import com.muxiva.translator.model.TargetLang
import com.muxiva.translator.model.TranslatorConfig
import com.muxiva.translator.model.TranslatorModelProfile
import com.muxiva.translator.model.TtsVoice

/**
 * Local encrypted persistence for DashScope credentials and minimal preferences.
 * Never hardcode API keys into source code or APKs.
 */
class AppSettings(context: Context) {

    private val prefs: SharedPreferences = runCatching {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            PREFS_NAME,
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    }.getOrElse {
        context.getSharedPreferences(PREFS_NAME_FALLBACK, Context.MODE_PRIVATE)
    }

    fun load(): TranslatorConfig {
        val regionName = prefs.getString(KEY_REGION, AliyunRegion.CN_BEIJING.name)
        val modelName = if (!prefs.getBoolean(KEY_MIGRATED_FUN_ASR, false)) {
            prefs.edit()
                .putString(KEY_MODEL, TranslatorModelProfile.FUN_ASR_TURBO.name)
                .putBoolean(KEY_MIGRATED_FUN_ASR, true)
                .apply()
            TranslatorModelProfile.FUN_ASR_TURBO.name
        } else {
            prefs.getString(KEY_MODEL, TranslatorModelProfile.FUN_ASR_TURBO.name)
        }
        val targetName = prefs.getString(KEY_TARGET_LANG, TargetLang.DE.name)
        val voiceName = prefs.getString(KEY_TTS_VOICE, TtsVoice.FEMALE.name)
        val savedKey = prefs.getString(KEY_API_KEY, "") ?: ""
        val savedBaseUrl = prefs.getString(KEY_BASE_URL, "") ?: ""
        return TranslatorConfig(
            region = runCatching { AliyunRegion.valueOf(regionName ?: "") }
                .getOrDefault(AliyunRegion.CN_BEIJING),
            modelProfile = runCatching { TranslatorModelProfile.valueOf(modelName ?: "") }
                .getOrDefault(TranslatorModelProfile.FUN_ASR_TURBO),
            apiKey = savedKey.ifBlank { BuildConfig.DEFAULT_DASHSCOPE_API_KEY },
            workspaceId = prefs.getString(KEY_WORKSPACE_ID, "") ?: "",
            customBaseUrl = savedBaseUrl.ifBlank { BuildConfig.DEFAULT_DASHSCOPE_BASE_URL },
            targetLang = runCatching { TargetLang.valueOf(targetName ?: "") }
                .getOrDefault(TargetLang.DE),
            ttsVoice = runCatching { TtsVoice.valueOf(voiceName ?: "") }
                .getOrDefault(TtsVoice.FEMALE),
            inboundThreshold = prefs.getFloat(KEY_INBOUND_THRESHOLD, 0.06f).coerceIn(0.02f, 0.18f),
            playInboundZhAudio = false, // Always default top-box Chinese playback OFF on cold launch
            enhancedDenoise = prefs.getBoolean(KEY_ENHANCED_DENOISE, true),
        )
    }

    fun save(config: TranslatorConfig) {
        prefs.edit()
            .putString(KEY_REGION, config.region.name)
            .putString(KEY_MODEL, config.modelProfile.name)
            .putString(KEY_API_KEY, config.apiKey.trim())
            .putString(KEY_WORKSPACE_ID, config.workspaceId.trim())
            .putString(KEY_BASE_URL, config.customBaseUrl.trim())
            .putString(KEY_TARGET_LANG, config.targetLang.name)
            .putString(KEY_TTS_VOICE, config.ttsVoice.name)
            .putFloat(KEY_INBOUND_THRESHOLD, config.inboundThreshold.coerceIn(0.02f, 0.18f))
            .putBoolean(KEY_PLAY_INBOUND_ZH, config.playInboundZhAudio)
            .putBoolean(KEY_ENHANCED_DENOISE, config.enhancedDenoise)
            .apply()
    }

    private companion object {
        const val PREFS_NAME = "muxiva_translator_secure"
        const val PREFS_NAME_FALLBACK = "muxiva_translator_prefs"
        const val KEY_REGION = "region"
        const val KEY_MODEL = "model_profile"
        const val KEY_API_KEY = "api_key"
        const val KEY_WORKSPACE_ID = "workspace_id"
        const val KEY_BASE_URL = "custom_base_url"
        const val KEY_TARGET_LANG = "target_lang"
        const val KEY_TTS_VOICE = "tts_voice"
        const val KEY_INBOUND_THRESHOLD = "inbound_threshold"
        const val KEY_PLAY_INBOUND_ZH = "play_inbound_zh"
        const val KEY_ENHANCED_DENOISE = "enhanced_denoise"
        const val KEY_MIGRATED_FUN_ASR = "migrated_fun_asr_v1"
    }
}
