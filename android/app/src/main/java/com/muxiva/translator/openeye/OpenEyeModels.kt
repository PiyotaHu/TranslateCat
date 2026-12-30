package com.muxiva.translator.openeye

import android.graphics.Color
import android.graphics.PointF
import android.graphics.RectF

/**
 * Target language selectable inside Open-Eye AR camera mode.
 */
enum class OpenEyeTargetLang(val code: String, val label: String, val mtName: String) {
    ZH("zh", "中", "Chinese"),
    EN("en", "EN", "English"),
}

/**
 * One detected text line tracked in live camera preview coordinates.
 */
data class OverlayTextLine(
    val id: String,
    val sourceText: String,
    val translatedText: String,
    val rect: RectF,
    val angleDegrees: Float,
    val backgroundColor: Int,
    val textColor: Int,
    val lastSeenMs: Long,
)

/**
 * Computed background + high-contrast foreground color sampled around a text box.
 */
data class SampledColors(
    val backgroundColor: Int,
    val textColor: Int,
)

/**
 * Helper to avoid translucent unreadable colors on busy street scenes.
 */
fun contrastingTextColor(bgColor: Int): Int {
    val r = Color.red(bgColor) / 255.0
    val g = Color.green(bgColor) / 255.0
    val b = Color.blue(bgColor) / 255.0
    val luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    return if (luminance > 0.56) Color.rgb(16, 22, 32) else Color.rgb(248, 251, 255)
}

/**
 * Computes natural slight tilt angle from ML Kit corner points.
 *
 * When a portrait phone analyzes rotated sensor frames, corner ordering can occasionally yield
 * ~90° vectors which previously got clamped to 45° — ignore extreme outliers so horizontal
 * text stays cleanly upright while still matching genuinely tilted street signs.
 */
fun computeAngleDegrees(corners: Array<android.graphics.Point>?): Float {
    if (corners == null || corners.size < 2) return 0f
    val dx = (corners[1].x - corners[0].x).toDouble()
    val dy = (corners[1].y - corners[0].y).toDouble()
    if (kotlin.math.abs(dx) < 1e-3 && kotlin.math.abs(dy) < 1e-3) return 0f
    val rawDeg = Math.toDegrees(kotlin.math.atan2(dy, dx)).toFloat()
    // Ignore 90°/180° axis-swap artifacts; keep natural handheld tilt within ±20°
    return if (kotlin.math.abs(rawDeg) in 2.5f..20f) rawDeg else 0f
}

/**
 * Helper for exponential moving average smoothing on overlay boxes so text stays rock steady.
 */
fun smoothRect(prev: RectF, next: RectF, alpha: Float = 0.42f): RectF = RectF(
    prev.left + (next.left - prev.left) * alpha,
    prev.top + (next.top - prev.top) * alpha,
    prev.right + (next.right - prev.right) * alpha,
    prev.bottom + (next.bottom - prev.bottom) * alpha,
)

fun smoothPoint(prev: PointF, next: PointF, alpha: Float = 0.42f): PointF = PointF(
    prev.x + (next.x - prev.x) * alpha,
    prev.y + (next.y - prev.y) * alpha,
)
