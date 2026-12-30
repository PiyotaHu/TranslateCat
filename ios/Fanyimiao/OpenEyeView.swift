import AVFoundation
import SwiftUI
import Vision

/// Native iOS Open-Eye Mode with Android `v0.6.0` parity:
/// - Exact `resizeAspectFill` screen-point mapping matching Android `OpenEyeScreen.kt`
/// - Paragraph-level block merging (groups adjacent Vision lines into whole paragraphs!)
/// - Spatial IoU + text-similarity dedup (zero ghost trails while panning)
/// - 8 pt deadzone + 16% size-lock hysteresis + 0.35 s grace (rock-solid, zero jitter/flicker)
/// - Reused Apple `Vision` `.accurate` request (`minimumTextHeight = 0.010`, language correction off)
/// - Warm dedicated `URLSession` + `prewarm()` + `inFlight` dedup + resilient line mapping
struct OpenEyeView: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var targetLang: OpenEyeTargetLang = .zh
    @State private var overlays: [OverlayBlock] = []
    @State private var zoomFactor: CGFloat = 1.0
    @State private var pinchStartZoom: CGFloat = 1.0
    @State private var maxZoom: CGFloat = 6.0

    var body: some View {
        ZStack {
            OpenEyeCameraHost(
                targetLang: targetLang,
                config: vm.config,
                zoomFactor: $zoomFactor,
                maxZoom: $maxZoom,
                overlays: $overlays
            )
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .gesture(
                MagnificationGesture()
                    .onChanged { scale in
                        let clamped = max(1.0, min(maxZoom, pinchStartZoom * scale))
                        zoomFactor = clamped
                    }
                    .onEnded { _ in
                        pinchStartZoom = zoomFactor
                    }
            )

            // Translucent rounded glass paragraph overlays positioned in exact screen points
            ForEach(overlays) { block in
                let fontSize = block.targetFontSize
                Text(block.translated)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                    .lineSpacing(1.5)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.45)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(
                        width: max(44, block.rect.width + 12),
                        height: max(22, block.rect.height + 8),
                        alignment: .leading
                    )
                    .background(Color(hex: 0x162230).opacity(0.63), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.38), lineWidth: 1))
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

                // Compact translucent zoom pill (1× / 2× / 3×)
                HStack(spacing: 4) {
                    ForEach([CGFloat(1.0), CGFloat(2.0), CGFloat(3.0)], id: \.self) { preset in
                        let isSelected = abs(zoomFactor - preset) < 0.25
                        Text(isSelected && abs(zoomFactor - preset) >= 0.08 ? String(format: "%.1f×", zoomFactor) : String(format: "%.0f×", preset))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 34)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color(hex: 0x2B7DE9) : .clear, in: Capsule())
                            .onTapGesture {
                                let clamped = min(maxZoom, preset)
                                zoomFactor = clamped
                                pinchStartZoom = clamped
                            }
                    }
                }
                .padding(3)
                .background(Color(hex: 0x142840).opacity(0.48), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.42), lineWidth: 1))
                .padding(.bottom, 22)
            }
        }
    }
}

struct OverlayBlock: Identifiable {
    let id: UUID
    var source: String
    var translated: String
    var rect: CGRect          // Exact screen points (matches preview layer resizeAspectFill)
    var avgLineHeight: CGFloat
    var lineCount: Int
    var lastSeen: Date

    var targetFontSize: CGFloat {
        let byLine = avgLineHeight * 0.86
        let byHeight = (rect.height / CGFloat(max(1, lineCount))) * 0.88
        return max(10, min(26, min(byLine, byHeight)))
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
    @Binding var overlays: [OverlayBlock]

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
    }
}

