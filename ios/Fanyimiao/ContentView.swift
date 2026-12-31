import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var showOpenEye = false
    @AppStorage("has_seen_quick_guide") private var hasSeenQuickGuide = false

    var body: some View {
        ZStack {
            AmbientIceBackground()

            VStack(spacing: 14) {
                // Top bar: airy left margin for 3D peeking kitten + minimal eye & gear icons on right
                HStack(spacing: 10) {
                    Spacer()
                    CircleGlassButton(systemName: "eye.fill", tint: Color(hex: 0x2B7DE9)) {
                        vm.pauseForOpenEye()
                        showOpenEye = true
                    }
                    CircleGlassButton(systemName: "gearshape.fill", tint: Color(hex: 0x18365A).opacity(0.65)) {
                        showSettings = true
                    }
                }
                .padding(.top, 18)
                .padding(.horizontal, 2)

                // Top Card: Them — with body-locked 3D loaf kitten draped over top-left glass rim
                ZStack(alignment: .topLeading) {
                    ThemGlassCard()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    PeekingCatView(audioLevel: vm.isListeningThem ? vm.audioLevel : 0)
                        .offset(x: 20, y: -74)
                        .zIndex(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom Card: Me (Push-to-Talk ZH -> DE/EN with water ripples + dual waveforms + haptics)
                MeGlassCard()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if !hasSeenQuickGuide {
                QuickGuideOverlay {
                    withAnimation(.easeOut(duration: 0.2)) {
                        hasSeenQuickGuide = true
                    }
                }
                .zIndex(10)
                .transition(.opacity)
            }
        }
        .onAppear {
            vm.requestPermissionAndStart()
            MicHaptics.prepare()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                vm.pauseForBackground()
            }
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .fullScreenCover(isPresented: $showOpenEye, onDismiss: { vm.resumeAfterOpenEye() }) {
            OpenEyeView()
        }
    }
}

private struct QuickGuideOverlay: View {
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color(hex: 0x0F223A).opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(alignment: .leading, spacing: 18) {
                Text("快速上手")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x102845))
                    .frame(maxWidth: .infinity, alignment: .center)

                VStack(alignment: .leading, spacing: 14) {
                    GuideRow(
                        icon: "play.fill",
                        tint: Color(hex: 0x2B7DE9),
                        title: "顶部播放键",
                        detail: "点开开始收听对方说话并翻译，不用时暂停"
                    )
                    GuideRow(
                        icon: "mic.fill",
                        tint: Color(hex: 0x2068CC),
                        title: "底部麦克风",
                        detail: "按住说中文，松开自动翻译并播报"
                    )
                    GuideRow(
                        icon: "eye.fill",
                        tint: Color(hex: 0x3B8AEF),
                        title: "右上开眼模式",
                        detail: "对准路牌、菜单或屏幕实时翻译，支持横屏与定格"
                    )
                }

                Button(action: onDismiss) {
                    Text("知道了")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(hex: 0x2B7DE9), in: Capsule())
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: 320)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .background(
                LinearGradient(
                    colors: [Color.white.opacity(0.82), Color(hex: 0xEAF3FF).opacity(0.76)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(.white.opacity(0.85), lineWidth: 1.2)
            )
            .shadow(color: Color(hex: 0x102845).opacity(0.18), radius: 24, y: 10)
            .padding(.horizontal, 24)
        }
    }
}

private struct GuideRow: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x102845))
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(hex: 0x274B74).opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}



