import SwiftUI

/// 原生液态玻璃设置页（iOS 26 Liquid Glass，低版本回退毛玻璃）。
/// 开关是系统原生 Toggle，iOS 26 上滑块自带液态玻璃按压变形；
/// 面板与每一行用 glassEffect，关闭按钮用 .glassProminent。
/// 横屏双列紧凑排版，标题/关闭按钮固定，中间可滚动，绝不溢出屏幕。
struct NativeSettingsView: View {
    @ObservedObject var bridge: GameSettingsBridge

    private let gold = Color(red: 0.98, green: 0.72, blue: 0.18)
    private let goldLight = Color(red: 1.0, green: 0.87, blue: 0.48)
    private let cream = Color(red: 1.0, green: 0.97, blue: 0.90)

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                // 遮罩与面板动画分离：遮罩只做透明度过渡且铺满全屏
                // （含安全区），绝不参与缩放——旧版整个设置层一起
                // scale，黑色遮罩边缘收缩露边，就是用户看到的黑边。
                backdrop
                    .transition(.opacity)

                panel(landscape: landscape)
                    .frame(maxWidth: landscape ? 800 : 540)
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
        .ignoresSafeArea()
    }

    /// 全屏半透明暗化 + 毛玻璃模糊，游戏画面透出，不再是死黑底。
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
                                toggleRow("背景音乐", subtitle: "牌桌背景乐", icon: "music.note",
                                          key: "bgm", value: $bridge.bgm)
                                toggleRow("显示帧率", subtitle: "左上角帧数", icon: "speedometer",
                                          key: "fps", value: $bridge.fps)
                            }
                            VStack(spacing: 10) {
                                toggleRow("音效与人物语音", subtitle: "出牌与台词", icon: "speaker.wave.2.fill",
                                          key: "sfx", value: $bridge.sfx)
                                toggleRow("震动反馈", subtitle: "按钮触感", icon: "waveform.path",
                                          key: "vib", value: $bridge.vib)
                            }
                        }
                    } else {
                        toggleRow("背景音乐", subtitle: "牌桌背景乐", icon: "music.note",
                                  key: "bgm", value: $bridge.bgm)
                        toggleRow("音效与人物语音", subtitle: "出牌与台词", icon: "speaker.wave.2.fill",
                                  key: "sfx", value: $bridge.sfx)
                        toggleRow("显示帧率", subtitle: "左上角帧数", icon: "speedometer",
                                  key: "fps", value: $bridge.fps)
                        toggleRow("震动反馈", subtitle: "按钮触感", icon: "waveform.path",
                                  key: "vib", value: $bridge.vib)
                    }

                    sliderRow

                    Text("滑杆同时缩放出牌按钮排和四位玩家的倒计时闹钟，按钮排可拖动并记住位置。")
                        .font(.system(size: 12))
                        .foregroundStyle(cream.opacity(0.65))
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

    private var header: some View {
        HStack(spacing: 12) {
            ornamentLine(flipped: true)
            Text("◆")
                .font(.system(size: 10))
                .foregroundStyle(gold)
            Text("设置")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(
                    LinearGradient(colors: [goldLight, gold],
                                   startPoint: .top, endPoint: .bottom))
                .shadow(color: gold.opacity(0.45), radius: 8)
            Text("◆")
                .font(.system(size: 10))
                .foregroundStyle(gold)
            ornamentLine(flipped: false)
        }
        .frame(height: 30)
    }

    private func ornamentLine(flipped: Bool) -> some View {
        LinearGradient(
            colors: flipped ? [gold.opacity(0), gold.opacity(0.8)]
                            : [gold.opacity(0.8), gold.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
            .frame(height: 1.5)
            .frame(maxWidth: .infinity)
    }

    private func toggleRow(_ title: String, subtitle: String, icon: String,
                           key: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(goldLight)
                .frame(width: 32, height: 32)
                .background(gold.opacity(0.16), in: Circle())
                .overlay(Circle().strokeBorder(gold.opacity(0.45), lineWidth: 1))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cream)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(cream.opacity(0.6))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Toggle(title, isOn: Binding(
                get: { value.wrappedValue },
                set: { newValue in
                    value.wrappedValue = newValue
                    bridge.apply(key, newValue)
                    bridge.haptic()
                }))
                .labelsHidden()
                .tint(gold)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .modifier(GlassRow())
    }

    private var sliderRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.left.and.down.right.magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(goldLight)
                .frame(width: 32, height: 32)
                .background(gold.opacity(0.16), in: Circle())
                .overlay(Circle().strokeBorder(gold.opacity(0.45), lineWidth: 1))

            VStack(alignment: .leading, spacing: 1) {
                Text("出牌按钮与闹钟大小")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cream)
                    .lineLimit(1)
                Text("70% – 130%")
                    .font(.system(size: 11))
                    .foregroundStyle(cream.opacity(0.6))
            }
            .fixedSize(horizontal: true, vertical: false)

            Slider(value: scaleBinding, in: 70...130, step: 5)
                .tint(gold)

            Text("\(Int(bridge.scale.rounded()))%")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(goldLight)
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .modifier(GlassRow(cornerRadius: 26))
    }

    private var scaleBinding: Binding<Double> {
        Binding(
            get: { bridge.scale },
            set: { newValue in
                bridge.scale = newValue
                bridge.applyScale(newValue)
            })
    }

    @ViewBuilder
    private var closeButton: some View {
        if #available(iOS 26.0, *) {
            Button("关闭") { close() }
                .font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .buttonStyle(.glassProminent)
                .tint(gold)
                .foregroundStyle(Color(red: 0.25, green: 0.15, blue: 0.0))
        } else {
            Button("关闭") { close() }
                .font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(
                    LinearGradient(colors: [goldLight, gold],
                                   startPoint: .top, endPoint: .bottom),
                    in: Capsule())
                .foregroundStyle(Color(red: 0.25, green: 0.15, blue: 0.0))
        }
    }

    private func close() {
        bridge.haptic()
        // 关闭比打开稍快、少回弹，干脆利落；遮罩淡出与面板
        // 缩小下沉同步进行。
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            bridge.presented = false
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
