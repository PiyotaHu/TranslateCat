package com.muxiva.translator.ui.theme

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeChild

/**
 * Apple-inspired light-blue Liquid Glass palette.
 */
object GlassColors {
    val BgTop = Color(0xFFEEF6FF)
    val BgMid = Color(0xFFD7ECFF)
    val BgBottom = Color(0xFFCFE6FF)

    val BlobPrimary = Color(0xFF70BAFF)
    val BlobSecondary = Color(0xFF8FD0FA)
    val BlobAccent = Color(0xFF5FA8F8)

    val CardTintTop = Color(0x94E8F4FF)
    val CardTintMid = Color(0x5CCDE8FF)
    val CardTintBottom = Color(0x78DEF1FF)
    val CardBorderTop = Color(0xD6FFFFFF)
    val CardBorderBottom = Color(0x5280BAF0)
    val CardShadow = Color(0x2B2876C6)

    val PillSurface = Color(0x88FFFFFF)
    val PillBorder = Color(0xCCFFFFFF)

    val AccentBlue = Color(0xFF2B7DE9)
    val AccentBlueLight = Color(0xFF55B0FA)
    val InkPrimary = Color(0xE80F1E33)
    val InkSecondary = Color(0x8F18365A)
    val InkMuted = Color(0x6E274B74)
}

private val MuxivaLightScheme = lightColorScheme(
    primary = GlassColors.AccentBlue,
    onPrimary = Color.White,
    background = GlassColors.BgTop,
    onBackground = GlassColors.InkPrimary,
    surface = GlassColors.CardTintTop,
    onSurface = GlassColors.InkPrimary,
)

@Composable
fun MuxivaGlassTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = MuxivaLightScheme,
        content = content,
    )
}

/**
 * Breathing ice-blue ambient mesh background giving frosted glass real refraction depth.
 */
@Composable
fun AmbientIceBackground(modifier: Modifier = Modifier) {
    val infinite = rememberInfiniteTransition(label = "ice_ambient")
    val drift by infinite.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 12_000, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "drift",
    )

    Canvas(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.linearGradient(
                    colors = listOf(GlassColors.BgTop, GlassColors.BgMid, GlassColors.BgBottom),
                ),
            ),
    ) {
        val w = size.width
        val h = size.height

        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(GlassColors.BlobPrimary.copy(alpha = 0.56f), Color.Transparent),
                center = Offset(w * (0.14f + 0.09f * drift), h * (0.16f + 0.05f * drift)),
                radius = w * 0.72f,
            ),
            radius = w * 0.72f,
            center = Offset(w * (0.14f + 0.09f * drift), h * (0.16f + 0.05f * drift)),
        )

        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(GlassColors.BlobSecondary.copy(alpha = 0.62f), Color.Transparent),
                center = Offset(w * (0.90f - 0.10f * drift), h * (0.48f - 0.06f * drift)),
                radius = w * 0.80f,
            ),
            radius = w * 0.80f,
            center = Offset(w * (0.90f - 0.10f * drift), h * (0.48f - 0.06f * drift)),
        )

        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(GlassColors.BlobAccent.copy(alpha = 0.44f), Color.Transparent),
                center = Offset(w * (0.30f + 0.12f * drift), h * (0.88f - 0.05f * drift)),
                radius = w * 0.68f,
            ),
            radius = w * 0.68f,
            center = Offset(w * (0.30f + 0.12f * drift), h * (0.88f - 0.05f * drift)),
        )
    }
}

/**
 * Light-blue frosted glass card modifier backed by Haze (API 31+ RenderEffect blur,
 * graceful translucent tint fallback on older Android versions).
 */
fun Modifier.liquidGlassCard(
    hazeState: HazeState,
    shape: Shape = RoundedCornerShape(30.dp),
    elevation: Dp = 18.dp,
): Modifier = this
    .shadow(
        elevation = elevation,
        shape = shape,
        ambientColor = GlassColors.CardShadow,
        spotColor = GlassColors.CardShadow,
    )
    .clip(shape)
    .hazeChild(
        state = hazeState,
        style = HazeStyle(
            backgroundColor = GlassColors.CardTintMid,
            tint = HazeTint(Color(0x4AD4EBFF)),
            blurRadius = 28.dp,
            noiseFactor = 0.03f,
        ),
    )
    .background(
        brush = Brush.linearGradient(
            colors = listOf(
                GlassColors.CardTintTop,
                GlassColors.CardTintMid,
                GlassColors.CardTintBottom,
            ),
        ),
        shape = shape,
    )
    .border(
        width = 1.dp,
        brush = Brush.linearGradient(
            colors = listOf(
                GlassColors.CardBorderTop,
                Color(0x66FFFFFF),
                GlassColors.CardBorderBottom,
            ),
        ),
        shape = shape,
    )

fun Modifier.liquidGlassPill(shape: Shape = RoundedCornerShape(999.dp)): Modifier = this
    .clip(shape)
    .background(GlassColors.PillSurface, shape)
    .border(width = 1.dp, color = GlassColors.PillBorder, shape = shape)