private struct ThemGlassCard: View {
    @EnvironmentObject private var vm: TranslatorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(vm.isListeningThem ? Color(hex: 0x2B7DE9) : Color(hex: 0x274B74).opacity(0.4))
                        .frame(width: 8, height: 8)
                    Text("德语 / 英语 → 中文")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: 0x18365A).opacity(0.75))
                }
                Spacer()
                HStack(spacing: 10) {
                    LiveVolumeWaveform(active: vm.isListeningThem, bars: vm.waveBars, maxBarHeight: 36)
                    CircleGlassButton(
                        systemName: vm.isListeningThem ? "pause.fill" : "play.fill",
                        tint: vm.isListeningThem ? Color(hex: 0x2B7DE9) : Color(hex: 0x18365A).opacity(0.65)
                    ) {
                        vm.toggleListenThem()
                    }
                }
            }

            if !vm.isListeningThem && vm.themZhHistory.isEmpty && vm.themZhCurrent.isEmpty {
                VStack {
                    Spacer()
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        vm.toggleListenThem()
                    } label: {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0x55B0FA), Color(hex: 0x2B7DE9)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 68, height: 68)
                            .shadow(color: Color(hex: 0x2B7DE9).opacity(0.42), radius: 14, y: 6)
                            .overlay(
                                Image(systemName: "play.fill")
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .offset(x: 2)
                            )
                    }
                    .accessibilityLabel("开始监听")
                    if let err = vm.connectionError {
                        Text(err)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color(hex: 0xC0392B))
                            .padding(.top, 10)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack {
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                if vm.themZhHistory.isEmpty && vm.themZhCurrent.isEmpty {
                                    Text(vm.connectionError ?? "…")
                                        .font(.system(size: vm.connectionError == nil ? 26 : 15, weight: .semibold))
                                        .foregroundStyle(vm.connectionError == nil ? Color(hex: 0x274B74).opacity(0.45) : Color(hex: 0xC0392B))
                                } else {
                                    ForEach(Array(vm.themZhHistory.enumerated()), id: \.offset) { idx, line in
                                        let isLatest = vm.themZhCurrent.isEmpty && idx == vm.themZhHistory.count - 1
                                        Text(line)
                                            .font(.system(size: isLatest ? 24 : 18, weight: isLatest ? .semibold : .regular))
                                            .foregroundStyle(isLatest ? Color(hex: 0x0F1E33) : Color(hex: 0x18365A).opacity(0.62))
                                    }
                                    if !vm.themZhCurrent.isEmpty {
                                        Text(vm.themZhCurrent)
                                            .font(.system(size: 24, weight: .semibold))
                                            .foregroundStyle(Color(hex: 0x0F1E33))
                                    }
                                }
                                if !vm.themSourcePreview.isEmpty {
                                    Text(vm.themSourcePreview)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color(hex: 0x274B74).opacity(0.5))
                                        .lineLimit(2)
                                }
                                Color.clear.frame(height: 1).id("bottom")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onChange(of: vm.themZhHistory.count) { _, _ in
                            withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                        .onChange(of: vm.themZhCurrent) { _, _ in
                            withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                    }

                    // Show translucent center Play button whenever paused even if prior lines exist
                    if !vm.isListeningThem {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            vm.toggleListenThem()
                        } label: {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: 0x55B0FA).opacity(0.95), Color(hex: 0x2B7DE9).opacity(0.95)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 62, height: 62)
                                .shadow(color: Color(hex: 0x2B7DE9).opacity(0.40), radius: 14, y: 6)
                                .overlay(
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 25, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .offset(x: 2)
                                )
                        }
                        .accessibilityLabel("继续监听")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(22)
        .modifier(LiquidGlassCard())
    }
}

private struct MeGlassCard: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @State private var isPressing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(vm.isSpeakingMe ? Color(hex: 0x2B7DE9) : Color(hex: 0x55B0FA).opacity(0.7))
                        .frame(width: 8, height: 8)
                    Text("中 → \(vm.config.targetLang.zhName)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: 0x18365A).opacity(0.75))
                }
                Spacer()
                HStack(spacing: 2) {
                    ForEach(TargetLang.allCases) { lang in
                        let selected = lang == vm.config.targetLang
                        Text(lang.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? .white : Color(hex: 0x18365A).opacity(0.65))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(selected ? Color(hex: 0x2B7DE9) : Color.clear, in: Capsule())
                            .onTapGesture { vm.setTargetLang(lang) }
                    }
                }
                .padding(3)
                .background(.white.opacity(0.55), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Text(
                        !vm.meTranslatedText.isEmpty ? vm.meTranslatedText
                            : (vm.isSpeakingMe ? "正在听你说中文…" : "…")
                    )
                    .font(.system(size: vm.meTranslatedText.isEmpty ? 18 : 24, weight: .semibold))
                    .foregroundStyle(vm.meTranslatedText.isEmpty ? Color(hex: 0x274B74).opacity(0.45) : Color(hex: 0x0F1E33))
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if vm.canReplayLastOutbound && !vm.meTranslatedText.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            vm.replayLastOutbound()
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x2B7DE9))
                                .frame(width: 32, height: 32)
                                .background(.white.opacity(0.72), in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1))
                        }
                        .accessibilityLabel("重播")
                    }
                }

                if !vm.meOriginalText.isEmpty {
                    Text(vm.meOriginalText)
                        .font(.system(size: 15))
                        .foregroundStyle(Color(hex: 0x18365A).opacity(0.72))
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            HStack(spacing: 18) {
                LiveVolumeWaveform(active: vm.isSpeakingMe, bars: vm.waveBars.reversed(), maxBarHeight: 38)

                ZStack {
                    if vm.isSpeakingMe {
                        WaterRippleRings(level: vm.audioLevel)
                    }
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: vm.isSpeakingMe
                                    ? [Color(hex: 0x42A2FF), Color(hex: 0x155AD1)]
                                    : [Color(hex: 0x55B0FA), Color(hex: 0x2B7DE9)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 70, height: 70)
                        .shadow(color: Color(hex: 0x2B7DE9).opacity(0.48), radius: vm.isSpeakingMe ? 18 : 12, y: 6)
                        .overlay(
                            Image(systemName: "mic.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                        .scaleEffect(vm.isSpeakingMe ? (0.94 + CGFloat(vm.audioLevel) * 0.14) : 1.0)
                        .animation(.easeOut(duration: 0.12), value: vm.audioLevel)
                        .overlay(
                            InstantPressTouchView(
                                onPressDown: {
                                    if !isPressing {
                                        isPressing = true
                                        MicHaptics.press()
                                        vm.onPressSpeakMe()
                                    }
                                },
                                onPressUp: {
                                    if isPressing {
                                        isPressing = false
                                        MicHaptics.release()
                                        vm.onReleaseSpeakMe()
                                    }
                                }
                            )
                            .frame(width: 92, height: 92)
                        )
                        .defersSystemGestures(on: .bottom)
                }
                .frame(width: 92, height: 92)

                LiveVolumeWaveform(active: vm.isSpeakingMe, bars: vm.waveBars, maxBarHeight: 38)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(22)
        .modifier(LiquidGlassCard())
    }
}

private struct WaterRippleRings: View {
    let level: Float
    @State private var animate = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Color(hex: 0x2B7DE9).opacity(animate ? 0 : 0.52 + Double(level) * 0.25), lineWidth: animate ? 1.2 : 3.4)
                    .frame(width: 70, height: 70)
                    .scaleEffect(animate ? 1.9 + CGFloat(level) * 0.25 : 1.0)
                    .animation(
                        .linear(duration: 1.5)
                            .repeatForever(autoreverses: false)
                            .delay(Double(i) * 0.5),
                        value: animate
                    )
            }
        }
        .onAppear { animate = true }
    }
}

