import AVFoundation
import CoreMotion
import os
import SwiftUI
import Vision

/// Native iOS Open-Eye Mode:
/// - Calm 0.65 s OCR refresh cadence (first frame runs instantly; eliminates nervous wobbling)
/// - Quantized font-size lock per block (zero breathing/flicker)
/// - Works in Portrait, true Landscape, Portrait-Lock-ON Landscape, AND flat-on-table shots
///   via CoreMotion gravity + smart auto-orientation probing + hardware RotationCoordinator
/// - Freeze button (`定格` / `继续`) displays a crisp static snapshot with rock-solid overlays
/// - Tap-to-focus & focus-lock (`autoFocus` holds distance without hunting) + animated reticle
/// - Pinch-to-zoom + `1× | 2× | 3×` hardware zoom pill
struct OpenEyeView: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var targetLang: OpenEyeTargetLang = .zh
    @State private var overlays: [OverlayBlock] = []
    @State private var zoomFactor: CGFloat = 1.0
    @State private var pinchStartZoom: CGFloat = 1.0
    @State private var maxZoom: CGFloat = 6.0
    @State private var isFrozen = false
    @State private var frozenImage: UIImage?
    @State private var focusPoint: CGPoint?
    @State private var focusToken = UUID()

    var body: some View {
        ZStack {
            OpenEyeCameraHost(
                targetLang: targetLang,
                config: vm.config,
                zoomFactor: $zoomFactor,
                maxZoom: $maxZoom,
                isFrozen: isFrozen,
                focusRequest: (focusPoint, focusToken),
                overlays: $overlays,
                onSnapshot: { img in frozenImage = img }
            )
            .ignoresSafeArea()

            // Frozen frame snapshot covers live preview when user taps 定格
            if isFrozen, let frozenImage {
                Image(uiImage: frozenImage)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            }

            // Invisible gesture layer for tap-to-focus & pinch-to-zoom
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .gesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            guard !isFrozen else { return }
                            let clamped = max(1.0, min(maxZoom, pinchStartZoom * scale))
                            zoomFactor = clamped
                        }
                        .onEnded { _ in
                            pinchStartZoom = zoomFactor
                        }
                )
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            guard !isFrozen else { return }
                            focusPoint = value.location
                            focusToken = UUID()
                        }
                )

            // Crisp animated tap-to-focus reticle
            if let pt = focusPoint, !isFrozen {
                FocusReticle()
                    .id(focusToken)
                    .position(pt)
                    .allowsHitTesting(false)
            }

            // Full-screen overlay coordinate space (matches previewLayer.bounds with zero safe-area shift)
            GeometryReader { _ in
                ZStack {
                    ForEach(overlays) { block in
                        let isQuarterTurn = abs(abs(block.rotationDeg) - 90) < 1
                        let boxW = max(44, (isQuarterTurn ? block.rect.height : block.rect.width) + 12)
                        let boxH = max(22, (isQuarterTurn ? block.rect.width : block.rect.height) + 8)
                        Text(block.translated)
                            .font(.system(size: block.lockedFontSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                            .lineSpacing(1.5)
                            .multilineTextAlignment(.leading)
                            .minimumScaleFactor(0.45)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .frame(width: boxW, height: boxH, alignment: .leading)
                            .background(Color(hex: 0x162230).opacity(0.63), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.38), lineWidth: 1))
                            .rotationEffect(.degrees(block.rotationDeg))
                            .position(x: block.rect.midX, y: block.rect.midY)
                    }
                }
            }
            .allowsHitTesting(false)
            .ignoresSafeArea()

            // Minimal top & bottom controls
            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color(hex: 0x142840).opacity(0.48), in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.42), lineWidth: 1))
                    }
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(OpenEyeTargetLang.allCases) { lang in
                            let selected = lang == targetLang
                            Text(lang.label)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 6)
                                .background(selected ? Color(hex: 0x2B7DE9) : .clear, in: Capsule())
                                .onTapGesture {
                                    targetLang = lang
                                    overlays = []
                                    isFrozen = false
                                    frozenImage = nil
                                }
                        }
                    }
                    .padding(3)
                    .background(Color(hex: 0x142840).opacity(0.48), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.42), lineWidth: 1))
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                Spacer()

                // Compact bottom bar: Zoom pill + Freeze/Resume button
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach([CGFloat(1.0), CGFloat(2.0), CGFloat(3.0)], id: \.self) { preset in
                            let isSelected = abs(zoomFactor - preset) < 0.25
                            Text(isSelected && abs(zoomFactor - preset) >= 0.08 ? String(format: "%.1f×", zoomFactor) : String(format: "%.0f×", preset))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(minWidth: 34)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .background(isSelected ? Color(hex: 0x2B7DE9) : .clear, in: Capsule())
                                .onTapGesture {
                                    guard !isFrozen else { return }
                                    let clamped = min(maxZoom, preset)
                                    zoomFactor = clamped
                                    pinchStartZoom = clamped
                                }
                        }
                    }
                    .padding(3)
                    .background(Color(hex: 0x142840).opacity(0.52), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.42), lineWidth: 1))

                    Button {
                        isFrozen.toggle()
                        if !isFrozen {
                            frozenImage = nil
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isFrozen ? "play.fill" : "pause.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text(isFrozen ? "继续" : "定格")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(isFrozen ? Color(hex: 0x2B7DE9).opacity(0.92) : Color(hex: 0x142840).opacity(0.52), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.48), lineWidth: 1))
                    }
                }
                .padding(.bottom, 22)
            }
        }
        .onAppear {
            AppDelegate.setOrientation(.allButUpsideDown)
        }
        .onDisappear {
            AppDelegate.setOrientation(.portrait)
        }
    }
}

