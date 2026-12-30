package com.muxiva.translator.openeye

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.util.Base64
import android.util.LruCache
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import com.muxiva.translator.model.TranslatorConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Hybrid ultra-low-latency translation engine for Open-Eye Mode:
 * 1. LRU cache hit -> 0 ms instant overlay
 * 2. Aliyun `qwen-mt-turbo` batch translation (1 HTTP call for all unseen lines on screen)
 * 3. Google ML Kit offline translator fallback (works in German U-Bahn / no API key)
 * 4. Optional `qwen3-vl-plus` HD refine when user taps Freeze/Refine on tricky menus
 */
class OpenEyeTranslator {

    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(12, TimeUnit.SECONDS)
        .build()

    private val cache = LruCache<String, String>(600)
    private val mlTranslators = mutableMapOf<String, Translator>()
    private val inFlight = mutableSetOf<String>()

    fun getCached(text: String, target: OpenEyeTargetLang): String? =
        cache.get(cacheKey(text, target))

    fun putCached(text: String, target: OpenEyeTargetLang, translated: String) {
        if (translated.isNotBlank()) {
            cache.put(cacheKey(text, target), translated)
        }
    }

    private fun cacheKey(text: String, target: OpenEyeTargetLang): String =
        "${target.code}::${text.trim().lowercase()}"

    /**
     * Batch-translates only unseen texts. Deduplicates in-flight entries so moving frames
     * never flood the API.
     */
    suspend fun translateBatch(
        texts: List<String>,
        target: OpenEyeTargetLang,
        config: TranslatorConfig,
    ): Map<String, String> = withContext(Dispatchers.IO) {
        val uniqueNew = synchronized(inFlight) {
            texts.map { it.trim() }
                .filter { it.length >= 2 && getCached(it, target) == null }
                .distinct()
                .filter { !inFlight.contains(cacheKey(it, target)) }
                .take(16)
                .also { list -> list.forEach { inFlight.add(cacheKey(it, target)) } }
        }
        if (uniqueNew.isEmpty()) return@withContext emptyMap()

        try {
            val result = if (config.apiKey.isNotBlank()) {
                translateBatchWithAliyun(uniqueNew, target, config)
                    .ifEmpty { translateBatchOffline(uniqueNew, target) }
            } else {
                translateBatchOffline(uniqueNew, target)
            }
            result.forEach { (src, dst) -> putCached(src, target, dst) }
            result
        } finally {
            synchronized(inFlight) {
                uniqueNew.forEach { inFlight.remove(cacheKey(it, target)) }
            }
        }
    }

    private fun translateBatchWithAliyun(
        items: List<String>,
        target: OpenEyeTargetLang,
        config: TranslatorConfig,
    ): Map<String, String> {
        val url = config.region.httpChatCompletionsUrl(config.customBaseUrl, config.workspaceId)
        val joined = items.joinToString("\n") { it.replace("\n", " ") }

        val body = JSONObject()
            .put("model", "qwen-mt-flash")
            .put(
                "messages",
                JSONArray().put(
                    JSONObject().put("role", "user").put("content", joined),
                ),
            )
            .put(
                "translation_options",
                JSONObject()
                    .put("source_lang", "auto")
                    .put("target_lang", target.mtName),
            )

        val req = Request.Builder()
            .url(url)
            .addHeader("Authorization", "Bearer ${config.apiKey}")
            .post(body.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .build()

        return runCatching {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@use emptyMap()
                val root = JSONObject(resp.body?.string().orEmpty())
                val content = root.optJSONArray("choices")
                    ?.optJSONObject(0)
                    ?.optJSONObject("message")
                    ?.optString("content")
                    .orEmpty()
                val lines = content.split("\n").map { it.trim() }
                if (lines.size == items.size) {
                    items.zip(lines).toMap()
                } else {
                    emptyMap()
                }
            }
        }.getOrDefault(emptyMap())
    }

    private suspend fun translateBatchOffline(
        items: List<String>,
        target: OpenEyeTargetLang,
    ): Map<String, String> {
        val destCode = if (target == OpenEyeTargetLang.ZH) {
            TranslateLanguage.CHINESE
        } else {
            TranslateLanguage.ENGLISH
        }
        val sourceCode = TranslateLanguage.GERMAN
        val translator = getOrCreateOfflineTranslator(sourceCode, destCode)
        val ready = ensureModelDownloaded(translator)
        if (!ready) return emptyMap()

        val out = mutableMapOf<String, String>()
        for (item in items) {
            val translated = runCatching { translateOneOffline(translator, item) }.getOrNull()
            if (!translated.isNullOrBlank()) {
                out[item] = translated
            }
        }
        return out
    }

