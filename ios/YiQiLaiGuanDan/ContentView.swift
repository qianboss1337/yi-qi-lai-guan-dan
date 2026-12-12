import SwiftUI

struct ContentView: View {
    @StateObject private var bridge = GameSettingsBridge()

    var body: some View {
        ZStack {
            GameWebView(bridge: bridge)
                .ignoresSafeArea()

            if bridge.presented {
                NativeSettingsView(bridge: bridge)
                    .zIndex(1)
            }
        }
        .background(Color(red: 0.02, green: 0.23, blue: 0.20))
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: bridge.presented)
    }
}
