import SwiftUI

/// 原生液态玻璃设置页（iOS 26 Liquid Glass，低版本回退毛玻璃）。
/// 沿用旧壳版已验证写法：开关是系统原生 Toggle，iOS 26 上滑块自带
/// 液态玻璃按压变形；面板与每一行用 glassEffect，关闭按钮 .glassProminent。
/// 液态玻璃只出现在这里，牌桌按钮一律深蓝金边（Hayden 明确要求）。
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    var onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                // 遮罩只做透明度过渡且铺满全屏，绝不参与缩放，避免黑边
                backdrop
                    .transition(.opacity)

                panel(landscape: landscape)
                    .frame(maxWidth: min(landscape ? 800 : 540, geo.size.width - 48))
                    .frame(height: min(landscape ? 352 : 472, geo.size.height - 24))
                    .padding(.horizontal, landscape ? 36 : 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.92)
                            .combined(with: .opacity)
                            .combined(with: .offset(y: 14)),
                        removal: .scale(scale: 0.96)
                            .combined(with: .opacity)
                            .combined(with: .offset(y: 8))))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // 遮罩铺满全屏，设置面板留在安全区内，不被灵动岛遮挡
    }

    private var backdrop: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
            LinearGradient(
                colors: [Color(red: 0.01, green: 0.10, blue: 0.12).opacity(0.55),
                         Color.black.opacity(0.42)],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { close() }
    }

    private func panel(landscape: Bool) -> some View {
        VStack(spacing: 10) {
            header

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    if landscape {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(spacing: 10) {
                                toggleRow("背景音乐", subtitle: "牌桌背景乐",
                                          icon: "music.note",
                                          value: bgmBinding)
                                toggleRow("显示帧率", subtitle: "左上角帧数",
                                          icon: "speedometer",
                                          value: $settings.fps)
                            }
                            VStack(spacing: 10) {
                                toggleRow("音效与人物语音", subtitle: "出牌与台词",
                                          icon: "speaker.wave.2.fill",
                                          value: $settings.sfx)
                                toggleRow("震动反馈", subtitle: "按钮触感",
                                          icon: "waveform.path",
                                          value: $settings.vib)
                            }
                        }
                    } else {
                        toggleRow("背景音乐", subtitle: "牌桌背景乐",
                                  icon: "music.note", value: bgmBinding)
                        toggleRow("音效与人物语音", subtitle: "出牌与台词",
                                  icon: "speaker.wave.2.fill", value: $settings.sfx)
                        toggleRow("显示帧率", subtitle: "左上角帧数",
                                  icon: "speedometer", value: $settings.fps)
                        toggleRow("震动反馈", subtitle: "按钮触感",
                                  icon: "waveform.path", value: $settings.vib)
                    }

                    sliderRow

                    Text("滑杆同时缩放出牌按钮排和四位玩家的倒计时闹钟，按钮排可拖动并记住位置。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.cream.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 8)
                }
                .padding(.vertical, 2)
            }

            closeButton
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .modifier(GlassPanel())
    }

    private var bgmBinding: Binding<Bool> {
        Binding(
            get: { settings.bgm },
            set: { newValue in
                settings.bgm = newValue
                SoundManager.shared.setBGM(newValue)
            })
    }

    private var header: some View {
        HStack(spacing: 12) {
            ornamentLine(flipped: true)
            Text("◆")
                .font(.system(size: 10))
                .foregroundStyle(Theme.gold)
            Text("设置")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(
                    LinearGradient(colors: [Theme.goldLight, Theme.gold],
                                   startPoint: .top, endPoint: .bottom))
                .shadow(color: Theme.gold.opacity(0.45), radius: 8)
            Text("◆")
                .font(.system(size: 10))
                .foregroundStyle(Theme.gold)
            ornamentLine(flipped: false)
        }
        .frame(height: 30)
    }

    private func ornamentLine(flipped: Bool) -> some View {
        LinearGradient(
            colors: flipped ? [Theme.gold.opacity(0), Theme.gold.opacity(0.8)]
                            : [Theme.gold.opacity(0.8), Theme.gold.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
            .frame(height: 1.5)
            .frame(maxWidth: .infinity)
    }

    private func toggleRow(_ title: String, subtitle: String, icon: String,
                           value: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.goldLight)
                .frame(width: 32, height: 32)
                .background(Theme.gold.opacity(0.16), in: Circle())
                .overlay(Circle().strokeBorder(Theme.gold.opacity(0.45), lineWidth: 1))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.cream.opacity(0.6))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Toggle(title, isOn: Binding(
                get: { value.wrappedValue },
                set: { newValue in
                    value.wrappedValue = newValue
                    SoundManager.shared.haptic()
                    SoundManager.shared.click()
                }))
                .labelsHidden()
                .tint(Theme.gold)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .modifier(GlassRow())
    }

    private var sliderRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.left.and.down.right.magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.goldLight)
                .frame(width: 32, height: 32)
                .background(Theme.gold.opacity(0.16), in: Circle())
                .overlay(Circle().strokeBorder(Theme.gold.opacity(0.45), lineWidth: 1))

            VStack(alignment: .leading, spacing: 1) {
                Text("出牌按钮与闹钟大小")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                Text("70% – 130%")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.cream.opacity(0.6))
            }
            .fixedSize(horizontal: true, vertical: false)

            Slider(value: $settings.scale, in: 70...130, step: 5)
                .tint(Theme.gold)

            Text("\(Int(settings.scale.rounded()))%")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.goldLight)
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .modifier(GlassRow(cornerRadius: 26))
    }

    @ViewBuilder
    private var closeButton: some View {
        if #available(iOS 26.0, *) {
            Button("关闭") { close() }
                .font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .buttonStyle(.glassProminent)
                .tint(Theme.gold)
                .foregroundStyle(Color(red: 0.25, green: 0.15, blue: 0.0))
        } else {
            Button("关闭") { close() }
                .font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(
                    LinearGradient(colors: [Theme.goldLight, Theme.gold],
                                   startPoint: .top, endPoint: .bottom),
                    in: Capsule())
                .foregroundStyle(Color(red: 0.25, green: 0.15, blue: 0.0))
        }
    }

    private func close() {
        SoundManager.shared.haptic()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            onClose()
        }
    }
}

