package com.muxiva.translator.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import android.content.Context
import android.view.HapticFeedbackConstants
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.muxiva.translator.model.TargetLang
import com.muxiva.translator.model.TranslatorUiState
import com.muxiva.translator.ui.theme.AmbientIceBackground
import com.muxiva.translator.ui.theme.GlassColors
import com.muxiva.translator.ui.theme.liquidGlassCard
import com.muxiva.translator.ui.theme.liquidGlassPill
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.haze

/**
 * Ultra-minimal main screen: ONLY a floating gear icon + TWO light-blue frosted-glass cards.
 */
@Composable
fun TranslatorScreen(
    state: TranslatorUiState,
    onToggleListenThem: () -> Unit,
    onSelectTargetLang: (TargetLang) -> Unit,
    onPressSpeakMe: () -> Unit,
    onReleaseSpeakMe: () -> Unit,
    onReplayLastOutbound: () -> Unit,
    onOpenEye: () -> Unit,
    onOpenSettings: () -> Unit,
) {
    val hazeState = remember { HazeState() }
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("fanyimiao_ui", Context.MODE_PRIVATE) }
    var showQuickGuide by remember { mutableStateOf(!prefs.getBoolean("has_seen_quick_guide", false)) }

    Box(modifier = Modifier.fillMaxSize()) {
        // Real-time blur source layer
        AmbientIceBackground(modifier = Modifier.haze(state = hazeState))

        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Top bar: airy space on left for peeking 3D kitten, minimal eye + settings on right
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 18.dp, start = 2.dp, end = 2.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .liquidGlassPill(CircleShape)
                        .clickable(onClick = onOpenEye),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Visibility,
                        contentDescription = "开眼模式",
                        tint = GlassColors.AccentBlue,
                        modifier = Modifier.size(19.dp),
                    )
                }
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .liquidGlassPill(CircleShape)
                        .clickable(onClick = onOpenSettings),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Settings,
                        contentDescription = "设置",
                        tint = GlassColors.InkSecondary,
                        modifier = Modifier.size(19.dp),
                    )
                }
            }

            // CARD 1 (TOP): Them — with animated orange kitten perched on top-left glass rim
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
            ) {
                ThemGlassCard(
                    hazeState = hazeState,
                    zhHistory = state.themZhHistory,
                    zhCurrent = state.themZhSubtitle,
                    sourcePreview = state.themSourcePreview,
                    isListening = state.isListeningThem,
                    waveBars = if (state.isListeningThem) state.waveBars else List(7) { 0f },
                    errorText = state.connectionError,
                    onTogglePause = onToggleListenThem,
                    modifier = Modifier.fillMaxSize(),
                )
                PeekingCat(
                    audioLevel = if (state.isListeningThem) state.audioLevel else 0f,
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .offset(x = 20.dp, y = (-74).dp),
                )
            }

            // CARD 2 (BOTTOM): Me — Push-to-Talk Chinese -> DE or EN voice playback
            MeGlassCard(
                hazeState = hazeState,
                translatedText = state.meTranslatedText,
                originalText = state.meOriginalText,
                targetLang = state.config.targetLang,
                isSpeaking = state.isSpeakingMe,
                canReplay = state.canReplayLastOutbound,
                audioLevel = if (state.isSpeakingMe) state.audioLevel else 0f,
                waveBars = if (state.isSpeakingMe) state.waveBars else List(7) { 0f },
                onSelectTargetLang = onSelectTargetLang,
                onPressSpeak = onPressSpeakMe,
                onReleaseSpeak = onReleaseSpeakMe,
                onReplay = onReplayLastOutbound,
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
            )
        }

        if (showQuickGuide) {
            QuickGuideOverlay(
                onDismiss = {
                    prefs.edit().putBoolean("has_seen_quick_guide", true).apply()
                    showQuickGuide = false
                },
            )
        }
    }
}