private struct FocusReticle: View {
    @State private var scale: CGFloat = 1.35
    @State private var opacity: Double = 1.0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(hex: 0xFFD65A), lineWidth: 2)
                .frame(width: 68, height: 68)
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color(hex: 0xFFD65A))
                .offset(y: -44)
        }
        .scaleEffect(scale)
        .opacity(opacity)
        .onAppear {
            withAnimation(.easeOut(duration: 0.22)) {
                scale = 1.0
            }
            withAnimation(.easeOut(duration: 0.45).delay(1.1)) {
                opacity = 0.0
            }
        }
    }
}

struct OverlayBlock: Identifiable {
    let id: UUID
    var source: String
    var translated: String
    var rect: CGRect
    var lockedFontSize: CGFloat
    var rotationDeg: Double = 0
    var lastSeen: Date

    static func quantizedFontSize(avgLineHeight: CGFloat, rectHeight: CGFloat, lineCount: Int) -> CGFloat {
        let byLine = avgLineHeight * 0.86
        let byHeight = (rectHeight / CGFloat(max(1, lineCount))) * 0.88
        let raw = min(byLine, byHeight)
        let tiers: [CGFloat] = [10, 12, 14, 16, 18, 21, 24, 28]
        return tiers.min(by: { abs($0 - raw) < abs($1 - raw) }) ?? 14
    }
}

private struct RawLine {
    var text: String
    var rect: CGRect
}

private struct MergedParagraph {
    var lines: [String]
    var rect: CGRect
    var avgLineHeight: CGFloat
    var lastLineRect: CGRect

