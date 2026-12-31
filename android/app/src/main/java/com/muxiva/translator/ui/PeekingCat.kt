package com.muxiva.translator.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import com.muxiva.translator.R
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.sin
import kotlin.random.Random

/**
 * Articulated 2-layer 3D loaf kitten draped over the top-left frosted-glass card rim:
 * - `cat_body` (shoulders, fluffy chest, BOTH draped paws) stays 100% pixel-frozen!
 * - `cat_head_open` / `cat_head_blink` rotates smoothly at 60/120Hz around the exact neck pivot
 * - Swaps cleanly to `cat_wave` during lucky-cat paw waves (or on tap!)
 */
@Composable
fun PeekingCat(
    audioLevel: Float,
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    var blinking by remember { mutableStateOf(false) }
    var waving by remember { mutableStateOf(false) }
    var tapCount by remember { mutableIntStateOf(0) }
    val tapTilt = remember { Animatable(0f) }

    val inf = rememberInfiniteTransition(label = "smooth_head")
    val phase by inf.animateFloat(
        initialValue = 0f,
        targetValue = (Math.PI * 2.0).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(6800, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "phase",
    )
    val breath by inf.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(2200, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "breath",
    )

    // Natural blink & occasional double-blink
    LaunchedEffect(Unit) {
        while (true) {
            delay(Random.nextLong(2600L, 4800L))
            if (!waving) {
                blinking = true
                delay(150L)
                blinking = false
                if (Random.nextFloat() < 0.30f) {
                    delay(120L)
                    blinking = true
                    delay(140L)
                    blinking = false
                }
            }
        }
    }

    // Periodic lucky-cat wave
    LaunchedEffect(Unit) {
        delay(2600L)
        while (true) {
            waving = true
            delay(360L)
            waving = false
            delay(180L)
            waving = true
            delay(420L)
            waving = false
            delay(Random.nextLong(6500L, 10000L))
        }
    }

    // Tap reaction
    LaunchedEffect(tapCount) {
        if (tapCount == 0) return@LaunchedEffect
        launch {
            waving = true
            delay(280L)
            waving = false
            delay(140L)
            waving = true
            delay(320L)
            waving = false
        }
        launch {
            blinking = true
            delay(360L)
            blinking = false
        }
        tapTilt.animateTo(-5.2f, tween(180, easing = FastOutSlowInEasing))
        tapTilt.animateTo(5.2f, tween(220, easing = FastOutSlowInEasing))
        tapTilt.animateTo(0f, tween(240, easing = FastOutSlowInEasing))
    }

    val smoothAngle = (sin(phase.toDouble()) * 4.8 + sin(phase.toDouble() * 2.0) * 1.1).toFloat() + tapTilt.value
    val interaction = remember { MutableInteractionSource() }

    Box(
        modifier = modifier
            .size(width = 86.dp, height = 88.dp)
            .clickable(interactionSource = interaction, indication = null) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                tapCount += 1
            },
        contentAlignment = Alignment.BottomCenter,
    ) {
        if (waving) {
            Image(
                painter = painterResource(id = R.drawable.cat_wave),
                contentDescription = "翻译喵",
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            // 1. Completely frozen body + draped cream paws
            Image(
                painter = painterResource(id = R.drawable.cat_body),
                contentDescription = null,
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
            // 2. Smooth 60/120Hz rotating HEAD ONLY around exact neck pivot
            Image(
                painter = painterResource(
                    id = if (blinking) R.drawable.cat_head_blink else R.drawable.cat_head_open,
                ),
                contentDescription = "翻译喵",
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        transformOrigin = TransformOrigin(0.422f, 0.670f)
                        rotationZ = smoothAngle
                        translationY = -breath * 2.2f
                    },
            )
        }
    }
}