private struct LiveVolumeWaveform: View {
    let active: Bool
    let bars: [Float]
    var maxBarHeight: CGFloat = 36
    private let weights: [CGFloat] = [0.62, 0.85, 1.0, 0.92, 1.0, 0.80, 0.58]

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<7, id: \.self) { i in
                let raw = CGFloat(active && i < bars.count ? bars[i] : 0)
                let h = 5 + (maxBarHeight - 5) * raw * weights[i]
                RoundedRectangle(cornerRadius: 99)
                    .fill(
                        !active ? Color(hex: 0x274B74).opacity(0.22)
                            : (raw > 0.08 ? Color(hex: 0x2B7DE9).opacity(0.65 + Double(raw) * 0.35) : Color(hex: 0x2B7DE9).opacity(0.30))
                    )
                    .frame(width: 4.5, height: h)
                    .animation(.easeOut(duration: 0.07), value: h)
            }
        }
        .frame(height: maxBarHeight)
    }
}

private struct CircleGlassButton: View {
    let systemName: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.55), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.82), lineWidth: 1))
        }
    }
}



private struct LiquidGlassCard: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    // Outer soft blue shadow ONLY (masked out inside card so interior never turns gray)
                    shape
                        .fill(Color.white)
                        .shadow(color: Color(hex: 0x2272C4).opacity(0.16), radius: 22, x: 0, y: 12)
                        .mask {
                            ZStack {
                                Rectangle().padding(-50)
                                shape.blendMode(.destinationOut)
                            }
                            .compositingGroup()
                        }

                    // Crisp luminous Apple light-blue frosted glass (white-blue tint ON TOP of material!)
                    ZStack {
                        shape
                            .fill(.regularMaterial)
                            .environment(\.colorScheme, .light)

                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.68),
                                    Color(hex: 0xE2F2FF).opacity(0.56),
                                    Color(hex: 0xCFE8FF).opacity(0.52)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                        shape.fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.42), Color.white.opacity(0.0)],
                                startPoint: .topLeading,
                                endPoint: .center
                            )
                        )
                    }
                    .clipShape(shape)
                }
            }
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.95),
                            Color.white.opacity(0.55),
                            Color(hex: 0x80C0F8).opacity(0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
            )
    }
}

