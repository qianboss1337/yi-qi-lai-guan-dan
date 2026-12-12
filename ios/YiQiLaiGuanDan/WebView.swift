import SwiftUI
import WebKit

/// 游戏本体是打包进 App 的 index.html（离线运行）。
/// 按钮保持网页原有样式（右上角深蓝金边胶囊按钮排、底部
/// 托管/恢复/一键理）；只有「设置」被原生层接管：注入 JS
/// 拦截设置按钮点击，弹出原生液态玻璃设置页（SettingsView），
/// 开关/滑杆通过桥与网页设置双向同步。
///
/// 旋转闪屏（壳层修复）：横屏转回竖屏时，WKWebView 的 bounds
/// 先交换、网页再重排，中间会画出一帧半旋转/错尺寸的画面，
/// 网页层的淡化遮罩盖不住这一帧（它在网页内部，跟着一起被
/// 拉伸）。所以在壳层盖一层原生遮罩：设备方向一变（早于界面
/// 旋转）或容器 bounds 长宽比翻转时，遮罩立刻不透明盖满，
/// 等旋转动画 + 网页重排都结束后再平滑淡出。遮罩用与游戏
/// 一致的深蓝到墨绿渐变，WebView 本体也设深色不透明背景，
/// 旋转中露出的任何区域都不会白闪/黑闪。
struct GameWebView: UIViewRepresentable {
    let bridge: GameSettingsBridge

    func makeUIView(context: Context) -> RotationVeilContainerView {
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
        // 不透明 + 深色背景：旋转重排时 WebView 露出的区域与
        // 游戏背景同色，不出现白边/黑边闪烁。
        webView.isOpaque = true
        webView.backgroundColor = GamePalette.webBackground
        webView.scrollView.backgroundColor = GamePalette.webBackground
        if #available(iOS 15.0, *) {
            webView.underPageBackgroundColor = GamePalette.webBackground
        }
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        bridge.webView = webView

        let container = RotationVeilContainerView(webView: webView)
        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return container
    }

    func updateUIView(_ uiView: RotationVeilContainerView, context: Context) {}
}

/// 与游戏一致的深色配色（牌桌墨绿 / 首页深蓝黑）。
enum GamePalette {
    /// WKWebView 背景：牌桌深绿，旋转露边时与牌桌同色。
    static let webBackground = UIColor(red: 0.02, green: 0.23, blue: 0.20, alpha: 1)
    /// 旋转遮罩渐变：首页/旋转提示页的深蓝黑，底部带一点墨绿。
    static let veilTop = UIColor(red: 0.05, green: 0.09, blue: 0.20, alpha: 1)      // #0d1834
    static let veilMiddle = UIColor(red: 0.03, green: 0.07, blue: 0.15, alpha: 1)   // #071226
    static let veilBottom = UIColor(red: 0.01, green: 0.10, blue: 0.09, alpha: 1)   // 深墨绿
}

/// 承载 WKWebView 的容器，负责旋转遮罩。
/// - 设备方向通知（UIDevice.orientationDidChange）比界面旋转
///   动画更早到达，方向与当前 bounds 不一致时立刻盖遮罩；
/// - layoutSubviews 里再兜底检测 bounds 长宽比翻转（通知可能
///   被系统合并/延迟），翻转当帧盖上，不让错尺寸帧上屏；
/// - 遮罩保持到旋转 + 网页重排结束（网页层 veil 约 360ms，
///   这里留足余量）再淡出，期间新的翻转会重新计时。
final class RotationVeilContainerView: UIView {
    private let webView: WKWebView
    private let veil = UIView()
    private let veilGradient = CAGradientLayer()
    /// 上一次布局的长宽方向；nil 表示还没完成首次布局。
    private var lastIsPortrait: Bool?
    private var veilWorkItem: DispatchWorkItem?

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        backgroundColor = GamePalette.webBackground
        isOpaque = true

        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        veilGradient.colors = [
            GamePalette.veilTop.cgColor,
            GamePalette.veilMiddle.cgColor,
            GamePalette.veilBottom.cgColor,
        ]
        veilGradient.locations = [0, 0.5, 1]
        veilGradient.startPoint = CGPoint(x: 0.5, y: 0)
        veilGradient.endPoint = CGPoint(x: 0.5, y: 1)
        veil.layer.addSublayer(veilGradient)
        veil.isUserInteractionEnabled = false
        veil.alpha = 0
        veil.isHidden = true
        addSubview(veil)

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceOrientationChanged),
            name: UIDevice.orientationDidChangeNotification,
            object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        veilWorkItem?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        veil.frame = bounds
        veilGradient.frame = veil.bounds

        guard bounds.width > 0, bounds.height > 0 else { return }
        let isPortrait = bounds.height > bounds.width
        if let last = lastIsPortrait, last != isPortrait {
            // bounds 已翻转：这一帧还没上屏，立刻盖遮罩再让它画。
            raiseVeil()
        }
        lastIsPortrait = isPortrait
    }

    @objc private func deviceOrientationChanged() {
        // 只关心真正的横/竖变化；faceUp/faceDown/unknown 忽略。
        let orientation = UIDevice.current.orientation
        let deviceIsPortrait: Bool
        switch orientation {
        case .portrait, .portraitUpsideDown:
            deviceIsPortrait = true
        case .landscapeLeft, .landscapeRight:
            deviceIsPortrait = false
        default:
            return
        }
        // 设备方向与当前界面方向不一致，说明界面旋转即将发生，
        // 提前盖遮罩；一致则说明没在转（或已转完），不打扰。
        if let last = lastIsPortrait, last != deviceIsPortrait {
            raiseVeil()
        }
    }

    /// 立刻（无动画）盖上不透明遮罩，并安排在旋转与网页重排
    /// 都结束后再淡出。重复调用只重新计时，不叠加动画。
    private func raiseVeil() {
        veilWorkItem?.cancel()
        veil.layer.removeAllAnimations()
        veil.isHidden = false
        veil.alpha = 1
        bringSubviewToFront(veil)

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.32, delay: 0,
                           options: [.curveEaseOut, .beginFromCurrentState]) {
                self.veil.alpha = 0
            } completion: { _ in
                if self.veil.alpha == 0 { self.veil.isHidden = true }
            }
        }
        veilWorkItem = work
        // 系统旋转动画约 0.3s + 网页层 veil/重排约 0.36s，
        // 0.65s 后再淡出，确保露出的已是排好版的画面。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }
}
