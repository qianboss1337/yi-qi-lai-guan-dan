import SwiftUI
import WebKit

/// 游戏本体是打包进 App 的 index.html（离线运行）。
/// 按钮全部使用网页原有样式（右上角深蓝金边胶囊按钮排、
/// 底部托管/恢复/一键理），液态玻璃仅在网页设置弹窗内启用，
/// 原生层不做任何覆盖或隐藏。
struct GameWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.02, green: 0.23, blue: 0.20, alpha: 1)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
