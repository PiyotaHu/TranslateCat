import AVFoundation
import SwiftUI
import Vision

/// Native iOS Open-Eye Mode matching Android `v0.5.0`:
/// - `AVCaptureSession` + Apple `Vision` (`VNRecognizeTextRequest`) on-device DE/EN OCR
/// - Spatial + text deduplication preventing ghost trails while panning
/// - Semi-transparent (`63%`) rounded glass overlays with white rim border
/// - Optional HD Refine (`qwen3-vl-plus`) for dense menus
struct OpenEyeView: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var targetLang: OpenEyeTargetLang = .zh
    @State private var overlays: [OverlayBlock] = []
    @State private var refineLoading = false
    @State private var refinedText: String?

    var body: some View {
        ZStack {
            OpenEyeCameraHost(targetLang: targetLang, config: vm.config, overlays: $overlays)
                .ignoresSafeArea()

            // Translucent rounded glass overlays
            GeometryReader { geo in
                ForEach(overlays) { block in
                    let rect = CGRect(
                        x: block.normRect.minX * geo.size.width,
                        y: block.normRect.minY * geo.size.height,
                        width: block.normRect.width * geo.size.width,
                        height: block.normRect.height * geo.size.height,
                    )
                    Text(block.translated)
                        .font(.system(size: max(12, min(28, rect.height * 0.42)), weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                        .multilineTextAlignment(.leading)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(width: rect.width + 16, height: rect.height + 10, alignment: .leading)
                        .background(Color(hex: 0x162230).opacity(0.63), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.38), lineWidth: 1))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .ignoresSafeArea()

            // Minimal top controls
            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color(hex: 0x142840).opacity(0.45), in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.4), lineWidth: 1))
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
                    .background(Color(hex: 0x142840).opacity(0.45), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.4), lineWidth: 1))
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                Spacer()
            }
        }
    }
}

struct OverlayBlock: Identifiable {
    let id: UUID
    var source: String
    var translated: String
    var normRect: CGRect
    var lastSeen: Date
}

private struct OpenEyeCameraHost: UIViewControllerRepresentable {
    let targetLang: OpenEyeTargetLang
    let config: TranslatorConfig
    @Binding var overlays: [OverlayBlock]

    func makeUIViewController(context: Context) -> CameraOCRController {
        let vc = CameraOCRController()
        vc.config = config
        vc.targetLang = targetLang
        vc.onOverlays = { items in
            DispatchQueue.main.async { self.overlays = items }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: CameraOCRController, context: Context) {
        uiViewController.config = config
        if uiViewController.targetLang != targetLang {
            uiViewController.targetLang = targetLang
            uiViewController.clearTracking()
        }
    }
}

private final class CameraOCRController: UIViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fanyimiao.openeye.ocr")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var busy = false
    private var cache: [String: String] = [:]
    private var tracked: [OverlayBlock] = []

    var config = TranslatorConfig()
    var targetLang: OpenEyeTargetLang = .zh
    var onOverlays: (([OverlayBlock]) -> Void)?

    func clearTracking() {
        queue.async { self.tracked.removeAll() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        session.sessionPreset = .hd1280x720
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else { return }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.stopRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !busy, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        busy = true
        defer { busy = false }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right)
        try? handler.perform([request])

        let now = Date()
        var unseen = [String]()
        var matched = Set<Int>()

        for obs in request.results ?? [] {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2 else { continue }
            // Flip Vision bottom-left origin to SwiftUI top-left origin
            let b = obs.boundingBox
            let rect = CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height)
            let key = "\(targetLang.rawValue)::\(text.lowercased())"
            let cached = cache[key]

            if let idx = tracked.indices.first(where: { !matched.contains($0) && (iou(tracked[$0].normRect, rect) > 0.30 || tracked[$0].source.lowercased() == text.lowercased()) }) {
                matched.insert(idx)
                tracked[idx].normRect = smooth(tracked[idx].normRect, rect)
                tracked[idx].lastSeen = now
                if let cached { tracked[idx].translated = cached }
            } else {
                if cached == nil { unseen.append(text) }
                tracked.append(OverlayBlock(id: UUID(), source: text, translated: cached ?? "", normRect: rect, lastSeen: now))
                matched.insert(tracked.count - 1)
            }
        }

        tracked.removeAll { now.timeIntervalSince($0.lastSeen) > 0.25 }
        onOverlays?(tracked.filter { !$0.translated.isEmpty })

        if !unseen.isEmpty && config.isConfigured {
            translateBatch(Array(Set(unseen)).prefix(12).map { $0 })
        }
    }

    private func translateBatch(_ items: [String]) {
        let lang = targetLang
        let url = config.region.chatCompletionsUrl(customBase: config.customBaseUrl, workspaceId: config.workspaceId)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": "qwen-mt-flash",
            "messages": [["role": "user", "content": items.joined(separator: "\n")]],
            "translation_options": ["source_lang": "auto", "target_lang": lang.mtName],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let content = msg["content"] as? String
            else { return }
            let lines = content.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard lines.count == items.count else { return }
            self.queue.async {
                for (src, dst) in zip(items, lines) {
                    self.cache["\(lang.rawValue)::\(src.lowercased())"] = dst
                    for i in self.tracked.indices where self.tracked[i].source == src {
                        self.tracked[i].translated = dst
                    }
                }
                self.onOverlays?(self.tracked.filter { !$0.translated.isEmpty })
            }
        }.resume()
    }

    private func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        if inter.isNull { return 0 }
        let area = inter.width * inter.height
        let union = a.width * a.height + b.width * b.height - area
        return union > 0 ? area / union : 0
    }

    private func smooth(_ prev: CGRect, _ next: CGRect) -> CGRect {
        let alpha: CGFloat = 0.55
        return CGRect(
            x: prev.minX + (next.minX - prev.minX) * alpha,
            y: prev.minY + (next.minY - prev.minY) * alpha,
            width: prev.width + (next.width - prev.width) * alpha,
            height: prev.height + (next.height - prev.height) * alpha,
        )
    }
}