private final class CameraOCRController: UIViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "fanyimiao.openeye.session", qos: .userInitiated)
    private let ocrQueue = DispatchQueue(label: "fanyimiao.openeye.ocr", qos: .userInteractive)
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var videoDevice: AVCaptureDevice?
    private var currentZoom: CGFloat = 1.0
    private var viewSize: CGSize = .zero
    private let viewSizeLock = NSLock()

    private var busy = false
    private var lastOcrAt = Date.distantPast
    private let minOcrInterval: TimeInterval = 0.14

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
        if config.isConfigured {
            prewarmConnection()
        }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        updateViewSize(view.bounds.size)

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
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        updateViewSize(view.bounds.size)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    private func updateViewSize(_ sz: CGSize) {
        viewSizeLock.lock()
        viewSize = sz
        viewSizeLock.unlock()
    }

    private func currentViewSize() -> CGSize {
        viewSizeLock.lock()
        let sz = viewSize
        viewSizeLock.unlock()
        return sz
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
        let now = Date()
        guard !busy, now.timeIntervalSince(lastOcrAt) >= minOcrInterval,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        let sz = currentViewSize()
        guard sz.width > 10 && sz.height > 10 else { return }

        busy = true
        lastOcrAt = now
        defer { busy = false }

        // Exact portrait resizeAspectFill mapping matching Android OpenEyeScreen.kt
        let rotatedW = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let rotatedH = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let scale = max(sz.width / rotatedW, sz.height / rotatedH)
        let offsetX = (sz.width - rotatedW * scale) / 2
        let offsetY = (sz.height - rotatedH * scale) / 2

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right)
        try? handler.perform([textRequest])

        // 1. Collect valid line observations mapped to screen points
        var rawLines: [RawLine] = []
        for obs in textRequest.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let text = cand.string
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2, text.filter({ $0.isLetter }).count >= 2 else { continue }

            let b = obs.boundingBox
            let mapped = CGRect(
                x: b.minX * rotatedW * scale + offsetX,
                y: (1.0 - b.maxY) * rotatedH * scale + offsetY,
                width: b.width * rotatedW * scale,
                height: b.height * rotatedH * scale
            )
            // Skip tiny noise, narrow vertical labels, and status bar region
            if mapped.width < 22 || mapped.height < 11 { continue }
            if mapped.height > mapped.width * 2.2 { continue }
            if mapped.maxY < 56 { continue }
            if mapped.maxX < 8 || mapped.minX > sz.width - 8 { continue }
            rawLines.append(RawLine(text: text, rect: mapped))
        }

        // 2. Merge adjacent lines into whole paragraphs (matches Android ML Kit TextBlock!)
        let paragraphs = mergeLinesIntoParagraphs(rawLines)

        // 3. Stabilize & match tracked blocks (IoU first, then text similarity for pan tracking)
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
                let nextRect = stabilizeRect(prev.rect, p.rect)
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
                tracked[bestIdx].avgLineHeight = (prev.avgLineHeight * 0.7 + p.avgLineHeight * 0.3)
                tracked[bestIdx].lineCount = max(1, p.lines.count)
                tracked[bestIdx].lastSeen = now
                if nextDst.isEmpty && cached == nil {
                    queueUnseen(src, lang: lang, area: p.rect.width * p.rect.height, now: now, into: &unseenCandidates)
                }
            } else {
                tracked.append(OverlayBlock(
                    id: UUID(),
                    source: src,
                    translated: cached ?? "",
                    rect: p.rect,
                    avgLineHeight: p.avgLineHeight,
                    lineCount: max(1, p.lines.count),
                    lastSeen: now
                ))
                matched.insert(tracked.count - 1)
                if cached == nil {
                    queueUnseen(src, lang: lang, area: p.rect.width * p.rect.height, now: now, into: &unseenCandidates)
                }
            }
        }

        // Fast 0.38s expiry eliminates motion trails while preventing 1-frame blink
        tracked.removeAll { now.timeIntervalSince($0.lastSeen) > 0.38 }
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

                // Must be vertically adjacent (same paragraph spacing, not next card/section)
                guard gap >= -minH * 0.45 && gap <= maxH * 1.15 else { continue }
                // Must have similar font size (don't merge big title with body text)
                guard minH / maxH >= 0.56 else { continue }
                // Must overlap horizontally and share similar column alignment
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
                self.onOverlays?(self.tracked.filter { !$0.translated.isEmpty })
            }
        }.resume()
    }

    private func cacheKey(_ text: String, _ lang: OpenEyeTargetLang) -> String {
        "\(lang.rawValue)::\(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private func stabilizeRect(_ prev: CGRect, _ next: CGRect) -> CGRect {
        let maxDiff = max(
            max(abs(prev.minX - next.minX), abs(prev.maxX - next.maxX)),
            max(abs(prev.minY - next.minY), abs(prev.maxY - next.maxY))
        )
        if maxDiff < 5 { return prev }

        let alpha: CGFloat
        if maxDiff > 45 {
            alpha = 0.85
        } else if maxDiff > 18 {
            alpha = 0.58
        } else {
            alpha = 0.28
        }
        let x = prev.minX + (next.minX - prev.minX) * alpha
        let y = prev.minY + (next.minY - prev.minY) * alpha
        let w = prev.width + (next.width - prev.width) * alpha
        let h = prev.height + (next.height - prev.height) * alpha

        let wRatio = abs(w - prev.width) / max(1, prev.width)
        let hRatio = abs(h - prev.height) / max(1, prev.height)
        if wRatio < 0.16 && hRatio < 0.16 {
            let cx = x + w / 2
            let cy = y + h / 2
            return CGRect(x: cx - prev.width / 2, y: cy - prev.height / 2, width: prev.width, height: prev.height)
        }
        return CGRect(x: x, y: y, width: w, height: h)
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
