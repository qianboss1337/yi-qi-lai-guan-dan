import SwiftUI

struct ContentView: View {
    @StateObject private var model = GameWebViewModel()
    @State private var menuOpen = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GameWebView(model: model)
                .ignoresSafeArea()
            nativeGlassMenu
                .padding(.top, 10)
                .padding(.trailing, 14)
        }
        .background(Color(red: 0.02, green: 0.23, blue: 0.20))
    }

    // MARK: - 原生 Liquid Glass 菜单（iOS 26 系统材质）
    @ViewBuilder
    private var nativeGlassMenu: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if menuOpen {
                        menuButton(icon: "house.fill", label: "首页") {
                            model.tapWebButton(ids: ["btnHome"])
                        }
                        menuButton(icon: "book.fill", label: "规则") {
                            model.tapWebButton(ids: ["btnRules", "btnHomeRules"])
                        }
                        menuButton(icon: "gearshape.fill", label: "设置") {
                            model.tapWebButton(ids: ["btnGameSettings", "btnHomeSettings"])
                        }
                        menuButton(icon: "person.crop.circle.badge.checkmark", label: "托管") {
                            model.tapWebButton(ids: ["btnTrustee2"])
                        }
                        menuButton(icon: "arrow.counterclockwise", label: "重开") {
                            model.tapWebButton(ids: ["btnRestart"])
                        }
                    }
                    Button {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                            menuOpen.toggle()
                        }
                        haptic()
                    } label: {
                        Image(systemName: menuOpen ? "xmark" : "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(menuOpen ? "收起菜单" : "打开菜单")
                }
            }
        } else {
            // iOS 26 以下回退：普通半透明按钮（无液态玻璃）
            HStack(spacing: 10) {
                if menuOpen {
                    fallbackButton("首页") { model.tapWebButton(ids: ["btnHome"]) }
                    fallbackButton("规则") { model.tapWebButton(ids: ["btnRules", "btnHomeRules"]) }
                    fallbackButton("设置") { model.tapWebButton(ids: ["btnGameSettings", "btnHomeSettings"]) }
                    fallbackButton("托管") { model.tapWebButton(ids: ["btnTrustee2"]) }
                    fallbackButton("重开") { model.tapWebButton(ids: ["btnRestart"]) }
                }
                fallbackButton(menuOpen ? "×" : "···") {
                    withAnimation { menuOpen.toggle() }
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private func menuButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            haptic()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                menuOpen = false
            }
        } label: {
            Label(label, systemImage: icon)
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 6)
                .frame(height: 44)
        }
        .buttonStyle(.glass)
    }

    private func fallbackButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title) {
            action()
            haptic()
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    private func haptic() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
