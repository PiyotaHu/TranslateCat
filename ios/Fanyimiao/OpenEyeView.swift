import AVFoundation
import SwiftUI
import Vision

/// Native iOS Open-Eye Mode:
/// - Calm 0.65 s OCR refresh cadence (first frame runs instantly; eliminates nervous wobbling)
/// - Quantized font-size lock per block (zero breathing/flicker)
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

            // Translucent rounded glass paragraph overlays positioned in exact screen points
            ForEach(overlays) { block in
                let isRotated = abs(block.rotationDeg) > 45
                let boxW = max(44, (isRotated ? block.rect.height : block.rect.width) + 12)
                let boxH = max(22, (isRotated ? block.rect.width : block.rect.height) + 8)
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
            .allowsHitTesting(false)
            .ignoresSafeArea()

            // Minimal top controls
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
        .onAppear {
            AppDelegate.setOrientation(.allButUpsideDown)
        }
        .onDisappear {
            AppDelegate.setOrientation(.portrait)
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
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "fanyimiao.openeye.session", qos: .userInitiated)
    private let ocrQueue = DispatchQueue(label: "fanyimiao.openeye.ocr", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var videoDevice: AVCaptureDevice?
    private var currentZoom: CGFloat = 1.0
    private var viewSize: CGSize = .zero
    private var currentOrientation: UIInterfaceOrientation = .portrait
    private var physicalOrientation: UIInterfaceOrientation = .portrait
    private var lastAppliedOrientation: UIInterfaceOrientation = .unknown
    private var lastPhysicalOrientation: UIInterfaceOrientation = .unknown
    private var orientationObserver: NSObjectProtocol?
    private let stateLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?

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
                let (_, uiOrient, _) = self.currentLayoutState()
                let cgOrient = Self.cgOrientation(for: uiOrient)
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

    private static func cgOrientation(for orient: UIInterfaceOrientation) -> CGImagePropertyOrientation {
        switch orient {
        case .landscapeRight: return .up
        case .landscapeLeft: return .down
        case .portraitUpsideDown: return .left
        default: return .right
        }
    }

    private static func videoRotationAngle(for orient: UIInterfaceOrientation) -> CGFloat {
        switch orient {
        case .landscapeRight: return 0
        case .landscapeLeft: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }

    private static func swapsDimensions(for orient: UIInterfaceOrientation) -> Bool {
        switch orient {
        case .landscapeLeft, .landscapeRight: return false
        default: return true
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
                // `autoFocus` focuses cleanly at the tapped point and LOCKS without hunting!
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
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateLayoutState()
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
        if let obs = orientationObserver {
            NotificationCenter.default.removeObserver(obs)
            orientationObserver = nil
        }
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    private func readPhysicalOrientation(fallback: UIInterfaceOrientation) -> UIInterfaceOrientation {
        switch UIDevice.current.orientation {
        case .landscapeLeft: return .landscapeRight   // Dynamic Island on LEFT (natural rear sensor!)
        case .landscapeRight: return .landscapeLeft   // Dynamic Island on RIGHT
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return fallback
        }
    }

    private func updateLayoutState() {
        let uiOrient = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let physOrient = readPhysicalOrientation(fallback: uiOrient)
        let sz = view.bounds.size
        if let conn = previewLayer?.connection {
            let angle = Self.videoRotationAngle(for: uiOrient)
            if conn.isVideoRotationAngleSupported(angle) {
                conn.videoRotationAngle = angle
            }
        }
        stateLock.lock()
        let orientChanged = (lastAppliedOrientation != .unknown && lastAppliedOrientation != uiOrient)
            || (lastPhysicalOrientation != .unknown && lastPhysicalOrientation != physOrient)
        viewSize = sz
        currentOrientation = uiOrient
        physicalOrientation = physOrient
        lastAppliedOrientation = uiOrient
        lastPhysicalOrientation = physOrient
        stateLock.unlock()

        if orientChanged {
            ocrQueue.async { [weak self] in
                guard let self else { return }
                self.tracked.removeAll()
                self.lastOcrAt = .distantPast
                self.onOverlays?([])
            }
        }
    }

    private func currentLayoutState() -> (CGSize, UIInterfaceOrientation, UIInterfaceOrientation) {
        stateLock.lock()
        let triple = (viewSize, currentOrientation, physicalOrientation)
        stateLock.unlock()
        return triple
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

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if frozen { return }
        latestPixelBuffer = pixelBuffer

        let now = Date()
        guard !busy, now.timeIntervalSince(lastOcrAt) >= minOcrInterval else { return }
        let (sz, uiOrient, physOrient) = currentLayoutState()
        guard sz.width > 10 && sz.height > 10 else { return }

        busy = true
        lastOcrAt = now
        defer { busy = false }

        // Handle BOTH true landscape UI rotation AND Portrait-Lock-ON landscape shooting!
        let portraitLockedLandscape = (uiOrient == .portrait && (physOrient == .landscapeLeft || physOrient == .landscapeRight))
        let ocrOrient = portraitLockedLandscape ? physOrient : uiOrient
        let textRotationDeg: Double = {
            guard portraitLockedLandscape else { return 0 }
            return physOrient == .landscapeRight ? 90 : -90
        }()

        let rawW = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let rawH = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let swapUI = Self.swapsDimensions(for: uiOrient)
        let uiBufW = swapUI ? rawH : rawW
        let uiBufH = swapUI ? rawW : rawH
        let scale = max(sz.width / uiBufW, sz.height / uiBufH)
        let offsetX = (sz.width - uiBufW * scale) / 2
        let offsetY = (sz.height - uiBufH * scale) / 2

        let cgOrient = Self.cgOrientation(for: ocrOrient)
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: cgOrient)
        try? handler.perform([textRequest])

        var rawLines: [RawLine] = []
        for obs in textRequest.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let text = cand.string
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2, text.filter({ $0.isLetter }).count >= 2 else { continue }

            let b = obs.boundingBox
            let mapped: CGRect
            if !portraitLockedLandscape {
                mapped = CGRect(
                    x: b.minX * uiBufW * scale + offsetX,
                    y: (1.0 - b.maxY) * uiBufH * scale + offsetY,
                    width: b.width * uiBufW * scale,
                    height: b.height * uiBufH * scale
                )
            } else if physOrient == .landscapeRight {
                // Physical Island LEFT (OCR .up), UI still portrait (.right): map back to portrait view coords!
                mapped = CGRect(
                    x: b.minY * uiBufW * scale + offsetX,
                    y: b.minX * uiBufH * scale + offsetY,
                    width: b.height * uiBufW * scale,
                    height: b.width * uiBufH * scale
                )
            } else {
                // Physical Island RIGHT (OCR .down), UI still portrait (.right)
                mapped = CGRect(
                    x: (1.0 - b.maxY) * uiBufW * scale + offsetX,
                    y: (1.0 - b.maxX) * uiBufH * scale + offsetY,
                    width: b.height * uiBufW * scale,
                    height: b.width * uiBufH * scale
                )
            }

            if portraitLockedLandscape {
                if mapped.height < 22 || mapped.width < 11 { continue }
                if mapped.width > mapped.height * 2.2 { continue }
            } else {
                if mapped.width < 22 || mapped.height < 11 { continue }
                if mapped.height > mapped.width * 2.2 { continue }
                if mapped.maxY < 56 { continue }
            }
            if mapped.maxX < 8 || mapped.minX > sz.width - 8 { continue }
            rawLines.append(RawLine(text: text, rect: mapped))
        }

        let paragraphs = portraitLockedLandscape
            ? rawLines.map { MergedParagraph(lines: [$0.text], rect: $0.rect, avgLineHeight: $0.rect.width, lastLineRect: $0.rect) }
            : mergeLinesIntoParagraphs(rawLines)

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
                // Keep size & locked font size rock-solid once created; only translate center when panning!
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
                tracked[bestIdx].lastSeen = now
                if nextDst.isEmpty && cached == nil {
                    queueUnseen(src, lang: lang, area: p.rect.width * p.rect.height, now: now, into: &unseenCandidates)
                }
            } else {
                let font = OverlayBlock.quantizedFontSize(
                    avgLineHeight: p.avgLineHeight,
                    rectHeight: portraitLockedLandscape ? p.rect.width : p.rect.height,
                    lineCount: p.lines.count
                )
                tracked.append(OverlayBlock(
                    id: UUID(),
                    source: src,
                    translated: cached ?? "",
                    rect: p.rect,
                    lockedFontSize: font,
                    rotationDeg: textRotationDeg,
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
        onOverlays?(tracked.filter { !$0.translated.isEmpty })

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
        httpSession.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self else { return }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let content = msg["content"] as? String
            else {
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
                if !self.frozen {
                    self.onOverlays?(self.tracked.filter { !$0.translated.isEmpty })
                } else {
                    // Still populate newly arrived translations for already-frozen boxes!
                    self.onOverlays?(self.tracked.filter { !$0.translated.isEmpty })
                }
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
