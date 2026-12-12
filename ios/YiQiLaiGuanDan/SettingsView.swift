import SwiftUI

/// 原生液态玻璃设置页（iOS 26 Liquid Glass，低版本回退毛玻璃）。
/// 开关是系统原生 Toggle，iOS 26 上滑块自带液态玻璃按压变形；
/// 面板与每一行用 glassEffect，关闭按钮用 .glassProminent。
struct NativeSettingsView: View {
    @ObservedObject var bridge: GameSettingsBridge

    private let gold = Color(red: 0.98, green: 0.72, blue: 0.18)
    private let cream = Color(red: 1.0, green: 0.97, blue: 0.90)

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { close() }

            panel
                .frame(maxWidth: 560)
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
    }

    private var panel: some View {
        VStack(spacing: 14) {
            Text("设置")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(gold)
                .padding(.top, 4)

            toggleRow("背景音乐", key: "bgm", value: $bridge.bgm)
            toggleRow("音效与人物语音", key: "sfx", value: $bridge.sfx)
            toggleRow("显示帧率", key: "fps", value: $bridge.fps)
            toggleRow("震动反馈", key: "vib", value: $bridge.vib)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("出牌按钮与闹钟大小")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(cream)
                    Spacer()
                    Text("\(Int(bridge.scale.rounded()))%")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(gold)
                        .monospacedDigit()
                }
                Slider(value: scaleBinding, in: 70...130, step: 5)
                    .tint(gold)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .modifier(GlassRow(cornerRadius: 24))

            Text("滑杆同时缩放出牌按钮排和四位玩家的倒计时闹钟。出牌按钮排在牌桌上按住空白处或闹钟可以拖到任意位置，松手就会记住。")
                .font(.system(size: 13))
                .foregroundStyle(cream.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)

            closeButton
        }
        .padding(22)
        .modifier(GlassPanel())
    }

    private func toggleRow(_ title: String, key: String, value: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(cream)
            Spacer()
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
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .modifier(GlassRow())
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
                .font(.system(size: 18, weight: .bold))
                .padding(.horizontal, 26)
                .padding(.vertical, 4)
                .buttonStyle(.glassProminent)
                .tint(gold)
                .foregroundStyle(Color(red: 0.25, green: 0.15, blue: 0.0))
        } else {
            Button("关闭") { close() }
                .font(.system(size: 18, weight: .bold))
                .padding(.horizontal, 44)
                .padding(.vertical, 10)
                .background(gold, in: Capsule())
                .foregroundStyle(Color(red: 0.25, green: 0.15, blue: 0.0))
        }
    }

    private func close() {
        bridge.haptic()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            bridge.presented = false
        }
    }
}

/// 设置面板：深蓝金边液态玻璃。
private struct GlassPanel: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color(red: 0.04, green: 0.14, blue: 0.24).opacity(0.55)),
                    in: .rect(cornerRadius: 32))
                .overlay(
                    RoundedRectangle(cornerRadius: 32)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(red: 1.0, green: 0.85, blue: 0.45).opacity(0.9),
                                         Color(red: 0.72, green: 0.50, blue: 0.12).opacity(0.7)],
                                startPoint: .top, endPoint: .bottom),
                            lineWidth: 1.5))
                .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32))
                .background(Color(red: 0.04, green: 0.14, blue: 0.24).opacity(0.55),
                            in: RoundedRectangle(cornerRadius: 32))
                .overlay(
                    RoundedRectangle(cornerRadius: 32)
                        .strokeBorder(Color(red: 0.85, green: 0.65, blue: 0.25).opacity(0.8),
                                      lineWidth: 1.5))
                .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
        }
    }
}

/// 每一行设置：可交互的玻璃胶囊，按压时有液态玻璃形变。
private struct GlassRow: ViewModifier {
    var cornerRadius: CGFloat = 999
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(),
                                in: .rect(cornerRadius: cornerRadius))
        } else {
            content.background(.thinMaterial,
                               in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}