@Composable
private fun QuickGuideOverlay(onDismiss: () -> Unit) {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(0x520F223A))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onDismiss,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            modifier = Modifier
                .padding(horizontal = 24.dp)
                .fillMaxWidth()
                .shadow(20.dp, RoundedCornerShape(26.dp), ambientColor = Color(0x2E102845), spotColor = Color(0x2E102845))
                .clip(RoundedCornerShape(26.dp))
                .background(
                    Brush.linearGradient(
                        colors = listOf(Color(0xF0FFFFFF), Color(0xE8EAF3FF)),
                    ),
                )
                .border(1.2.dp, Color.White.copy(alpha = 0.88f), RoundedCornerShape(26.dp))
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = {},
                )
                .padding(horizontal = 22.dp, vertical = 24.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Text(
                text = "快速上手",
                fontSize = 19.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color(0xFF102845),
                modifier = Modifier.align(Alignment.CenterHorizontally),
            )

            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                GuideRow(
                    icon = Icons.Rounded.PlayArrow,
                    tint = GlassColors.AccentBlue,
                    title = "顶部播放键",
                    detail = "点开开始收听对方说话并翻译，不用时暂停",
                )
                GuideRow(
                    icon = Icons.Rounded.Mic,
                    tint = Color(0xFF2068CC),
                    title = "底部麦克风",
                    detail = "按住说中文，松开自动翻译并播报",
                )
                GuideRow(
                    icon = Icons.Rounded.Visibility,
                    tint = Color(0xFF3B8AEF),
                    title = "右上开眼模式",
                    detail = "对准路牌、菜单或屏幕实时翻译，支持横屏与定格",
                )
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(CircleShape)
                    .background(GlassColors.AccentBlue)
                    .clickable(onClick = onDismiss)
                    .padding(vertical = 12.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = "知道了",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                )
            }
        }
    }
}

@Composable
private fun GuideRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    detail: String,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .background(tint),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = Color.White,
                modifier = Modifier.size(18.dp),
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color(0xFF102845),
            )
            Text(
                text = detail,
                fontSize = 13.sp,
                color = Color(0xD9274B74),
                lineHeight = 18.sp,
            )
        }
    }
}

