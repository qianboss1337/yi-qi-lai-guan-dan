import SwiftUI

struct ContentView: View {
    @StateObject private var bridge = GameSettingsBridge()

    var body: some View {
        ZStack {
            GameWebView(bridge: bridge)

            if bridge.presented {
                NativeSettingsView(bridge: bridge)
                    .zIndex(1)
            }
        }
        // 整层铺满物理屏幕（含刘海/灵动岛区域），设置遮罩才不会被
        // 安全区裁出黑边。进出动画由 SettingsView 内部的
        // backdrop/panel 分离 transition + bridge 的 withAnimation 驱动，
        // 这里不再叠加 .animation，避免双重动画打架。
        .ignoresSafeArea()
        // 与旋转遮罩/WebView 同为游戏深色，旋转露边不闪色。
        .background(Color(red: 0.03, green: 0.07, blue: 0.15))
    }
}