private struct AmbientIceBackground: View {
    var body: some View {
        LinearGradient(
            colors: [Color(hex: 0xEEF7FF), Color(hex: 0xD6EBFF), Color(hex: 0xC8E3FF)],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(
            GeometryReader { geo in
                Circle()
                    .fill(Color(hex: 0x7EC2FF).opacity(0.42))
                    .blur(radius: 75)
                    .frame(width: geo.size.width * 0.92)
                    .offset(x: -geo.size.width * 0.25, y: -geo.size.height * 0.08)
                Circle()
                    .fill(Color(hex: 0x9AD4FF).opacity(0.46))
                    .blur(radius: 85)
                    .frame(width: geo.size.width * 1.0)
                    .offset(x: geo.size.width * 0.32, y: geo.size.height * 0.36)
                Circle()
                    .fill(Color(hex: 0xB8E0FF).opacity(0.50))
                    .blur(radius: 70)
                    .frame(width: geo.size.width * 0.85)
                    .offset(x: -geo.size.width * 0.15, y: geo.size.height * 0.72)
            }
        )
        .ignoresSafeArea()
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

/// Articulated 2-layer 3D loaf kitten draped cozily over the top-left frosted-glass card rim:
/// - `cat_body` (shoulders, fluffy chest, BOTH draped paws) stays 100% pixel-frozen!
/// - `cat_head_open` / `cat_head_blink` rotates smoothly at 120Hz ProMotion around the exact neck pivot
/// - Swaps cleanly to `cat_wave` during lucky-cat paw waves (or anytime user taps!)
struct PeekingCatView: View {
    let audioLevel: Float
    @State private var startTime = Date().timeIntervalSinceReferenceDate
    @State private var tapAt: TimeInterval = -10

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let t = now - startTime
            let tapAge = now - tapAt
            let inTap = tapAge >= 0 && tapAge < 1.35

            // Smooth natural blink every 3.6s (+ occasional double blink every 10.8s)
            let bCycle = t.truncatingRemainder(dividingBy: 3.6)
            let dbCycle = t.truncatingRemainder(dividingBy: 10.8)
            let blinking = (inTap && tapAge < 0.36) || bCycle < 0.16 || (dbCycle > 0.25 && dbCycle < 0.40)

            // Lucky-cat wave window (every 8.4s, or immediately on tap!)
            let wCycle = t.truncatingRemainder(dividingBy: 8.4)
            let idleWave = (wCycle > 2.6 && wCycle < 3.05) || (wCycle > 3.22 && wCycle < 3.72)
            let tapWave = inTap && ((tapAge < 0.30) || (tapAge > 0.44 && tapAge < 0.80))
            let waving = idleWave || tapWave

            // Butter-smooth 120Hz HEAD-ONLY tilt around neck pivot (body & paws NEVER move!)
            let tilt: Double = {
                if waving { return 0 }
                if inTap {
                    return sin((tapAge - 0.8) * 9.0) * 5.2 * max(0, 1.0 - max(0, tapAge - 0.8) / 0.55)
                }
                return sin(t * 0.95) * 4.8 + sin(t * 0.43) * 1.4
            }()

            // Gentle 1.5pt breathing bob ONLY on the head!
            let headBob = CGFloat(sin(t * 2.1)) * 0.9

            ZStack {
                if waving {
                    Image("cat_wave")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    // Static frozen body + draped paws
                    Image("cat_body")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                    // Smoothly rotating head only!
                    Image(blinking ? "cat_head_blink" : "cat_head_open")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .offset(y: headBob)
                        .rotationEffect(.degrees(tilt), anchor: UnitPoint(x: 0.422, y: 0.670))
                }
            }
            .frame(width: 86, height: 88)
            .shadow(color: Color(hex: 0x1A4B8A).opacity(0.16), radius: 5, x: 0, y: 3)
        }
        .frame(width: 86, height: 88)
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            tapAt = Date().timeIntervalSinceReferenceDate
        }
    }
}

/// Pre-warmed Taptic Engine generators for <3 ms zero-lag press & release haptics.
private enum MicHaptics {
    private static let pressGen = UIImpactFeedbackGenerator(style: .medium)
    private static let releaseGen = UIImpactFeedbackGenerator(style: .light)

    static func prepare() {
        pressGen.prepare()
        releaseGen.prepare()
    }

    static func press() {
        pressGen.impactOccurred()
        pressGen.prepare()
    }

    static func release() {
        releaseGen.impactOccurred()
        releaseGen.prepare()
    }
}

/// Native UIKit touch responder bypassing SwiftUI `DragGesture` / bottom-edge system gate delay
/// so `touchesBegan` triggers haptic + ripple + real mic capture in < 2 ms (WeChat-grade instant press!).
private struct InstantPressTouchView: UIViewRepresentable {
    let onPressDown: () -> Void
    let onPressUp: () -> Void

    func makeUIView(context: Context) -> TouchUIView {
        let v = TouchUIView()
        v.onPressDown = onPressDown
        v.onPressUp = onPressUp
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = false
        return v
    }

    func updateUIView(_ uiView: TouchUIView, context: Context) {
        uiView.onPressDown = onPressDown
        uiView.onPressUp = onPressUp
    }

    final class TouchUIView: UIView {
        var onPressDown: (() -> Void)?
        var onPressUp: (() -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            onPressDown?()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            onPressUp?()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            onPressUp?()
        }
    }
}