@Composable
private fun ThemGlassCard(
    hazeState: HazeState,
    zhHistory: List<String>,
    zhCurrent: String,
    sourcePreview: String,
    isListening: Boolean,
    waveBars: List<Float>,
    errorText: String?,
    onTogglePause: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val dotColor by animateColorAsState(
        targetValue = if (isListening) GlassColors.AccentBlue else GlassColors.InkMuted,
        label = "them_dot",
    )

    Column(
        modifier = modifier
            .liquidGlassCard(hazeState = hazeState)
            .padding(22.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                Text(
                    text = "德语 / 英语 → 中文",
                    color = GlassColors.InkSecondary,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = 0.2.sp,
                )
            }

            // Prominent TRUE audio-reactive waveform right next to Pause || button
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                LiveVolumeWaveform(active = isListening, bars = waveBars)

                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .liquidGlassPill(CircleShape)
                        .clickable(onClick = onTogglePause),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = if (isListening) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        contentDescription = if (isListening) "暂停识别" else "继续识别",
                        tint = if (isListening) GlassColors.AccentBlue else GlassColors.InkSecondary,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
        }

        val scrollState = rememberScrollState()
        LaunchedEffect(zhHistory.size, zhCurrent) {
            scrollState.animateScrollTo(scrollState.maxValue)
        }

        if (!isListening && zhHistory.isEmpty() && zhCurrent.isBlank()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(
                    modifier = Modifier
                        .size(68.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(
                                listOf(Color(0xFF55B0FA), GlassColors.AccentBlue),
                            ),
                        )
                        .clickable(onClick = onTogglePause),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.PlayArrow,
                        contentDescription = "开始监听",
                        tint = Color.White,
                        modifier = Modifier.size(34.dp),
                    )
                }
                if (errorText != null) {
                    Spacer(modifier = Modifier.height(10.dp))
                    Text(
                        text = errorText,
                        color = Color(0xFFC0392B),
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
        } else {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .verticalScroll(scrollState),
                    verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.Bottom),
                ) {
                    if (zhHistory.isEmpty() && zhCurrent.isBlank()) {
                        Text(
                            text = errorText ?: "…",
                            color = if (errorText != null) Color(0xFFC0392B) else GlassColors.InkMuted,
                            fontSize = if (errorText != null) 15.sp else 26.sp,
                            lineHeight = if (errorText != null) 22.sp else 36.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    } else {
                        zhHistory.forEachIndexed { idx, line ->
                            val isLatest = zhCurrent.isBlank() && idx == zhHistory.lastIndex
                            Text(
                                text = line,
                                color = if (isLatest) GlassColors.InkPrimary else GlassColors.InkSecondary,
                                fontSize = if (isLatest) 24.sp else 18.sp,
                                lineHeight = if (isLatest) 33.sp else 26.sp,
                                fontWeight = if (isLatest) FontWeight.SemiBold else FontWeight.Normal,
                            )
                        }
                        if (zhCurrent.isNotBlank()) {
                            Text(
                                text = zhCurrent,
                                color = GlassColors.InkPrimary,
                                fontSize = 24.sp,
                                lineHeight = 33.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    }
                    if (sourcePreview.isNotBlank()) {
                        Spacer(modifier = Modifier.height(2.dp))
                        Text(
                            text = sourcePreview,
                            color = GlassColors.InkMuted,
                            fontSize = 13.sp,
                            lineHeight = 19.sp,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                if (!isListening) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.Center)
                            .size(62.dp)
                            .clip(CircleShape)
                            .background(
                                Brush.linearGradient(
                                    listOf(Color(0xF055B0FA), Color(0xF02B7DE9)),
                                ),
                            )
                            .clickable(onClick = onTogglePause),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.PlayArrow,
                            contentDescription = "继续监听",
                            tint = Color.White,
                            modifier = Modifier.size(30.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun MeGlassCard(
    hazeState: HazeState,
    translatedText: String,
    originalText: String,
    targetLang: TargetLang,
    isSpeaking: Boolean,
    canReplay: Boolean,
    audioLevel: Float,
    waveBars: List<Float>,
    onSelectTargetLang: (TargetLang) -> Unit,
    onPressSpeak: () -> Unit,
    onReleaseSpeak: () -> Unit,
    onReplay: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val view = LocalView.current
    val haptic = LocalHapticFeedback.current
    val btnScale by animateFloatAsState(
        targetValue = if (isSpeaking) (0.94f + audioLevel * 0.14f) else 1f,
        animationSpec = tween(durationMillis = 120),
        label = "ptt_scale",
    )

    Column(
        modifier = modifier
            .liquidGlassCard(hazeState = hazeState)
            .padding(22.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(
                            if (isSpeaking) GlassColors.AccentBlue else GlassColors.AccentBlueLight.copy(alpha = 0.7f),
                        ),
                )
                Text(
                    text = "中 → ${targetLang.zhName}",
                    color = GlassColors.InkSecondary,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = 0.2.sp,
                )
            }

            // Segmented DE | EN toggle
            Row(
                modifier = Modifier
                    .height(34.dp)
                    .liquidGlassPill()
                    .padding(3.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TargetLang.entries.forEach { lang ->
                    val selected = lang == targetLang
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (selected) GlassColors.AccentBlue else Color.Transparent)
                            .clickable { onSelectTargetLang(lang) }
                            .padding(horizontal = 14.dp, vertical = 4.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = lang.label,
                            color = if (selected) Color.White else GlassColors.InkSecondary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            verticalArrangement = Arrangement.Center,
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.Top,
            ) {
                Text(
                    text = when {
                        translatedText.isNotBlank() -> translatedText
                        isSpeaking -> "正在听你说中文…"
                        else -> "…"
                    },
                    color = if (translatedText.isNotBlank()) GlassColors.InkPrimary else GlassColors.InkMuted,
                    fontSize = if (translatedText.isNotBlank()) 24.sp else 18.sp,
                    lineHeight = 33.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 5,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (canReplay && translatedText.isNotBlank()) {
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(Color(0xB8FFFFFF))
                            .border(1.dp, Color(0xE6FFFFFF), CircleShape)
                            .clickable(onClick = onReplay),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.VolumeUp,
                            contentDescription = "重播",
                            tint = GlassColors.AccentBlue,
                            modifier = Modifier.size(17.dp),
                        )
                    }
                }
            }
            if (originalText.isNotBlank()) {
                Spacer(modifier = Modifier.height(10.dp))
                Text(
                    text = originalText,
                    color = GlassColors.InkSecondary,
                    fontSize = 15.sp,
                    lineHeight = 22.sp,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // Bottom Push-to-Talk mic with concentric water ripples + symmetric live voice waveforms + haptics
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(92.dp),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            LiveVolumeWaveform(
                active = isSpeaking,
                bars = waveBars.reversed(),
                maxBarHeightDp = 38f,
                modifier = Modifier.padding(end = 18.dp),
            )

            Box(
                modifier = Modifier.size(92.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (isSpeaking) {
                    WaterRippleRings(level = audioLevel)
                }

                Box(
                    modifier = Modifier
                        .size(70.dp)
                        .scale(btnScale)
                        .shadow(
                            elevation = if (isSpeaking) 22.dp else 14.dp,
                            shape = CircleShape,
                            ambientColor = GlassColors.AccentBlue.copy(alpha = 0.50f),
                            spotColor = GlassColors.AccentBlue.copy(alpha = 0.50f),
                        )
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(
                                colors = if (isSpeaking) {
                                    listOf(Color(0xFF42A2FF), Color(0xFF155AD1))
                                } else {
                                    listOf(GlassColors.AccentBlueLight, GlassColors.AccentBlue)
                                },
                            ),
                        )
                        .pointerInput(Unit) {
                            awaitEachGesture {
                                awaitFirstDown(requireUnconsumed = false)
                                // Crisp firm haptic on press
                                view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                                onPressSpeak()
                                waitForUpOrCancellation()
                                // Subtle release confirmation haptic
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                onReleaseSpeak()
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Mic,
                        contentDescription = "按住说话",
                        tint = Color.White,
                        modifier = Modifier.size(30.dp),
                    )
                }
            }

            LiveVolumeWaveform(
                active = isSpeaking,
                bars = waveBars,
                maxBarHeightDp = 38f,
                modifier = Modifier.padding(start = 18.dp),
            )
        }
    }
}

/**
 * Three staggered expanding liquid-blue concentric water ripples radiating from the mic while held.
 */
@Composable
private fun WaterRippleRings(level: Float) {
    val transition = rememberInfiniteTransition(label = "water_ripple")
    val p1 by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1500, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "r1",
    )
    val p2 = (p1 + 0.33f) % 1f
    val p3 = (p1 + 0.66f) % 1f

    Canvas(modifier = Modifier.size(144.dp)) {
        val baseRadius = size.minDimension * 0.25f
        val extra = size.minDimension * (0.24f + level * 0.14f)
        for (p in listOf(p1, p2, p3)) {
            val radius = baseRadius + extra * p
            val alpha = (1f - p) * (0.48f + level * 0.30f)
            drawCircle(
                color = GlassColors.AccentBlue.copy(alpha = alpha.coerceIn(0f, 0.78f)),
                radius = radius,
                style = androidx.compose.ui.graphics.drawscope.Stroke(width = (3.5f * (1f - p) + 1.2f).dp.toPx()),
            )
        }
    }
}

/**
 * TRUE audio-reactive 7-bar waveform: stays completely calm & flat in silence,
 * leaps dramatically with real voice energy (zero fake idle animation).
 */
@Composable
private fun LiveVolumeWaveform(
    active: Boolean,
    bars: List<Float>,
    maxBarHeightDp: Float = 36f,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier.height(maxBarHeightDp.dp),
        horizontalArrangement = Arrangement.spacedBy(3.5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val weights = listOf(0.62f, 0.85f, 1.0f, 0.92f, 1.0f, 0.80f, 0.58f)
        for (i in 0 until 7) {
            val raw = if (active) bars.getOrElse(i) { 0f } else 0f
            val targetH = (5f + (maxBarHeightDp - 5f) * raw * weights[i]).dp
            val animatedH by animateDpAsState(
                targetValue = targetH,
                animationSpec = tween(durationMillis = 70),
                label = "bar_$i",
            )
            Box(
                modifier = Modifier
                    .width(4.5.dp)
                    .height(animatedH)
                    .clip(RoundedCornerShape(999.dp))
                    .background(
                        when {
                            !active -> GlassColors.InkMuted.copy(alpha = 0.22f)
                            raw > 0.08f -> GlassColors.AccentBlue.copy(alpha = (0.65f + raw * 0.35f).coerceIn(0f, 1f))
                            else -> GlassColors.AccentBlue.copy(alpha = 0.30f)
                        },
                    ),
            )
        }
    }
}
