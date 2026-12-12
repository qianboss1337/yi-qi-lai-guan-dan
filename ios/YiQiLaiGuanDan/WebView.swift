import SwiftUI
import WebKit

/// 游戏本体是打包进 App 的 index.html（离线运行）。
/// 原生层通过 evaluateJavaScript 点击网页里已有的按钮，
/// 并注入一段 CSS 隐藏网页右上角按钮排和底部托管按钮，
/// 改由原生 Liquid Glass 菜单承担这些入口，避免重复。
final class GameWebViewModel: ObservableObject {
    weak var webView: WKWebView?

    func tapWebButton(ids: [String]) {
        let list = ids.map { "'\($0)'" }.joined(separator: ",")
        let js = """
        (function(){
          var ids=[\(list)];
          for (var i=0;i<ids.length;i++){
            var el=document.getElementById(ids[i]);
            if(el && el.offsetParent!==null){ el.click(); return ids[i]; }
          }
          return '';
        })()
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }
}

struct GameWebView: UIViewRepresentable {
    @ObservedObject var model: GameWebViewModel

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        // 隐藏网页自带的右上角系统按钮排与底部托管按钮（原生玻璃菜单替代）
        let hideCSS = """
        var s=document.createElement('style');
        s.textContent='.sys-btns{display:none!important}#btnTrustee2{display:none!important}';
        document.head.appendChild(s);
        """
        let script = WKUserScript(source: hideCSS,
                                  injectionTime: .atDocumentEnd,
                                  forMainFrameOnly: true)
        config.userContentController.addUserScript(script)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.02, green: 0.23, blue: 0.20, alpha: 1)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        model.webView = webView

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