    /**
     * Optional HD single-frame refinement using the user's configured `qwen3-vl-plus` model
     * when the camera is frozen on a dense German menu or stylized sign.
     */
    suspend fun refineFrozenFrame(
        bitmap: Bitmap,
        target: OpenEyeTargetLang,
        config: TranslatorConfig,
    ): String? = withContext(Dispatchers.IO) {
        if (config.apiKey.isBlank()) return@withContext null
        val jpeg = ByteArrayOutputStream().use { bos ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 78, bos)
            bos.toByteArray()
        }
        val b64 = Base64.encodeToString(jpeg, Base64.NO_WRAP)
        val url = config.region.httpChatCompletionsUrl(config.customBaseUrl, config.workspaceId)
        val targetName = if (target == OpenEyeTargetLang.ZH) "简体中文" else "English"

        val prompt = "请识别图中所有外文（德语/英语）文字并简洁翻译为$targetName，按「原文 → 译文」逐行输出，不要多余解释。"
        val contentArr = JSONArray()
            .put(JSONObject().put("type", "text").put("text", prompt))
            .put(
                JSONObject()
                    .put("type", "image_url")
                    .put("image_url", JSONObject().put("url", "data:image/jpeg;base64,$b64")),
            )

        val body = JSONObject()
            .put("model", "qwen3-vl-plus")
            .put(
                "messages",
                JSONArray().put(JSONObject().put("role", "user").put("content", contentArr)),
            )

        val req = Request.Builder()
            .url(url)
            .addHeader("Authorization", "Bearer ${config.apiKey}")
            .post(body.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .build()

        runCatching {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                val root = JSONObject(resp.body?.string().orEmpty())
                root.optJSONArray("choices")
                    ?.optJSONObject(0)
                    ?.optJSONObject("message")
                    ?.optString("content")
                    ?.trim()
            }
        }.getOrNull()
    }

    private fun getOrCreateOfflineTranslator(source: String, target: String): Translator {
        val key = "$source->$target"
        return synchronized(mlTranslators) {
            mlTranslators.getOrPut(key) {
                Translation.getClient(
                    TranslatorOptions.Builder()
                        .setSourceLanguage(source)
                        .setTargetLanguage(target)
                        .build(),
                )
            }
        }
    }

    private suspend fun ensureModelDownloaded(translator: Translator): Boolean =
        suspendCancellableCoroutine { cont ->
            val conditions = DownloadConditions.Builder().build()
            translator.downloadModelIfNeeded(conditions)
                .addOnSuccessListener { if (cont.isActive) cont.resume(true) }
                .addOnFailureListener { if (cont.isActive) cont.resume(false) }
        }

    private suspend fun translateOneOffline(translator: Translator, text: String): String =
        suspendCancellableCoroutine { cont ->
            translator.translate(text)
                .addOnSuccessListener { result -> if (cont.isActive) cont.resume(result) }
                .addOnFailureListener { if (cont.isActive) cont.resume("") }
        }

    /**
     * Samples border pixels around a detected text box to match the sign/menu background color
     * seamlessly so the overlaid translation looks printed right on top.
     */
    fun sampleColors(bitmap: Bitmap, box: Rect): SampledColors {
        val w = bitmap.width
        val h = bitmap.height
        val pad = 4
        val left = (box.left - pad).coerceIn(0, w - 1)
        val right = (box.right + pad).coerceIn(0, w - 1)
        val top = (box.top - pad).coerceIn(0, h - 1)
        val bottom = (box.bottom + pad).coerceIn(0, h - 1)

        var rSum = 0L
        var gSum = 0L
        var bSum = 0L
        var count = 0

        val stepX = maxOf(1, (right - left) / 10)
        for (x in left..right step stepX) {
            for (y in intArrayOf(top, bottom)) {
                val c = bitmap.getPixel(x, y)
                rSum += Color.red(c)
                gSum += Color.green(c)
                bSum += Color.blue(c)
                count++
            }
        }
        val stepY = maxOf(1, (bottom - top) / 4)
        for (y in top..bottom step stepY) {
            for (x in intArrayOf(left, right)) {
                val c = bitmap.getPixel(x, y)
                rSum += Color.red(c)
                gSum += Color.green(c)
                bSum += Color.blue(c)
                count++
            }
        }
        val bg = if (count > 0) {
            Color.rgb((rSum / count).toInt(), (gSum / count).toInt(), (bSum / count).toInt())
        } else {
            Color.rgb(20, 28, 42)
        }
        return SampledColors(
            backgroundColor = bg,
            textColor = contrastingTextColor(bg),
        )
    }

    fun close() {
        synchronized(mlTranslators) {
            mlTranslators.values.forEach { runCatching { it.close() } }
            mlTranslators.clear()
        }
    }
}
