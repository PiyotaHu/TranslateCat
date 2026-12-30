import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @State private var showSettings = false
    @State private var showOpenEye = false

    var body: some View {
        ZStack {
            AmbientIceBackground()

            VStack(spacing: 14) {
                // Top bar: strictly floating eye + gear icons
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
                .padding(.horizontal, 2)

                // Top Card: Them (DE/EN -> ZH live line-by-line subtitles + Pause || + big waveform)
                ThemGlassCard()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom Card: Me (Push-to-Talk ZH -> DE/EN with water ripples + dual waveforms + haptics)
                MeGlassCard()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .onAppear { vm.requestPermissionAndStart() }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .fullScreenCover(isPresented: $showOpenEye, onDismiss: { vm.resumeAfterOpenEye() }) {
            OpenEyeView()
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
                    Text("DE / EN → 中")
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                Text(
                    !vm.meTranslatedText.isEmpty ? vm.meTranslatedText
                        : (vm.isSpeakingMe ? "正在听你说中文…" : "…")
                )
                .font(.system(size: vm.meTranslatedText.isEmpty ? 18 : 24, weight: .semibold))
                .foregroundStyle(vm.meTranslatedText.isEmpty ? Color(hex: 0x274B74).opacity(0.45) : Color(hex: 0x0F1E33))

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
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if !isPressing {
                                        isPressing = true
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        vm.onPressSpeakMe()
                                    }
                                }
                                .onEnded { _ in
                                    isPressing = false
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    vm.onReleaseSpeakMe()
                                }
                        )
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
