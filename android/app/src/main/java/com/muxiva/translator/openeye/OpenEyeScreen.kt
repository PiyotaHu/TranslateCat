package com.muxiva.translator.openeye

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.util.Size
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.Image
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.muxiva.translator.model.TranslatorConfig
import com.muxiva.translator.ui.theme.GlassColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Full-screen live AR camera translation ("开眼模式") with rock-solid stability:
 * - Paragraph-level (`TextBlock`) grouping with `StaticLayout` multi-line wrapping & unified font size
 * - Spatial IoU tracking + 8px deadzone + 750ms persistence so boxes NEVER breathe, resize, or flicker
 * - Text-similarity hysteresis prevents OCR jitter ("2.41.1" <-> "2411") from wiping translations
 * - Vertical/micro-noise filter skips unreadable vertical labels
 */
@OptIn(ExperimentalGetImage::class)
@Composable
fun OpenEyeScreen(
    config: TranslatorConfig,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()

    var hasCameraPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED,
        )
    }
    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted -> hasCameraPermission = granted }

    LaunchedEffect(Unit) {
        if (!hasCameraPermission) {
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    var targetLang by remember { mutableStateOf(OpenEyeTargetLang.ZH) }
    var overlays by remember { mutableStateOf<List<OverlayTextLine>>(emptyList()) }
    var viewSize by remember { mutableStateOf(IntSize.Zero) }

    var refineLoading by remember { mutableStateOf(false) }
    var refinedText by remember { mutableStateOf<String?>(null) }
    var cameraRef by remember { mutableStateOf<Camera?>(null) }
    var previewViewRef by remember { mutableStateOf<PreviewView?>(null) }
    var zoomRatio by remember { mutableStateOf(1f) }
    var maxZoom by remember { mutableStateOf(6f) }
    var isFrozen by remember { mutableStateOf(false) }
    var frozenBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var focusOffset by remember { mutableStateOf<Offset?>(null) }
    var focusToken by remember { mutableStateOf(0) }
    val lastOcrMs = remember { AtomicLong(0L) }
    val latestRotationRef = remember { AtomicInteger(90) }
    val analysisRef = remember { AtomicReference<ImageAnalysis?>(null) }
    val configuration = LocalConfiguration.current

    LaunchedEffect(focusToken) {
        if (focusToken > 0) {
            delay(1400L)
            focusOffset = null
        }
    }

    val translator = remember { OpenEyeTranslator() }
    val recognizer = remember { TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS) }
    val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
    val busy = remember { AtomicBoolean(false) }
    val latestBitmapRef = remember { AtomicReference<Bitmap?>(null) }
    val trackedBlocks = remember { mutableListOf<OverlayTextLine>() }

    // Keep CameraX targetRotation & clear stale boxes on portrait <-> landscape rotation
    LaunchedEffect(configuration.orientation) {
        previewViewRef?.display?.rotation?.let { rot ->
            analysisRef.get()?.targetRotation = rot
        }
        synchronized(trackedBlocks) { trackedBlocks.clear() }
        overlays = emptyList()
        isFrozen = false
        frozenBitmap = null
        lastOcrMs.set(0L)
    }

    DisposableEffect(Unit) {
        onDispose {
            runCatching { recognizer.close() }
            translator.close()
            analysisExecutor.shutdown()
        }
    }

    LaunchedEffect(targetLang) {
        synchronized(trackedBlocks) { trackedBlocks.clear() }
        overlays = emptyList()
        refinedText = null
        isFrozen = false
        frozenBitmap = null
        lastOcrMs.set(0L)
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .onSizeChanged { viewSize = it }
            .pointerInput(cameraRef, isFrozen) {
                detectTransformGestures { _, _, zoom, _ ->
                    if (isFrozen) return@detectTransformGestures
                    val cam = cameraRef ?: return@detectTransformGestures
                    if (zoom != 1f) {
                        val next = (zoomRatio * zoom).coerceIn(1f, maxZoom)
                        zoomRatio = next
                        cam.cameraControl.setZoomRatio(next)
                    }
                }
            }
            .pointerInput(cameraRef, previewViewRef, isFrozen) {
                detectTapGestures { offset ->
                    if (isFrozen) return@detectTapGestures
                    val cam = cameraRef ?: return@detectTapGestures
                    val pv = previewViewRef ?: return@detectTapGestures
                    val point = pv.meteringPointFactory.createPoint(offset.x, offset.y)
                    val action = FocusMeteringAction.Builder(
                        point,
                        FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE,
                    )
                        .disableAutoCancel() // Lock focus cleanly at tapped distance!
                        .build()
                    cam.cameraControl.startFocusAndMetering(action)
                    focusOffset = offset
                    focusToken += 1
                }
            },
    ) {
        if (hasCameraPermission) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    val previewView = PreviewView(ctx).apply {
                        scaleType = PreviewView.ScaleType.FILL_CENTER
                        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                    }
                    val cameraProviderFuture = ProcessCameraProvider.getInstance(ctx)
                    cameraProviderFuture.addListener({
                        val cameraProvider = cameraProviderFuture.get()
                        val preview = Preview.Builder().build().also {
                            it.setSurfaceProvider(previewView.surfaceProvider)
                        }

                        val analysis = ImageAnalysis.Builder()
                            .setTargetResolution(Size(960, 1280))
                            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                            .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
                            .build()
                        analysisRef.set(analysis)

                        analysis.setAnalyzer(analysisExecutor) { imageProxy ->
                            val nowMs = System.currentTimeMillis()
                            if (isFrozen || refinedText != null || refineLoading ||
                                (nowMs - lastOcrMs.get() < 650L) ||
                                !busy.compareAndSet(false, true)
                            ) {
                                imageProxy.close()
                                return@setAnalyzer
                            }
                            lastOcrMs.set(nowMs)
                            processFrame(
                                imageProxy = imageProxy,
                                targetLang = targetLang,
                                config = config,
                                viewSize = viewSize,
                                recognizer = recognizer,
                                translator = translator,
                                trackedBlocks = trackedBlocks,
                                latestBitmapRef = latestBitmapRef,
                                latestRotationRef = latestRotationRef,
                                onUpdate = { updated -> overlays = updated },
                                onDone = { busy.set(false) },
                                launchBatch = { unseen, lang ->
                                    scope.launch {
                                        val translated = translator.translateBatch(unseen, lang, config)
                                        if (translated.isNotEmpty()) {
                                            synchronized(trackedBlocks) {
                                                for (i in trackedBlocks.indices) {
                                                    val old = trackedBlocks[i]
                                                    val hit = translated[old.sourceText]
                                                    if (!hit.isNullOrBlank()) {
                                                        trackedBlocks[i] = old.copy(translatedText = hit)
                                                    }
                                                }
                                                overlays = trackedBlocks
                                                    .filter { it.translatedText.isNotBlank() }
                                                    .toList()
                                            }
                                        }
                                    }
                                },
                            )
                        }

                        runCatching {
                            cameraProvider.unbindAll()
                            val cam = cameraProvider.bindToLifecycle(
                                lifecycleOwner,
                                CameraSelector.DEFAULT_BACK_CAMERA,
                                preview,
                                analysis,
                            )
                            cameraRef = cam
                            cam.cameraInfo.zoomState.value?.let { zs ->
                                maxZoom = zs.maxZoomRatio.coerceAtMost(6f)
                            }
                        }
                    }, ContextCompat.getMainExecutor(ctx))
                    previewViewRef = previewView
                    previewView
                },
            )

            // Frozen snapshot covers live preview when user taps 定格
            frozenBitmap?.takeIf { isFrozen }?.let { bmp ->
                Image(
                    bitmap = bmp.asImageBitmap(),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }

            // Crisp tap-to-focus lock reticle
            focusOffset?.takeIf { !isFrozen }?.let { pt ->
                val halfPx = with(LocalDensity.current) { 32.dp.toPx() }
                Column(
                    modifier = Modifier.offset {
                        IntOffset((pt.x - halfPx).roundToInt(), (pt.y - halfPx - 18f).roundToInt())
                    },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Lock,
                        contentDescription = null,
                        tint = Color(0xFFFFD65A),
                        modifier = Modifier.size(13.dp),
                    )
                    Box(
                        modifier = Modifier
                            .size(64.dp)
                            .border(2.dp, Color(0xFFFFD65A), RoundedCornerShape(8.dp)),
                    )
                }
            }

            // Paragraph-level wrapped translucent overlay with unified font size & subtle glass rim
            Canvas(modifier = Modifier.fillMaxSize()) {
                val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG)
                val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    strokeWidth = 1.6f
                    color = android.graphics.Color.argb(95, 255, 255, 255)
                }
                val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                }

                overlays.forEach { block ->
                    val rect = block.rect
                    val label = block.translatedText
                    if (label.isBlank() || rect.width() < 32f || rect.height() < 20f) return@forEach

                    val canvas = drawContext.canvas.nativeCanvas
                    canvas.save()
                    canvas.rotate(block.angleDegrees, rect.centerX(), rect.centerY())

                    // Semi-transparent glass patch so surrounding scene stays visible
                    val padX = 12f
                    val padY = 8f
                    val drawRect = RectF(
                        rect.left - padX,
                        rect.top - padY,
                        rect.right + padX,
                        rect.bottom + padY,
                    )
                    bgPaint.color = block.backgroundColor
                    bgPaint.alpha = 162
                    val corner = minOf(rect.height() * 0.22f, 16f)
                    canvas.drawRoundRect(drawRect, corner, corner, bgPaint)
                    canvas.drawRoundRect(drawRect, corner, corner, borderPaint)

                    // Single unified wrapped layout with subtle contrast shadow for readability
                    textPaint.color = block.textColor
                    val isLightText = android.graphics.Color.luminance(block.textColor) > 0.5f
                    textPaint.setShadowLayer(
                        5f,
                        0f,
                        1.5f,
                        if (isLightText) android.graphics.Color.argb(145, 0, 0, 0)
                        else android.graphics.Color.argb(120, 255, 255, 255),
                    )
                    val innerWidth = max(24, (rect.width() + padX * 0.8f).toInt())
                    val innerHeight = max(18f, rect.height() + padY * 0.6f)
                    val fittedSize = fitBlockTextSize(textPaint, label, innerWidth, innerHeight)
                    textPaint.textSize = fittedSize

                    val layout = StaticLayout.Builder
                        .obtain(label, 0, label.length, textPaint, innerWidth)
                        .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                        .setLineSpacing(2f, 1.06f)
                        .setIncludePad(false)
                        .build()

                    val startX = rect.left - padX * 0.4f
                    val startY = rect.centerY() - layout.height / 2f
                    canvas.translate(startX, startY)
                    layout.draw(canvas)

                    canvas.restore()
                }
            }
        } else {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    text = "请允许相机权限以使用开眼模式",
                    color = Color.White.copy(alpha = 0.85f),
                    fontSize = 15.sp,
                )
            }
        }

        // Minimal top controls: Back (left) + target lang 中 | EN pill (right)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(Color(0x66142840))
                    .border(1.dp, Color(0x66FFFFFF), CircleShape)
                    .clickable(onClick = onBack),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.AutoMirrored.Rounded.ArrowBack,
                    contentDescription = "返回",
                    tint = Color.White,
                    modifier = Modifier.size(20.dp),
                )
            }

            Row(
                modifier = Modifier
                    .height(36.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(Color(0x66142840))
                    .border(1.dp, Color(0x66FFFFFF), RoundedCornerShape(999.dp))
                    .padding(3.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                OpenEyeTargetLang.entries.forEach { lang ->
                    val selected = lang == targetLang
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (selected) GlassColors.AccentBlue else Color.Transparent)
                            .clickable { targetLang = lang }
                            .padding(horizontal = 15.dp, vertical = 5.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = lang.label,
                            color = Color.White,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
        }

        // Bottom compact controls: Zoom pill + Freeze/Resume button + HD Refine shutter
        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(bottom = 26.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    modifier = Modifier
                        .height(36.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(Color(0x7A142840))
                        .border(1.dp, Color(0x66FFFFFF), RoundedCornerShape(999.dp))
                        .padding(3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    listOf(1f, 2f, 3f).forEach { preset ->
                        val selected = abs(zoomRatio - preset) < 0.25f
                        val label = if (selected && abs(zoomRatio - preset) >= 0.08f) {
                            String.format("%.1f×", zoomRatio)
                        } else {
                            String.format("%.0f×", preset)
                        }
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(if (selected) GlassColors.AccentBlue else Color.Transparent)
                                .clickable(enabled = !isFrozen) {
                                    val next = preset.coerceAtMost(maxZoom)
                                    zoomRatio = next
                                    cameraRef?.cameraControl?.setZoomRatio(next)
                                }
                                .padding(horizontal = 12.dp, vertical = 5.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = label,
                                color = Color.White,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    }
                }

                Row(
                    modifier = Modifier
                        .height(36.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(if (isFrozen) GlassColors.AccentBlue else Color(0x7A142840))
                        .border(1.dp, Color(0x88FFFFFF), RoundedCornerShape(999.dp))
                        .clickable {
                            if (isFrozen) {
                                isFrozen = false
                                frozenBitmap = null
                                lastOcrMs.set(0L)
                            } else {
                                frozenBitmap = latestBitmapRef.get()?.let { raw ->
                                    val deg = latestRotationRef.get().toFloat()
                                    if (deg == 0f) raw
                                    else {
                                        val mat = android.graphics.Matrix().apply { postRotate(deg) }
                                        runCatching { Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, mat, true) }.getOrNull() ?: raw
                                    }
                                }
                                isFrozen = true
                            }
                        }
                        .padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = if (isFrozen) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                        contentDescription = null,
                        tint = Color.White,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = if (isFrozen) "继续" else "定格",
                        color = Color.White,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }

            if (refineLoading) {
                CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 2.5.dp,
                    modifier = Modifier.size(34.dp),
                )
            } else {
                Row(
                    modifier = Modifier
                        .height(44.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(Color(0x7A142840))
                        .border(1.dp, Color(0x88FFFFFF), RoundedCornerShape(999.dp))
                        .clickable(enabled = config.apiKey.isNotBlank() && latestBitmapRef.get() != null) {
                            val snap = latestBitmapRef.get() ?: return@clickable
                            refineLoading = true
                            scope.launch {
                                refinedText = translator.refineFrozenFrame(snap, targetLang, config)
                                refineLoading = false
                            }
                        }
                        .padding(horizontal = 18.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.AutoAwesome,
                        contentDescription = "精翻",
                        tint = Color(0xFF9BD4FF),
                        modifier = Modifier.size(18.dp),
                    )
                    Text(
                        text = "精翻",
                        color = Color.White,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
        }

        refinedText?.let { text ->
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(16.dp)
                    .clip(RoundedCornerShape(26.dp))
                    .background(Color(0xE8EAF4FF))
                    .border(1.dp, Color.White.copy(alpha = 0.85f), RoundedCornerShape(26.dp))
                    .padding(18.dp),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = "精翻结果",
                            color = GlassColors.InkPrimary,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Icon(
                            imageVector = Icons.Rounded.Close,
                            contentDescription = "关闭",
                            tint = GlassColors.InkSecondary,
                            modifier = Modifier
                                .size(22.dp)
                                .clickable { refinedText = null },
                        )
                    }
                    Text(
                        text = text,
                        color = GlassColors.InkPrimary,
                        fontSize = 14.sp,
                        lineHeight = 22.sp,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalGetImage::class)
private fun processFrame(
    imageProxy: ImageProxy,
    targetLang: OpenEyeTargetLang,
    config: TranslatorConfig,
    viewSize: IntSize,
    recognizer: com.google.mlkit.vision.text.TextRecognizer,
    translator: OpenEyeTranslator,
    trackedBlocks: MutableList<OverlayTextLine>,
    latestBitmapRef: AtomicReference<Bitmap?>,
    latestRotationRef: AtomicInteger,
    onUpdate: (List<OverlayTextLine>) -> Unit,
    onDone: () -> Unit,
    launchBatch: (List<String>, OpenEyeTargetLang) -> Unit,
) {
    if (viewSize.width <= 0 || viewSize.height <= 0) {
        imageProxy.close()
        onDone()
        return
    }

    val rotation = imageProxy.imageInfo.rotationDegrees
    latestRotationRef.set(rotation)
    val rawBitmap = runCatching { imageProxy.toBitmap() }.getOrNull()
    if (rawBitmap == null) {
        imageProxy.close()
        onDone()
        return
    }
    latestBitmapRef.set(rawBitmap)

    val inputImage = InputImage.fromBitmap(rawBitmap, rotation)
    val rotatedW = if (rotation == 90 || rotation == 270) rawBitmap.height else rawBitmap.width
    val rotatedH = if (rotation == 90 || rotation == 270) rawBitmap.width else rawBitmap.height

    val scale = max(viewSize.width.toFloat() / rotatedW, viewSize.height.toFloat() / rotatedH)
    val offsetX = (viewSize.width - rotatedW * scale) / 2f
    val offsetY = (viewSize.height - rotatedH * scale) / 2f

    recognizer.process(inputImage)
        .addOnSuccessListener { visionText ->
            val now = System.currentTimeMillis()
            val unseen = mutableListOf<String>()

            synchronized(trackedBlocks) {
                val matchedIndices = mutableSetOf<Int>()
                for (block in visionText.textBlocks) {
                    val src = block.text.replace("\n", " ").replace(Regex("\\s+"), " ").trim()
                    if (src.length < 2 || src.count { it.isLetter() } < 2) continue
                    val box = block.boundingBox ?: continue

                    val mapped = RectF(
                        box.left * scale + offsetX,
                        box.top * scale + offsetY,
                        box.right * scale + offsetX,
                        box.bottom * scale + offsetY,
                    )
                    // Filter out tiny noise and narrow vertical strips
                    if (mapped.width() < 38f || mapped.height() < 22f) continue
                    if (mapped.height() > mapped.width() * 2.0f) continue
                    if (mapped.bottom < 72f) continue

                    val angle = computeAngleDegrees(block.cornerPoints)

                    // Match FIRST by spatial IoU (stationary / slight shake),
                    // THEN by text similarity on unmatched blocks (prevents ghost trails when panning!).
                    var bestIdx = -1
                    var bestIou = 0f
                    for (i in trackedBlocks.indices) {
                        if (i in matchedIndices) continue
                        val iou = rectIou(trackedBlocks[i].rect, mapped)
                        if (iou > bestIou) {
                            bestIou = iou
                            bestIdx = i
                        }
                    }
                    if (bestIdx < 0 || bestIou < 0.30f) {
                        var bestSim = 0f
                        var simIdx = -1
                        for (i in trackedBlocks.indices) {
                            if (i in matchedIndices) continue
                            val sim = textSimilarity(trackedBlocks[i].sourceText, src)
                            if (sim > bestSim) {
                                bestSim = sim
                                simIdx = i
                            }
                        }
                        if (simIdx >= 0 && bestSim >= 0.78f) {
                            bestIdx = simIdx
                        } else {
                            bestIdx = -1
                        }
                    }

                    if (bestIdx >= 0) {
                        matchedIndices.add(bestIdx)
                        val prev = trackedBlocks[bestIdx]
                        val stabilizedRect = stabilizeRect(prev.rect, mapped)
                        val sim = textSimilarity(prev.sourceText, src)
                        val cached = translator.getCached(src, targetLang)

                        val nextSrc = if (sim < 0.68f && cached != null) src else prev.sourceText
                        val nextDst = when {
                            prev.translatedText.isNotBlank() && sim >= 0.68f -> prev.translatedText
                            cached != null -> cached
                            else -> prev.translatedText
                        }
                        if (nextDst.isBlank() && cached == null) {
                            unseen.add(src)
                        }
                        trackedBlocks[bestIdx] = prev.copy(
                            sourceText = nextSrc,
                            translatedText = nextDst,
                            rect = stabilizedRect,
                            angleDegrees = if (abs(angle - prev.angleDegrees) > 2.5f) angle else prev.angleDegrees,
                            lastSeenMs = now,
                        )
                    } else {
                        val rawBox = mapToRawBox(box, rawBitmap.width, rawBitmap.height, rotation)
                        val colors = translator.sampleColors(rawBitmap, rawBox)
                        val cached = translator.getCached(src, targetLang)
                        if (cached == null) unseen.add(src)
                        trackedBlocks.add(
                            OverlayTextLine(
                                id = UUID.randomUUID().toString(),
                                sourceText = src,
                                translatedText = cached ?: "",
                                rect = mapped,
                                angleDegrees = angle,
                                backgroundColor = colors.backgroundColor,
                                textColor = colors.textColor,
                                lastSeenMs = now,
                            ),
                        )
                        matchedIndices.add(trackedBlocks.lastIndex)
                    }
                }

                // 1.4s grace matches calm 650ms OCR refresh cadence without blinking
                trackedBlocks.removeAll { now - it.lastSeenMs > 1400L }
                onUpdate(trackedBlocks.filter { it.translatedText.isNotBlank() }.toList())
            }

            if (unseen.isNotEmpty()) {
                launchBatch(unseen, targetLang)
            }
        }
        .addOnCompleteListener {
            imageProxy.close()
            onDone()
        }
}

/**
 * Deadzone + size-lock stabilizer: ignores tiny <8px edge jitter so boxes sit rock-solid on screen,
 * while still gliding smoothly when the user genuinely pans the camera.
 */
private fun stabilizeRect(prev: RectF, next: RectF): RectF {
    val dx = next.centerX() - prev.centerX()
    val dy = next.centerY() - prev.centerY()
    val dist = max(abs(dx), abs(dy))
    if (dist < 14f) return prev

    val alpha = if (dist > 90f) 0.85f else 0.45f
    val cx = prev.centerX() + dx * alpha
    val cy = prev.centerY() + dy * alpha
    // Lock width/height strictly once created so blocks NEVER breathe or resize
    return RectF(
        cx - prev.width() / 2f,
        cy - prev.height() / 2f,
        cx + prev.width() / 2f,
        cy + prev.height() / 2f,
    )
}

private fun rectIou(a: RectF, b: RectF): Float {
    val interL = max(a.left, b.left)
    val interT = max(a.top, b.top)
    val interR = min(a.right, b.right)
    val interB = min(a.bottom, b.bottom)
    val iw = max(0f, interR - interL)
    val ih = max(0f, interB - interT)
    val inter = iw * ih
    if (inter <= 0f) return 0f
    val union = a.width() * a.height() + b.width() * b.height() - inter
    return if (union > 0f) inter / union else 0f
}

private fun textSimilarity(a: String, b: String): Float {
    val sa = a.lowercase().toSet()
    val sb = b.lowercase().toSet()
    if (sa.isEmpty() || sb.isEmpty()) return 0f
    val inter = sa.intersect(sb).size.toFloat()
    val union = sa.union(sb).size.toFloat()
    return inter / union
}

private fun mapToRawBox(box: Rect, rawW: Int, rawH: Int, rotation: Int): Rect {
    return when (rotation) {
        90 -> Rect(box.top, rawH - box.right, box.bottom, rawH - box.left)
        270 -> Rect(rawW - box.bottom, box.left, rawW - box.top, box.right)
        180 -> Rect(rawW - box.right, rawH - box.bottom, rawW - box.left, rawH - box.top)
        else -> box
    }.let {
        Rect(
            it.left.coerceIn(0, rawW - 1),
            it.top.coerceIn(0, rawH - 1),
            it.right.coerceIn(0, rawW - 1),
            it.bottom.coerceIn(0, rawH - 1),
        )
    }
}

/**
 * Binary-search a unified font size for the entire translated paragraph block so all lines share
 * clean typography and fit inside the original block height without overlapping or overflowing.
 */
private fun fitBlockTextSize(
    paint: TextPaint,
    text: String,
    widthPx: Int,
    maxHeightPx: Float,
): Float {
    var lo = 18f
    var hi = min(64f, max(24f, maxHeightPx * 0.72f))
    repeat(7) {
        val mid = (lo + hi) / 2f
        paint.textSize = mid
        val h = StaticLayout.Builder
            .obtain(text, 0, text.length, paint, widthPx)
            .setLineSpacing(2f, 1.06f)
            .setIncludePad(false)
            .build()
            .height
        if (h <= maxHeightPx) {
            lo = mid
        } else {
            hi = mid
        }
    }
    return max(18f, (lo / 4f).toInt() * 4f)
}
