import SwiftUI
import UIKit

/// 动态方向锁定（v2.0.16 按 Hayden 要求调整启动流程）：
/// - 启动动画期间锁定竖屏：即使横屏打开、或动画期间转手机，
///   界面都保持竖屏把动画完整播完（点按跳过则跳过后解锁）；
/// - 动画播完/跳过后解除竖屏锁定，显示旋转提示；
/// - 一旦转到横屏进入游戏，立即锁定左右横屏，之后旋转手机
///   不再切回竖屏（首页/对局/设置/规则/结算全程横屏，
///   切后台回来仍锁定；杀掉 App 重开则重新走首次流程）。
/// Info.plist 的 UISupportedInterfaceOrientations 保留竖屏+左右横屏，
/// 实际允许方向由这里的动态 mask 决定。
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// 当前允许的方向。启动动画期间仅竖屏，动画结束后竖屏+横屏，
    /// 转横屏进入游戏后仅左右横屏。
    /// 静态存储：进程存活期间保持，杀掉 App 后重置为初始值。
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    private(set) static var isLandscapeLocked = false
    /// 启动动画是否已播完/跳过（解锁竖屏的开关，只解锁一次）。
    private(set) static var isLaunchFinished = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions:
                        [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // 需要读物理设备方向：动画播完时若手机已横着，
        // 直接请求横屏进首页，不卡在旋转提示页。
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        AppDelegate.paintWindowBackgrounds()
        return true
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask {
        AppDelegate.orientationLock
    }

    /// 窗口底色统一游戏深蓝（v2.0.15 修横屏闪白边）：旋转过渡时
    /// 系统会露出 UIWindow/根视图底色，默认白色就会在四周闪出
    /// 白/灰边框。窗口与根视图都涂深蓝，旋转全程无白闪。
    static func paintWindowBackgrounds() {
        let navy = UIColor(red: 0.02, green: 0.05, blue: 0.12, alpha: 1)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.backgroundColor = navy
                window.rootViewController?.view.backgroundColor = navy
            }
        }
    }

    /// 启动动画播完/点按跳过时调用：解除竖屏锁定。
    /// - 手机还竖着：允许竖屏+横屏，露出旋转提示，等用户转横屏；
    /// - 手机已横着（横屏打开、或动画期间已转横）：直接请求
    ///   横屏并锁定横屏进首页，不卡在旋转提示页。
    static func finishLaunch() {
        guard !isLaunchFinished else { return }
        isLaunchFinished = true
        paintWindowBackgrounds()
        if UIDevice.current.orientation.isLandscape {
            lockLandscape()
        } else {
            orientationLock = [.portrait, .landscape]
            notifyOrientationChange(requesting: nil)
        }
    }

    /// 转到横屏后调用：锁定横屏并通知系统刷新支持方向。
    /// 左右横屏都允许，灵动岛在左或右都能玩。
    /// 启动动画未播完时不生效（动画期间保持竖屏锁定）。
    static func lockLandscape() {
        guard isLaunchFinished, !isLandscapeLocked else { return }
        isLandscapeLocked = true
        orientationLock = .landscape
        notifyOrientationChange(requesting: .landscape)
    }

    /// 通知系统按新 mask 刷新支持方向；requesting 非 nil 时
    /// 额外请求窗口几何转到该方向（iOS 16+）。
    /// 延到下一轮 runloop 执行，避免与启动动画淡出同一帧
    /// 抢方向过渡；窗口底色已涂深蓝，旋转不闪白边。
    private static func notifyOrientationChange(
        requesting orientations: UIInterfaceOrientationMask?) {
        DispatchQueue.main.async {
            paintWindowBackgrounds()
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows {
                    window.rootViewController?
                        .setNeedsUpdateOfSupportedInterfaceOrientations()
                }
                if let orientations, #available(iOS 16.0, *) {
                    windowScene.requestGeometryUpdate(
                        .iOS(interfaceOrientations: orientations)) { _ in }
                }
            }
        }
    }
}

@main
struct YiQiLaiGuanDanNativeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var vm = GameViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(vm: vm)
                .onAppear {
                    AppDelegate.paintWindowBackgrounds()
                    SoundManager.shared.settings = vm.settings
                    SoundManager.shared.setBGM(vm.settings.bgm)
                    // 预热发牌音效播放器池，避免发牌时主线程新建播放器掉帧
                    SoundManager.shared.prepareDealSounds()
                    // 后台预渲染全部牌面图 + 预加载语音数据（v2.0.11）：
                    // 第一局发牌/首句语音不再在主线程现渲染/现解析
                    CardImageCache.prewarm()
                    SoundManager.shared.preloadVoiceData()
                }
        }
    }
}