/// 设置面板：深蓝金边液态玻璃，带内侧高光描边。
private struct GlassPanel: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color(red: 0.03, green: 0.12, blue: 0.23).opacity(0.62)),
                    in: .rect(cornerRadius: 30))
                .overlay(
                    RoundedRectangle(cornerRadius: 30)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(red: 1.0, green: 0.88, blue: 0.50).opacity(0.95),
                                         Color(red: 0.72, green: 0.50, blue: 0.12).opacity(0.65),
                                         Color(red: 1.0, green: 0.80, blue: 0.38).opacity(0.85)],
                                startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 28)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        .padding(2))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30))
                .background(Color(red: 0.03, green: 0.12, blue: 0.23).opacity(0.62),
                            in: RoundedRectangle(cornerRadius: 30))
                .overlay(
                    RoundedRectangle(cornerRadius: 30)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(red: 1.0, green: 0.88, blue: 0.50).opacity(0.95),
                                         Color(red: 0.72, green: 0.50, blue: 0.12).opacity(0.65)],
                                startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1.5))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
        }
    }
}

/// 每一行设置：可交互的玻璃胶囊，按压时有液态玻璃形变，带细金边。
private struct GlassRow: ViewModifier {
    var cornerRadius: CGFloat = 999
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(),
                             in: .rect(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color(red: 0.95, green: 0.75, blue: 0.35).opacity(0.35),
                                      lineWidth: 1))
        } else {
            content
                .background(.thinMaterial,
                            in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color(red: 0.95, green: 0.75, blue: 0.35).opacity(0.35),
                                      lineWidth: 1))
        }
    }
}
