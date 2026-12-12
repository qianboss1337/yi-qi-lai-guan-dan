import SwiftUI
import UIKit

/// 动态方向锁定：
/// - 启动时允许竖屏 + 左右横屏（竖屏首次打开播启动动画 + 旋转提示）；
/// - 一旦转到横屏进入游戏，立即锁定左右横屏，之后旋转手机
///   不再切回竖屏（首页/对局/设置/规则/结算全程横屏，
///   切后台回来仍锁定；杀掉 App 重开则重新走首次流程）。
/// Info.plist 的 UISupportedInterfaceOrientations 保留竖屏+左右横屏，
/// 实际允许方向由这里的动态 mask 决定。
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// 当前允许的方向。锁定前竖屏+横屏，锁定后仅左右横屏。
    /// 静态存储：进程存活期间保持，杀掉 App 后重置为初始值。
    static var orientationLock: UIInterfaceOrientationMask = [.portrait, .landscape]

    private(set) static var isLandscapeLocked = false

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

    /// 转到横屏后调用：锁定横屏并通知系统刷新支持方向。
    /// 左右横屏都允许，灵动岛在左或右都能玩。
    static func lockLandscape() {
        guard !isLandscapeLocked else { return }
        isLandscapeLocked = true
        orientationLock = .landscape
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows {
                    window.rootViewController?
                        .setNeedsUpdateOfSupportedInterfaceOrientations()
                }
                // iOS 16+：请求系统按新方向约束更新窗口几何，
                // 当前已是横屏时为无变化确认，不闪屏不变形。
                if #available(iOS 16.0, *) {
                    windowScene.requestGeometryUpdate(
                        .iOS(interfaceOrientations: .landscape)) { _ in }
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
