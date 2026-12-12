import SwiftUI
import WebKit

/// 游戏本体是打包进 App 的 index.html（离线运行）。
/// 按钮保持网页原有样式（右上角深蓝金边胶囊按钮排、底部
/// 托管/恢复/一键理）；只有「设置」被原生层接管：注入 JS
/// 拦截设置按钮点击，弹出原生液态玻璃设置页（SettingsView），
/// 开关/滑杆通过桥与网页设置双向同步。
struct GameWebView: UIViewRepresentable {
    let bridge: GameSettingsBridge

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        let contentController = WKUserContentController()
        contentController.add(bridge, name: GameSettingsBridge.handlerName)
        contentController.addUserScript(WKUserScript(
            source: GameSettingsBridge.hookScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true))
        config.userContentController = contentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.02, green: 0.23, blue: 0.20, alpha: 1)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        bridge.webView = webView

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