    var joinedText: String {
        lines.joined(separator: " ")
            .replacingOccurrences(of: "- ", with: "")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct OpenEyeCameraHost: UIViewControllerRepresentable {
    let targetLang: OpenEyeTargetLang
    let config: TranslatorConfig
    @Binding var zoomFactor: CGFloat
    @Binding var maxZoom: CGFloat
    let isFrozen: Bool
    let focusRequest: (CGPoint?, UUID)
    @Binding var overlays: [OverlayBlock]
    let onSnapshot: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastFocusToken: UUID?
        var lastFrozen = false
    }

    func makeUIViewController(context: Context) -> CameraOCRController {
        let vc = CameraOCRController()
        vc.config = config
        vc.targetLang = targetLang
        vc.onOverlays = { items in
            DispatchQueue.main.async { self.overlays = items }
        }
        vc.onMaxZoom = { maxZ in
            DispatchQueue.main.async { self.maxZoom = maxZ }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: CameraOCRController, context: Context) {
        uiViewController.config = config
        if uiViewController.targetLang != targetLang {
            uiViewController.targetLang = targetLang
            uiViewController.clearTracking()
        }
        uiViewController.applyZoom(zoomFactor)

        if context.coordinator.lastFrozen != isFrozen {
            context.coordinator.lastFrozen = isFrozen
            uiViewController.setFrozen(isFrozen, onSnapshot: onSnapshot)
        }

        if let pt = focusRequest.0, context.coordinator.lastFocusToken != focusRequest.1 {
            context.coordinator.lastFocusToken = focusRequest.1
            uiViewController.focusAndLock(atLayerPoint: pt)
        }
    }
}

private final class CameraOCRController: UIViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    private static let logger = Logger(subsystem: "com.muxiva.fanyimiao", category: "OpenEye")

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "fanyimiao.openeye.session", qos: .userInitiated)
    private let ocrQueue = DispatchQueue(label: "fanyimiao.openeye.ocr", qos: .userInteractive)
    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "fanyimiao.openeye.motion"
        q.maxConcurrentOperationCount = 1
        return q
    }()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var videoDevice: AVCaptureDevice?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var previewRotationObservation: NSKeyValueObservation?
    private var currentZoom: CGFloat = 1.0
    private var viewSize: CGSize = .zero
    private var currentOrientation: UIInterfaceOrientation = .portrait
    private var currentPreviewAngle: CGFloat = 90
    private var motionOrientation: UIInterfaceOrientation = .unknown
    private var lastGravity: (Double, Double, Double) = (0, -1, 0)
    private var lastAppliedOrientation: UIInterfaceOrientation = .unknown
    private var orientationObserver: NSObjectProtocol?
    private let stateLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?

    // Track which OCR orientation last succeeded (great for flat-on-table docs!)
    private var lastActiveOcrOrient: UIInterfaceOrientation = .portrait
    private var lastAnyHitAt: Date = .distantPast
    private var lastEmptyDiagAt: Date = .distantPast

    private var frozen = false
    private var busy = false
    private var lastOcrAt = Date.distantPast
    // Calmer 0.65 s OCR cadence (first frame still executes immediately)
    private let minOcrInterval: TimeInterval = 0.65

    private let httpSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        cfg.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: cfg)
    }()

    private lazy var textRequest: VNRecognizeTextRequest = {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.010
        req.recognitionLanguages = ["de-DE", "en-US"]
        return req
    }()

    private var cache: [String: String] = [:]
    private var inFlight: Set<String> = []
    private var failedUntil: [String: Date] = [:]
    private var tracked: [OverlayBlock] = []

    var config = TranslatorConfig()
    var targetLang: OpenEyeTargetLang = .zh
    var onOverlays: (([OverlayBlock]) -> Void)?
    var onMaxZoom: ((CGFloat) -> Void)?

    private static func recordDiag(_ line: String) {
        logger.debug("\(line, privacy: .public)")
    }

    private static func orientName(_ orient: UIInterfaceOrientation) -> String {
        switch orient {
        case .portrait: return "P"
        case .portraitUpsideDown: return "PU"
        case .landscapeRight: return "LR"   // Island LEFT, raw sensor natural (0 deg)
        case .landscapeLeft: return "LL"    // Island RIGHT (180 deg)
        default: return "?"
        }
    }

    private static func cgOrientation(for orient: UIInterfaceOrientation) -> CGImagePropertyOrientation {
        switch orient {
        case .landscapeRight: return .up
        case .landscapeLeft: return .down
        case .portraitUpsideDown: return .left
        default: return .right
        }
    }

    private static func cgOrientation(forPreviewAngle angle: CGFloat) -> CGImagePropertyOrientation {
        let norm = Int(angle.rounded()) % 360
        let pos = norm < 0 ? norm + 360 : norm
        switch pos {
        case 0: return .up
        case 180: return .down
        case 270: return .left
        default: return .right
        }
    }

    private static func sensorAngle(for orient: UIInterfaceOrientation) -> Int {
        switch orient {
        case .landscapeRight: return 0
        case .portrait: return 90
        case .landscapeLeft: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }

    /// Relative clockwise rotation in SwiftUI to turn text upright inside the current preview.
    private static func relativeRotationDeg(previewAngle: CGFloat, ocrOrient: UIInterfaceOrientation) -> Double {
        let uiDeg = Int(previewAngle.rounded())
        let ocrDeg = sensorAngle(for: ocrOrient)
        var diff = (uiDeg - ocrDeg) % 360
        if diff > 180 { diff -= 360 }
        if diff <= -180 { diff += 360 }
        return Double(diff)
    }

    /// Converts a Vision normalized bounding box (bottom-left origin inside `ocrOrient`-oriented image)
    /// into raw unrotated sensor metadata coordinates (top-left origin in natural landscape buffer).
    private static func rawMetadataRect(fromVisionBox b: CGRect, ocrOrient: UIInterfaceOrientation) -> CGRect {
        switch ocrOrient {
        case .landscapeRight: // cgOrient = .up (raw unrotated)
            return CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height)
        case .landscapeLeft: // cgOrient = .down (raw rotated 180°)
            return CGRect(x: 1.0 - b.maxX, y: b.minY, width: b.width, height: b.height)
        case .portraitUpsideDown: // cgOrient = .left (raw rotated 90° CCW)
            return CGRect(x: b.minY, y: b.minX, width: b.height, height: b.width)
        default: // .portrait, cgOrient = .right (raw rotated 90° CW)
            return CGRect(x: 1.0 - b.maxY, y: 1.0 - b.maxX, width: b.height, height: b.width)
        }
    }

    /// Fallback manual mapping matching `previewLayer.videoGravity = .resizeAspectFill`
    /// if `previewLayer` isn't available.
    private static func fallbackMapRect(
        rawRect: CGRect,
        rawSize: CGSize,
        viewSize: CGSize,
        previewAngle: CGFloat
    ) -> CGRect {
        let norm = ((Int(previewAngle.rounded()) % 360) + 360) % 360
        let uiRect: CGRect
        let swap: Bool
        switch norm {
        case 0:
            swap = false
            uiRect = rawRect
        case 180:
            swap = false
            uiRect = CGRect(x: 1.0 - rawRect.maxX, y: 1.0 - rawRect.maxY, width: rawRect.width, height: rawRect.height)
        case 270:
            swap = true
            uiRect = CGRect(x: rawRect.minY, y: 1.0 - rawRect.maxX, width: rawRect.height, height: rawRect.width)
        default: // 90
            swap = true
            uiRect = CGRect(x: 1.0 - rawRect.maxY, y: rawRect.minX, width: rawRect.height, height: rawRect.width)
        }
        let uiBufW = swap ? rawSize.height : rawSize.width
        let uiBufH = swap ? rawSize.width : rawSize.height
        let scale = max(viewSize.width / uiBufW, viewSize.height / uiBufH)
        let offsetX = (viewSize.width - uiBufW * scale) / 2
        let offsetY = (viewSize.height - uiBufH * scale) / 2
        return CGRect(
            x: uiRect.minX * uiBufW * scale + offsetX,
            y: uiRect.minY * uiBufH * scale + offsetY,
            width: uiRect.width * uiBufW * scale,
            height: uiRect.height * uiBufH * scale
        )
    }

    func clearTracking() {
        ocrQueue.async {
            self.tracked.removeAll()
            self.lastOcrAt = .distantPast
        }
    }

    func setFrozen(_ freeze: Bool, onSnapshot: @escaping (UIImage?) -> Void) {
        ocrQueue.async { [weak self] in
            guard let self else { return }
            self.frozen = freeze
            if freeze, let pb = self.latestPixelBuffer {
                let (_, _, previewAngle, _, _) = self.currentLayoutState()
                let cgOrient = Self.cgOrientation(forPreviewAngle: previewAngle)
                let ci = CIImage(cvPixelBuffer: pb).oriented(cgOrient)
                if let cg = self.ciContext.createCGImage(ci, from: ci.extent) {
                    let img = UIImage(cgImage: cg)
                    DispatchQueue.main.async { onSnapshot(img) }
                }
            } else if !freeze {
                self.lastOcrAt = .distantPast
                DispatchQueue.main.async { onSnapshot(nil) }
            }
        }
    }

    func focusAndLock(atLayerPoint layerPt: CGPoint) {
        guard let previewLayer else { return }
        let devicePt = previewLayer.captureDevicePointConverted(fromLayerPoint: layerPt)
        sessionQueue.async { [weak self] in
            guard let device = self?.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePt
                }
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePt
                }
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func applyZoom(_ factor: CGFloat) {
        guard abs(factor - currentZoom) > 0.01 else { return }
        currentZoom = factor
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            let clamped = max(device.minAvailableVideoZoomFactor, min(min(device.activeFormat.videoMaxZoomFactor, 6.0), factor))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
            } catch {}
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Self.recordDiag("viewDidLoad bounds=\(Int(view.bounds.width))x\(Int(view.bounds.height))")

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateLayoutState()
        }

        // CoreMotion gravity sensor works reliably even when tilted steeply toward a desk/menu/screen!
        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.1
            motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
                guard let self, let g = motion?.gravity else { return }
                let planar = hypot(g.x, g.y)
                var nextOrient: UIInterfaceOrientation = .unknown
                if planar > 0.28 {
                    if abs(g.x) > abs(g.y) * 1.15 {
                        nextOrient = g.x < 0 ? .landscapeRight : .landscapeLeft
                    } else if abs(g.y) > abs(g.x) * 1.15 {
                        nextOrient = g.y < 0 ? .portrait : .portraitUpsideDown
                    }
                }
                self.stateLock.lock()
                self.lastGravity = (g.x, g.y, g.z)
                if nextOrient != .unknown {
                    self.motionOrientation = nextOrient
                }
                self.stateLock.unlock()
            }
        }

        if config.isConfigured {
            prewarmConnection()
        }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        updateLayoutState()

        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .hd1280x720
            if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
               let input = try? AVCaptureDeviceInput(device: device),
               self.session.canAddInput(input) {
                self.session.addInput(input)
                self.videoDevice = device
                self.onMaxZoom?(min(device.activeFormat.videoMaxZoomFactor, 6.0))
                DispatchQueue.main.async {
                    self.setupRotationCoordinator(device: device, previewLayer: layer)
                }
            }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: self.ocrQueue)
            if self.session.canAddOutput(output) { self.session.addOutput(output) }
            self.session.commitConfiguration()
            self.session.startRunning()
            DispatchQueue.main.async { self.updateLayoutState() }
        }
    }

    private func setupRotationCoordinator(device: AVCaptureDevice, previewLayer: AVCaptureVideoPreviewLayer) {
        let rc = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = rc
        applyPreviewAngle(rc.videoRotationAngleForHorizonLevelPreview)
        previewRotationObservation = rc.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coord, _ in
            DispatchQueue.main.async {
                self?.applyPreviewAngle(coord.videoRotationAngleForHorizonLevelPreview)
                self?.updateLayoutState()
            }
        }
    }

    private func applyPreviewAngle(_ angle: CGFloat) {
        if let conn = previewLayer?.connection, conn.isVideoRotationAngleSupported(angle) {
            conn.videoRotationAngle = angle
        }
        stateLock.lock()
        currentPreviewAngle = angle
        stateLock.unlock()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        updateLayoutState()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.previewLayer?.frame = CGRect(origin: .zero, size: size)
            self.updateLayoutState()
        }, completion: { _ in
            self.updateLayoutState()
        })
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        previewRotationObservation?.invalidate()
        previewRotationObservation = nil
        rotationCoordinator = nil
        motionManager.stopDeviceMotionUpdates()
        if let obs = orientationObserver {
            NotificationCenter.default.removeObserver(obs)
            orientationObserver = nil
        }
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    private func updateLayoutState() {
        let uiOrient = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let sz = view.bounds.size
        let angle: CGFloat
        if let rc = rotationCoordinator {
            angle = rc.videoRotationAngleForHorizonLevelPreview
        } else {
            angle = CGFloat(Self.sensorAngle(for: uiOrient))
        }
        if let conn = previewLayer?.connection, conn.isVideoRotationAngleSupported(angle) {
            conn.videoRotationAngle = angle
        }
        stateLock.lock()
        let orientChanged = (lastAppliedOrientation != .unknown && lastAppliedOrientation != uiOrient)
        viewSize = sz
        currentOrientation = uiOrient
        currentPreviewAngle = angle
        lastAppliedOrientation = uiOrient
        stateLock.unlock()

        if orientChanged {
            Self.recordDiag("uiOrientChanged -> \(Self.orientName(uiOrient)) prevDeg=\(Int(angle)) sz=\(Int(sz.width))x\(Int(sz.height))")
            ocrQueue.async { [weak self] in
                guard let self else { return }
                self.tracked.removeAll()
                self.lastOcrAt = .distantPast
                self.onOverlays?([])
            }
        }
    }

    private func currentLayoutState() -> (CGSize, UIInterfaceOrientation, CGFloat, UIInterfaceOrientation, (Double, Double, Double)) {
        stateLock.lock()
        let tuple = (viewSize, currentOrientation, currentPreviewAngle, motionOrientation, lastGravity)
        stateLock.unlock()
        return tuple
    }

    private func prewarmConnection() {
        let url = config.region.chatCompletionsUrl(customBase: config.customBaseUrl, workspaceId: config.workspaceId)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "qwen-mt-flash",
            "messages": [["role": "user", "content": "Hi"]],
            "translation_options": ["source_lang": "auto", "target_lang": targetLang.mtName]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        httpSession.dataTask(with: req) { _, _, _ in }.resume()
    }

    private func runVision(
        pixelBuffer: CVPixelBuffer,
        rawSize: CGSize,
        viewSize sz: CGSize,
        previewAngle: CGFloat,
        ocrOrient: UIInterfaceOrientation
    ) -> (rawObsCount: Int, lines: [RawLine], rotationDeg: Double, errorMsg: String?) {
        let cgOrient = Self.cgOrientation(for: ocrOrient)
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: cgOrient)
        do {
            try handler.perform([textRequest])
        } catch {
            return (0, [], 0, error.localizedDescription)
        }

        let results = textRequest.results ?? []
        var candidates: [(text: String, rawRect: CGRect)] = []
        for obs in results {
            guard let cand = obs.topCandidates(1).first else { continue }
            let text = cand.string
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2, text.filter({ $0.isLetter }).count >= 2 else { continue }
            let rr = Self.rawMetadataRect(fromVisionBox: obs.boundingBox, ocrOrient: ocrOrient)
            candidates.append((text, rr))
        }
        guard !candidates.isEmpty else {
            return (results.count, [], Self.relativeRotationDeg(previewAngle: previewAngle, ocrOrient: ocrOrient), nil)
        }

        // Convert raw sensor metadata rects through AVCaptureVideoPreviewLayer for exact hardware alignment!
        var mappedRects: [CGRect] = []
        let convertBlock = { () -> [CGRect] in
            if let layer = self.previewLayer {
                return candidates.map { layer.layerRectConverted(fromMetadataOutputRect: $0.rawRect) }
            }
            return candidates.map { Self.fallbackMapRect(rawRect: $0.rawRect, rawSize: rawSize, viewSize: sz, previewAngle: previewAngle) }
        }
        if Thread.isMainThread {
            mappedRects = convertBlock()
        } else {
            DispatchQueue.main.sync {
                mappedRects = convertBlock()
            }
        }

        let rotationDeg = Self.relativeRotationDeg(previewAngle: previewAngle, ocrOrient: ocrOrient)
        let isQuarterTurn = abs(abs(rotationDeg) - 90) < 1
        var lines: [RawLine] = []
        for (idx, item) in candidates.enumerated() {
            let mapped = mappedRects[idx]
            let visualW = isQuarterTurn ? mapped.height : mapped.width
            let visualH = isQuarterTurn ? mapped.width : mapped.height
            if visualW < 18 || visualH < 10 { continue }
            if visualH > visualW * 2.6 { continue }
            if mapped.maxX < 6 || mapped.minX > sz.width - 6 || mapped.maxY < 6 || mapped.minY > sz.height - 6 { continue }
            lines.append(RawLine(text: item.text, rect: mapped))
        }
        return (results.count, lines, rotationDeg, nil)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if frozen { return }
        latestPixelBuffer = pixelBuffer

        let now = Date()
        guard !busy, now.timeIntervalSince(lastOcrAt) >= minOcrInterval else { return }
        let (sz, uiOrient, previewAngle, motionOrient, grav) = currentLayoutState()
        guard sz.width > 10 && sz.height > 10 else { return }

        busy = true
        lastOcrAt = now
        defer { busy = false }

        let rawSize = CGSize(
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )

        // Choose best primary OCR orientation:
        // 1) If CoreMotion sees clear gravity tilt (works even when Portrait Lock is ON or tilted steeply down!), use it.
        // 2) Otherwise (flat over table), stick with the last orientation that detected real text (or UI orientation).
        let primaryOrient: UIInterfaceOrientation = {
            let planar = hypot(grav.0, grav.1)
            if planar > 0.28 && motionOrient != .unknown {
                return motionOrient
            }
            if lastActiveOcrOrient != .unknown && uiOrient == .portrait {
                return lastActiveOcrOrient
            }
            return uiOrient
        }()

        var usedOrient = primaryOrient
        var probed = false
        var pass = runVision(pixelBuffer: pixelBuffer, rawSize: rawSize, viewSize: sz, previewAngle: previewAngle, ocrOrient: usedOrient)

        // Smart auto-orientation fallback: if primary returns 0 usable lines and screen isn't actively tracking text,
        // probe the other major orientations right on this same frame! Zero blind spots in ANY hold or flat angle.
        if pass.lines.isEmpty && (tracked.isEmpty || now.timeIntervalSince(lastAnyHitAt) > 1.3) {
            let fallbackOrder: [UIInterfaceOrientation] = [.landscapeRight, .landscapeLeft, .portrait]
            for candidate in fallbackOrder where candidate != primaryOrient {
                let tryPass = runVision(pixelBuffer: pixelBuffer, rawSize: rawSize, viewSize: sz, previewAngle: previewAngle, ocrOrient: candidate)
                if !tryPass.lines.isEmpty {
                    usedOrient = candidate
                    pass = tryPass
                    probed = true
                    break
                }
            }
        }

        let rotationDeg = pass.rotationDeg
        let isQuarterTurn = abs(abs(rotationDeg) - 90) < 1

        if !pass.lines.isEmpty {
            lastAnyHitAt = now
            if lastActiveOcrOrient != usedOrient {
                lastActiveOcrOrient = usedOrient
                // Clear old boxes from the previous orientation so they don't sit crooked!
                tracked.removeAll()
            }
        }

        let paragraphs: [MergedParagraph] = isQuarterTurn
            ? pass.lines.map { MergedParagraph(lines: [$0.text], rect: $0.rect, avgLineHeight: $0.rect.width, lastLineRect: $0.rect) }
            : (abs(rotationDeg) < 1 ? mergeLinesIntoParagraphs(pass.lines)
               : pass.lines.map { MergedParagraph(lines: [$0.text], rect: $0.rect, avgLineHeight: $0.rect.height, lastLineRect: $0.rect) })

        var unseenCandidates: [(text: String, area: CGFloat)] = []
        var matched = Set<Int>()
        let lang = targetLang

        for p in paragraphs {
            let src = p.joinedText
            guard src.count >= 2 else { continue }
            let key = cacheKey(src, lang)
            let cached = cache[key]

            var bestIdx = -1
            var bestIou: CGFloat = 0
            for i in tracked.indices where !matched.contains(i) {
                let v = iou(tracked[i].rect, p.rect)
                if v > bestIou {
                    bestIou = v
                    bestIdx = i
                }
            }
            if bestIdx < 0 || bestIou < 0.28 {
                var bestSim: CGFloat = 0
                var simIdx = -1
                for i in tracked.indices where !matched.contains(i) {
                    let s = textSimilarity(tracked[i].source, src)
                    if s > bestSim {
                        bestSim = s
                        simIdx = i
                    }
                }
                if simIdx >= 0 && bestSim >= 0.78 {
                    bestIdx = simIdx
                } else {
                    bestIdx = -1
                }
            }

            if bestIdx >= 0 {
                matched.insert(bestIdx)
                let prev = tracked[bestIdx]
                let sim = textSimilarity(prev.source, src)
                let nextRect = stabilizePositionOnly(prev.rect, p.rect)
                let nextSrc = (sim < 0.68 && cached != nil) ? src : prev.source
                let nextDst: String
                if !prev.translated.isEmpty && sim >= 0.68 {
                    nextDst = prev.translated
                } else if let cached {
                    nextDst = cached
                } else {
                    nextDst = prev.translated
                }
                tracked[bestIdx].source = nextSrc
                tracked[bestIdx].translated = nextDst
                tracked[bestIdx].rect = nextRect
                tracked[bestIdx].rotationDeg = rotationDeg
                tracked[bestIdx].lastSeen = now
                if nextDst.isEmpty && cached == nil {
                    queueUnseen(src, lang: lang, area: p.rect.width * p.rect.height, now: now, into: &unseenCandidates)
                }
            } else {
                let font = OverlayBlock.quantizedFontSize(
                    avgLineHeight: p.avgLineHeight,
                    rectHeight: isQuarterTurn ? p.rect.width : p.rect.height,
                    lineCount: p.lines.count
                )
                tracked.append(OverlayBlock(
                    id: UUID(),
                    source: src,
                    translated: cached ?? "",
                    rect: p.rect,
                    lockedFontSize: font,
                    rotationDeg: rotationDeg,
                    lastSeen: now
                ))
                matched.insert(tracked.count - 1)
                if cached == nil {
                    queueUnseen(src, lang: lang, area: p.rect.width * p.rect.height, now: now, into: &unseenCandidates)
                }
            }
        }

        // Since OCR runs every 0.65s, grace window = 1.4s prevents blinking between slow calm scans
        tracked.removeAll { now.timeIntervalSince($0.lastSeen) > 1.4 }
        let visible = tracked.filter { !$0.translated.isEmpty }
        onOverlays?(visible)

        // Compact diagnostic log (capped via os.Logger only)
        if !pass.lines.isEmpty || now.timeIntervalSince(lastEmptyDiagAt) >= 2.0 {
            if pass.lines.isEmpty { lastEmptyDiagAt = now }
            let sample = pass.lines.first.map {
                String(format: "'%@' @(%.0f,%.0f %.0fx%.0f)", String($0.text.prefix(18)), $0.rect.minX, $0.rect.minY, $0.rect.width, $0.rect.height)
            } ?? "none"
            let err = pass.errorMsg.map { " err=\($0)" } ?? ""
            Self.recordDiag(
                String(
                    format: "ui=%@ prevDeg=%.0f g=(%.2f,%.2f) mot=%@ ocr=%@ probe=%d rot=%.0f obs=%d kept=%d tr=%d sz=%.0fx%.0f %@%@",
                    Self.orientName(uiOrient),
                    previewAngle,
                    grav.0, grav.1,
                    Self.orientName(motionOrient),
                    Self.orientName(usedOrient),
                    probed ? 1 : 0,
                    rotationDeg,
                    pass.rawObsCount,
                    pass.lines.count,
                    visible.count,
                    sz.width, sz.height,
                    sample,
                    err
                )
            )
        }

        if !unseenCandidates.isEmpty && config.isConfigured {
            var seenKeys = Set<String>()
            let batch = unseenCandidates
                .sorted { $0.area > $1.area }
                .compactMap { item -> String? in
                    let k = cacheKey(item.text, lang)
                    guard seenKeys.insert(k).inserted, !inFlight.contains(k) else { return nil }
                    inFlight.insert(k)
                    return item.text
                }
                .prefix(12)
            if !batch.isEmpty {
                translateBatch(Array(batch), lang: lang)
            }
        }
    }

    private func queueUnseen(_ text: String, lang: OpenEyeTargetLang, area: CGFloat, now: Date, into list: inout [(text: String, area: CGFloat)]) {
        let k = cacheKey(text, lang)
        if inFlight.contains(k) { return }
        if let retryAt = failedUntil[k], now < retryAt { return }
        list.append((text, area))
    }

    private func mergeLinesIntoParagraphs(_ input: [RawLine]) -> [MergedParagraph] {
        guard !input.isEmpty else { return [] }
        let sorted = input.sorted { $0.rect.minY < $1.rect.minY }
        var groups: [MergedParagraph] = []

        for line in sorted {
            var mergedIdx: Int?
            for i in groups.indices {
                let g = groups[i]
                let gap = line.rect.minY - g.lastLineRect.maxY
                let minH = min(g.avgLineHeight, line.rect.height)
                let maxH = max(g.avgLineHeight, line.rect.height)

                guard gap >= -minH * 0.45 && gap <= maxH * 1.15 else { continue }
                guard minH / maxH >= 0.56 else { continue }
                let overlap = max(0, min(g.rect.maxX, line.rect.maxX) - max(g.rect.minX, line.rect.minX))
                let minW = min(g.rect.width, line.rect.width)
                let leftAligned = abs(g.rect.minX - line.rect.minX) <= maxH * 1.9
                let centerAligned = abs(g.rect.midX - line.rect.midX) <= max(g.rect.width, line.rect.width) * 0.25
                if overlap >= minW * 0.30 && (leftAligned || centerAligned) {
                    mergedIdx = i
                    break
                }
            }

            if let idx = mergedIdx {
                var g = groups[idx]
                let n = CGFloat(g.lines.count)
                g.lines.append(line.text)
                g.rect = g.rect.union(line.rect)
                g.avgLineHeight = (g.avgLineHeight * n + line.rect.height) / (n + 1)
                g.lastLineRect = line.rect
                groups[idx] = g
            } else {
                groups.append(MergedParagraph(
                    lines: [line.text],
                    rect: line.rect,
                    avgLineHeight: line.rect.height,
                    lastLineRect: line.rect
                ))
            }
        }
        return groups
    }

    private func translateBatch(_ items: [String], lang: OpenEyeTargetLang) {
        let url = config.region.chatCompletionsUrl(customBase: config.customBaseUrl, workspaceId: config.workspaceId)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "qwen-mt-flash",
            "messages": [["role": "user", "content": items.joined(separator: "\n")]],
            "translation_options": ["source_lang": "auto", "target_lang": lang.mtName]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let keys = items.map { cacheKey($0, lang) }
        httpSession.dataTask(with: req) { [weak self] data, resp, err in
            guard let self else { return }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let content = msg["content"] as? String
            else {
                Self.recordDiag("MT fail status=\(status) items=\(items.count) err=\(err?.localizedDescription ?? "none")")
                self.ocrQueue.async {
                    let until = Date().addingTimeInterval(1.0)
                    for k in keys {
                        self.inFlight.remove(k)
                        self.failedUntil[k] = until
                    }
                }
                return
            }

            let lines = content
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            Self.recordDiag("MT ok status=200 in=\(items.count) out=\(lines.count)")

            self.ocrQueue.async {
                for k in keys { self.inFlight.remove(k) }
                let count = min(items.count, lines.count)
                guard count > 0 else {
                    let until = Date().addingTimeInterval(1.0)
                    for k in keys { self.failedUntil[k] = until }
                    return
                }
                for idx in 0..<count {
                    let src = items[idx]
                    let dst = lines[idx]
                    let k = keys[idx]
                    self.failedUntil.removeValue(forKey: k)
                    self.cache[k] = dst
                    for i in self.tracked.indices where self.textSimilarity(self.tracked[i].source, src) >= 0.85 {
                        self.tracked[i].translated = dst
                    }
                }
                if lines.count < items.count {
                    let until = Date().addingTimeInterval(0.7)
                    for idx in lines.count..<items.count {
                        self.failedUntil[keys[idx]] = until
                    }
                }
                self.onOverlays?(self.tracked.filter { !$0.translated.isEmpty })
            }
        }.resume()
    }

    private func cacheKey(_ text: String, _ lang: OpenEyeTargetLang) -> String {
        "\(lang.rawValue)::\(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    /// Locks width/height strictly once created; only moves center `(x, y)` on real pan!
    private func stabilizePositionOnly(_ prev: CGRect, _ next: CGRect) -> CGRect {
        let dx = next.midX - prev.midX
        let dy = next.midY - prev.midY
        if abs(dx) < 8 && abs(dy) < 8 { return prev }
        let dist = max(abs(dx), abs(dy))
        let alpha: CGFloat = dist > 48 ? 0.85 : 0.45
        let cx = prev.midX + dx * alpha
        let cy = prev.midY + dy * alpha
        return CGRect(x: cx - prev.width / 2, y: cy - prev.height / 2, width: prev.width, height: prev.height)
    }

    private func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        if inter.isNull { return 0 }
        let area = inter.width * inter.height
        let union = a.width * a.height + b.width * b.height - area
        return union > 0 ? area / union : 0
    }

    private func textSimilarity(_ a: String, _ b: String) -> CGFloat {
        let sa = Set(a.lowercased())
        let sb = Set(b.lowercased())
        if sa.isEmpty || sb.isEmpty { return 0 }
        let inter = sa.intersection(sb).count
        let union = sa.union(sb).count
        return union > 0 ? CGFloat(inter) / CGFloat(union) : 0
    }
}
