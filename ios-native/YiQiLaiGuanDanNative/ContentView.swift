import SwiftUI
import QuartzCore
import UIKit
import Network
import CoreTelephony

/// 根视图：旋转提示（首次竖屏显示，见过横屏即永久退休）→ 首页/牌桌，
/// 规则与设置以覆盖层弹出；左上角可选帧率显示。
struct ContentView: View {
    @ObservedObject var vm: GameViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var lan: LanManager

    @State private var seenLandscape = false
    @State private var showLaunch = true
    // 启动兜底定时器是否已排（v2.1.7 修偶发黑屏，只排一次）
    @State private var launchWatchdogScheduled = false
    @State private var showRules = false
    @State private var showSettings = false
    // 更新公告（v2.1.4）：首次进入首页横屏页弹出，
    // 同一版本只弹一次（记住已看版本），新版本再弹
    @AppStorage("announcement.seenVersion")
    private var seenAnnouncementVersion = ""
    @State private var showAnnouncement = false
    // 更新日志（v2.1.5）：首页右上角常驻按钮手动打开，
    // 与首次自动弹公告互不影响
    @State private var showChangelog = false

    init(vm: GameViewModel) {
        _vm = ObservedObject(wrappedValue: vm)
        _settings = ObservedObject(wrappedValue: vm.settings)
        _lan = ObservedObject(wrappedValue: vm.lan)
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                // 根底色铺满物理屏幕：旋转过渡露出边缘也是深蓝，
                // 不闪白边（v2.0.15）
                Theme.navyDeep.ignoresSafeArea()
                // v2.1.6：竖屏绝不渲染横屏布局（另一台设备首页
                // 被裁切的根源之一）。启动动画后只要还是竖屏，
                // 只显示旋转提示；首页/牌桌/设置/规则/联机面板
                // 全部等转到横屏才出现。
                if landscape || showLaunch {
                if vm.screen == .home {
                    HomeView(vm: vm,
                             onRules: { showRules = true },
                             onSettings: { showSettings = true },
                             onChangelog: { showChangelog = true })
                        .scaleEffect(showLaunch ? 0.985 : 1.0)
                } else {
                    TableView(vm: vm, settings: settings,
                              onRules: { showRules = true },
                              onSettings: { showSettings = true })
                }

                // 左上角自定义状态栏（v2.1.4 Hayden 按参考图
                // 要求）：系统状态栏已隐藏，牌桌/首页左上角
                // 显示时间+网络+电量。位置在级牌框/播报栏
                // （中心 y≈62、顶边约 36）上方，不重叠；
                // 帧率标签排在状态栏右侧同一行。
                // 独立子视图持有各自状态，更新不波及牌桌。
                VStack {
                    HStack(spacing: 8) {
                        StatusBarView()
                        if settings.fps {
                            FPSLabelView()
                        }
                        Spacer()
                    }
                    .padding(.leading, 12)
                    .padding(.top, 6)
                    Spacer()
                }
                .allowsHitTesting(false)

                if showRules {
                    RulesView(onClose: { showRules = false })
                        .transition(.opacity)
                        .zIndex(10)
                }
                if showSettings {
                    SettingsView(settings: settings,
                                 onClose: { showSettings = false })
                        .zIndex(11)
                }
                if lan.showLobby {
                    LanLobbyView(vm: vm)
                        .transition(.opacity)
                        .zIndex(15)
                }

                if showAnnouncement {
                    AnnouncementView(
                        announcement: Announcement.current,
                        size: geo.size) {
                        seenAnnouncementVersion =
                            Announcement.current.version
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showAnnouncement = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(18)
                }

                if showChangelog {
                    ChangelogView(size: geo.size) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showChangelog = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(19)
                }

                }
                // 旋转提示（v2.1.7 修偶发黑屏）：只要竖屏就
                // 常驻渲染，启动动画期间被最上层动画盖住，
                // 动画淡出时它早已在层级里且完全不透明。
                // 旧写法等动画播完才在淡出同一动画事务里
                // 临时插入并带 .transition(.opacity)，插入
                // 过渡若被方向解锁/几何变化打断会卡在透明，
                // 屏幕只剩深蓝底色、看起来像黑屏。identity
                // 过渡+显式 opacity 保证竖屏任何状态下至少
                // 有完整提示页；方向锁定失效/被系统方向锁
                // 挡住时也不会露出裁切的横屏布局。
                if !landscape {
                    RotateHintView()
                        .opacity(1)
                        .transition(.identity)
                        .zIndex(20)
                }

                // 启动动画最上层：动画期间锁竖屏（AppDelegate 初始
                // mask 仅竖屏），播完/点按跳过后才解除竖屏锁定，
                // 淡出+轻微放大露出旋转提示或横屏首页
                if showLaunch {
                    LaunchView {
                        finishLaunchTransition()
                    }
                    .transition(.opacity
                        .combined(with: .scale(scale: 1.05)))
                    .zIndex(30)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                // 兜底定时器（v2.1.7）：不依赖 LaunchView
                // 自己的回调，动画时长+0.5s 后无论回调是否
                // 触发都强制结束启动阶段
                scheduleLaunchWatchdog()
                // 启动动画期间锁竖屏，横屏打开也先以竖屏播动画，
                // 播完由 finishLaunch 直接请求横屏进首页
                if landscape && !showLaunch {
                    seenLandscape = true
                    AppDelegate.lockLandscape()
                }
                maybeShowAnnouncement(landscape: landscape)
            }
            .onChange(of: landscape) { _, isLandscape in
                AppDelegate.paintWindowBackgrounds()
                if isLandscape && !showLaunch {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        seenLandscape = true
                    }
                    // 首次转到横屏进入游戏后锁定横屏（左右都可），
                    // 旋转提示随之永久退休，不再触发
                    AppDelegate.lockLandscape()
                }
                maybeShowAnnouncement(landscape: isLandscape)
            }
            .onChange(of: showLaunch) { _, launching in
                if !launching {
                    maybeShowAnnouncement(landscape: landscape)
                }
            }
            .onChange(of: vm.screen) { _, _ in
                maybeShowAnnouncement(landscape: landscape)
            }
        }
        // 内容层尊重安全区（横屏灵动岛/Home 指示条不遮挡），
        // 只有各页背景层 ignoresSafeArea 铺满全屏。
        .statusBarHidden(true)
    }

    /// 启动动画结束的唯一出口（v2.1.7 修偶发黑屏）：
    /// 正常播完、点按跳过、兜底定时器三条路径都走这里，
    /// guard 保证只切换一次，后到的调用直接忽略。
    /// 竖屏时旋转提示早已常驻在动画层下（见 body），
    /// 淡出即露出完整提示页；横屏/动画中已转横时
    /// finishLaunch 直接锁横屏请求进首页。
    private func finishLaunchTransition() {
        guard showLaunch else { return }
        AppDelegate.finishLaunch()
        withAnimation(.easeInOut(duration: 0.55)) {
            showLaunch = false
        }
        // 淡出结束后复核一次方向：finishLaunch 的方向
        // 通知若与淡出/几何变化竞态丢失，这里按当前
        // 物理方向再通知一次（竖屏露出提示、横屏补锁
        // 横屏），避免卡在方向未切换的空白状态。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            AppDelegate.reassertOrientationAfterLaunch()
        }
    }

    /// 启动兜底定时器（v2.1.7 修偶发黑屏）：由父视图
    /// 用 DispatchQueue 排，不绑 LaunchView 的 .task
    /// 生命周期——动画完成回调丢失/任务被取消/视图
    /// 重建时，动画时长+0.5s 后仍强制进入旋转提示
    /// 或横屏首页。只排一次，正常播完/点按跳过后
    /// 定时器到点会被 finishLaunchTransition 的
    /// guard 忽略。
    private func scheduleLaunchWatchdog() {
        guard !launchWatchdogScheduled else { return }
        launchWatchdogScheduled = true
        DispatchQueue.main.asyncAfter(
            deadline: .now() + LaunchView.duration + 0.5) {
            finishLaunchTransition()
        }
    }

    /// 更新公告触发（v2.1.4）：启动动画播完、横屏、停在
    /// 首页且本版本没看过时，稍等首页稳定后弹出；规则/
    /// 设置/联机大厅开着时不抢弹（关掉回首页再检查）。
    private func maybeShowAnnouncement(landscape: Bool) {
        guard !showLaunch, landscape, vm.screen == .home,
              !showAnnouncement, !showChangelog, !showRules,
              !showSettings, !lan.showLobby,
              seenAnnouncementVersion != Announcement.current.version
        else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            guard !showLaunch, vm.screen == .home,
                  !showChangelog, !showRules, !showSettings,
                  !lan.showLobby,
                  seenAnnouncementVersion
                    != Announcement.current.version else { return }
            showAnnouncement = true
        }
    }
}

/// 竖屏旋转提示页：只要竖屏就完整显示（启动动画期间
/// 常驻在动画层下预渲染，v2.1.7 修偶发黑屏），转到
/// 横屏后消失；横屏锁定后正常不会再转回竖屏。
private struct RotateHintView: View {
    @State private var tilted = false

    var body: some View {
        ZStack {
            Theme.tableGradient.ignoresSafeArea()
            VStack(spacing: 26) {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 84, weight: .light))
                    .foregroundStyle(Theme.goldGradient)
                    // 往左旋转（逆时针，负角度）示意转横屏（Hayden 要求）
                    .rotationEffect(.degrees(tilted ? -90 : 0))
                    .shadow(color: Theme.gold.opacity(0.45), radius: 14)
                VStack(spacing: 8) {
                    Text("请旋转手机横屏游玩")
                        .font(.system(size: 26, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.goldGradient)
                    Text("一起来掼蛋 · 横屏牌桌更宽敞")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.cream.opacity(0.8))
                    Text("若旋转手机没反应，请从屏幕右上角下滑打开控制中心，关闭「方向锁定」后再旋转")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.goldLight.opacity(0.95))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    // 占位行保持原副标题样式结构
                    Text("")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.cream.opacity(0.8))
                }
            }
            .padding(36)
            .background(Theme.navy.opacity(0.85), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Theme.goldBorder, lineWidth: 1.6))
            .padding(.horizontal, 36)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                tilted = true
            }
        }
    }
}

/// 左上角帧率标签（独立持有 FPSMeter，更新不波及牌桌）。
private struct FPSLabelView: View {
    @ObservedObject private var meter = FPSMeter.shared

    var body: some View {
        Text("\(meter.fps) FPS")
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(Theme.goldLight)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.45), in: Capsule())
            .onAppear { meter.setEnabled(true) }
            .onDisappear { meter.setEnabled(false) }
    }
}

/// 左上角自定义状态栏（v2.1.4）：时间 HH:mm（每分钟更新）、
/// 网络类型（WiFi/5G/4G/3G/2G/无网络，NWPathMonitor 判断
/// 接口、蜂窝制式读 CoreTelephony 真实值；信号格数 iOS
/// 不开放真实值，只用满格图标示意不造假格数）、电池电量
/// 百分比+图标（UIDevice batteryLevel，充电显示闪电）。
/// 小字半透明底胶囊，不拦截触摸；独立模型低频更新，
/// 不触发牌桌重排。
private struct StatusBarView: View {
    @StateObject private var model = StatusBarModel()

    var body: some View {
        HStack(spacing: 7) {
            Text(model.timeText)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 3) {
                Image(systemName: model.networkIcon)
                    .font(.system(size: 11, weight: .bold))
                Text(model.networkText)
                    .font(.system(size: 11.5, weight: .bold,
                                  design: .rounded))
            }
            HStack(spacing: 3) {
                if let percent = model.batteryPercent {
                    Text("\(percent)%")
                        .font(.system(size: 11.5, weight: .bold,
                                      design: .rounded))
                        .monospacedDigit()
                }
                batteryIcon
            }
        }
        .foregroundStyle(Theme.cream.opacity(0.95))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.45), in: Capsule())
        .overlay(Capsule().strokeBorder(
            Theme.gold.opacity(0.35), lineWidth: 1))
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    /// 自绘电池图标：外框+按电量填充+正极小凸起，
    /// 充电时叠闪电；电量未知（模拟器）只显示外框。
    private var batteryIcon: some View {
        let level = model.batteryPercent.map { Double($0) / 100 } ?? 0
        let low = (model.batteryPercent ?? 100) <= 20
            && !model.charging
        return HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5)
                    .strokeBorder(Theme.cream.opacity(0.8),
                                  lineWidth: 1)
                    .frame(width: 24, height: 12)
                RoundedRectangle(cornerRadius: 2)
                    .fill(low ? Color.red
                              : Color(red: 0.35, green: 0.85,
                                      blue: 0.45))
                    .frame(width: max(0, 20 * level), height: 8)
                    .padding(.leading, 2)
                if model.charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .black))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6),
                                radius: 1)
                        .frame(width: 24)
                }
            }
            RoundedRectangle(cornerRadius: 1)
                .fill(Theme.cream.opacity(0.8))
                .frame(width: 2, height: 5)
        }
    }
}

private final class StatusBarModel: ObservableObject {
    @Published var timeText = "--:--"
    @Published var batteryPercent: Int? = nil
    @Published var charging = false
    @Published var networkText = "…"
    @Published var networkIcon = "wifi"

    private var timer: Timer?
    private var monitor: NWPathMonitor?
    private var observers: [NSObjectProtocol] = []
    private let telephony = CTTelephonyNetworkInfo()

    func start() {
        guard timer == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshTime()
        refreshBattery()
        // 10 秒检查一次，分钟变化才发布（显示每分钟更新）
        timer = Timer.scheduledTimer(withTimeInterval: 10,
                                     repeats: true) { [weak self] _ in
            self?.refreshTime()
            self?.refreshBattery()
        }
        let center = NotificationCenter.default
        for name in [UIDevice.batteryLevelDidChangeNotification,
                     UIDevice.batteryStateDidChangeNotification] {
            observers.append(center.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in self?.refreshBattery() })
        }
        let pathMonitor = NWPathMonitor()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.refreshNetwork(path) }
        }
        pathMonitor.start(queue: DispatchQueue(
            label: "statusbar.network"))
        monitor = pathMonitor
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        monitor?.cancel()
        monitor = nil
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
        }
        observers = []
    }

    private func refreshTime() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let text = formatter.string(from: Date())
        if text != timeText { timeText = text }
    }

    private func refreshBattery() {
        let level = UIDevice.current.batteryLevel
        let percent = level >= 0
            ? min(100, max(0, Int((level * 100).rounded()))) : nil
        if percent != batteryPercent { batteryPercent = percent }
        let state = UIDevice.current.batteryState
        let isCharging = state == .charging || state == .full
        if isCharging != charging { charging = isCharging }
    }

    private func refreshNetwork(_ path: NWPath) {
        let text: String
        let icon: String
        if path.status != .satisfied {
            text = "无网络"
            icon = "wifi.slash"
        } else if path.usesInterfaceType(.wifi) {
            text = "WiFi"
            icon = "wifi"
        } else if path.usesInterfaceType(.wiredEthernet) {
            text = "有线"
            icon = "cable.connector"
        } else if path.usesInterfaceType(.cellular) {
            text = cellularGeneration()
            icon = "cellularbars"
        } else {
            text = "已连接"
            icon = "antenna.radiowaves.left.and.right"
        }
        if text != networkText { networkText = text }
        if icon != networkIcon { networkIcon = icon }
    }

    /// 蜂窝制式真实值（CoreTelephony）：NR=5G、LTE=4G 等；
    /// 读不到时只显示「蜂窝」，不造假。
    private func cellularGeneration() -> String {
        let tech = telephony.serviceCurrentRadioAccessTechnology?
            .values.first ?? ""
        switch tech {
        case CTRadioAccessTechnologyNR,
             CTRadioAccessTechnologyNRNSA:
            return "5G"
        case CTRadioAccessTechnologyLTE:
            return "4G"
        case CTRadioAccessTechnologyWCDMA,
             CTRadioAccessTechnologyHSDPA,
             CTRadioAccessTechnologyHSUPA,
             CTRadioAccessTechnologyCDMAEVDORev0,
             CTRadioAccessTechnologyCDMAEVDORevA,
             CTRadioAccessTechnologyCDMAEVDORevB,
             CTRadioAccessTechnologyeHRPD:
            return "3G"
        case CTRadioAccessTechnologyGPRS,
             CTRadioAccessTechnologyEdge,
             CTRadioAccessTechnologyCDMA1x:
            return "2G"
        default:
            return "蜂窝"
        }
    }
}

/// 帧率计（v2.0.14 乱跳修复）：
/// 全局单例、只有一个 CADisplayLink（首页/牌桌共用，不叠加计数）。
/// 乱跳根源：v2.0.13 的 preferredFrameRateRange 是 60–120 自适应，
/// ProMotion 会按内容在 60/80/90/100/120Hz 间自行降刷——发牌动画
/// 由 Core Animation 在渲染服务器驱动，主线程回调率被系统降到
/// 哪一档就显示哪一档，看着乱跳，其实不等于掉帧。现在计数器
/// 启用期间强制请求 min=max=preferred=120 满刷（只在用户打开
/// 帧率显示时生效，关掉即释放），回调率只受主线程真卡顿影响。
/// 算法：每回调计数 +1，每满 1 秒用 CACurrentMediaTime 实际
/// 流逝时间算 fps = 帧数 / 流逝秒数，清零重计，钳制 0–120；
/// EMA 加重平滑（旧值权重 0.65）+ 变化小于 2 不发布，发布
/// 频率 ≤1 次/秒且只重排独立小标签，不形成刷新反馈环。
/// 真卡顿时原始值持续走低，显示会在两三个窗口内真实降下来，
/// 不造假固定 120。
final class FPSMeter: NSObject, ObservableObject {
    static let shared = FPSMeter()

    @Published var fps: Int = 0
    private var link: CADisplayLink?
    private var frameCount = 0
    private var windowStart: CFTimeInterval = 0
    private var smoothed: Double = 0

    private override init() { super.init() }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            guard link == nil else { return }
            frameCount = 0
            smoothed = 0
            windowStart = CACurrentMediaTime()
            let displayLink = CADisplayLink(target: self,
                                            selector: #selector(tick))
            // 强制满刷 120Hz（配合 Info.plist 的
            // CADisableMinimumFrameDurationOnPhone）：min 也设 120，
            // 不让 ProMotion 按内容自适应降到 80/90/100Hz 档位，
            // 否则发牌时回调率随系统档位跳、显示跟着乱跳。
            if #available(iOS 15.0, *) {
                displayLink.preferredFrameRateRange = CAFrameRateRange(
                    minimum: 120, maximum: 120, preferred: 120)
            }
            displayLink.add(to: .main, forMode: .common)
            link = displayLink
        } else {
            link?.invalidate()
            link = nil
            frameCount = 0
            smoothed = 0
            fps = 0
        }
    }

    @objc private func tick() {
        frameCount += 1
        let now = CACurrentMediaTime()
        let elapsed = now - windowStart
        guard elapsed >= 1.0 else { return }
        let raw = Double(frameCount) / elapsed
        frameCount = 0
        windowStart = now
        // 加重 EMA + 死区：小幅抖动不发布，持续卡顿时仍真实下降
        smoothed = smoothed == 0 ? raw : smoothed * 0.65 + raw * 0.35
        let value = min(120, max(0, Int(smoothed.rounded())))
        if abs(value - fps) >= 2 {
            fps = value
        }
    }
}

// MARK: - 规则页

/// 完整掼蛋规则说明：深蓝金边可滚动面板。
struct RulesView: View {
    var onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { close() }

                VStack(spacing: 0) {
                    header
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 18) {
                            section("基本玩法", icon: "person.2.fill", lines: [
                                "四人两副牌（108 张），对家为一队，每人 27 张。",
                                "轮流出牌，逆时针进行，下家在右手边；先出完者为头游，其后依次二游、三游、末游。",
                                "快速一局只打一副牌立即结算；完整对局从打 2 开始升级，一路打到过 A 分胜负。"
                            ])
                            section("牌型", icon: "rectangle.stack.fill", lines: [
                                "单张 / 对子 / 三张 / 三带二（三带二要整手出）。",
                                "顺子：5 张连续，A 可作最大，也可作最小（如 A 2 3 4 5）。",
                                "连对：3 对连续；钢板：2 组连续三张。",
                                "普通牌型只能管同类型、同张数的牌，比大小看主牌点数；炸弹可以管一切普通牌型。"
                            ])
                            section("大小顺序", icon: "arrow.up.arrow.down", lines: [
                                "单张大小：大王 > 小王 > 级牌 > A > K > Q > J > 10 > … > 3 > 2（级牌除外时）。",
                                "炸弹大小：4 张炸弹 < 5 张 < 同花顺 < 6 张 < 7 张 < 8 张 < 天王炸（4 张王）。",
                                "同张数炸弹之间比点数；同花顺按主牌点数比大小。"
                            ])
                            section("逢人配", icon: "sparkles", lines: [
                                "红桃级牌是「逢人配」，是百搭牌，可以代替除大小王外的任意一张牌，凑对子、顺子、炸弹都可以。",
                                "逢人配单独打出时按级牌本身计算。"
                            ])
                            section("进贡与抗贡", icon: "gift.fill", lines: [
                                "上一局末游向头游进贡一张最大的牌（逢人配除外）；双下时两名输家各进一张最大的牌，大牌给头游、小牌给二游。",
                                "赢家回一张不大于 10 的小牌给进贡者（还贡）；没有不大于 10 的牌时回最小的一张。",
                                "进贡方手中有两张大王可以抗贡（双下时两名输家合计两张大王也可抗贡），免除进贡；无人进贡时由头游先出。",
                                "进贡的人先出牌（双贡时进大牌的人先出）。"
                            ])
                            section("升级与打 A", icon: "chart.line.uptrend.xyaxis", lines: [
                                "双下（包揽头游、二游）：升 3 级；头游 + 三游：升 2 级；头游 + 末游：升 1 级。",
                                "从打 2 开始逐级上升，打到 A 时必须拿到头游且对家不是末游才能过 A 获胜，否则继续打 A。",
                                "三把不过 A 则退回打 2 重新开始（以游戏内结算提示为准）。"
                            ])
                            section("接风", icon: "wind", lines: [
                                "头游出完最后一手牌无人管得起时，由其对家接风领出下一轮。",
                                "若对家也已出完，则由下家领出。"
                            ])
                            section("操作小贴士", icon: "hand.tap.fill", lines: [
                                "滑动手牌可连续选牌，点按切换，点空白处取消选择。",
                                "按住牌桌空白处不放，手牌变半透明、倒计时和操作按钮隐藏，方便看牌桌，松开恢复。",
                                "花色按钮一键选取该花色的同花顺；「理牌」按牌型分组显示。",
                                "出牌操作组固定居中、己方回合才显示，大小在设置里调整；每回合 15 秒，超时自动处理。",
                                "托管后由 AI 代打，点中央「取消托管」大字或右下「托管中」按钮随时接管。"
                            ])
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 16)
                    }
                    Button {
                        close()
                    } label: {
                        Text("知道了")
                            .font(.system(size: 17, weight: .black, design: .rounded))
                            .padding(.horizontal, 54)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(NavyGoldButtonStyle(prominent: true))
                    .padding(.bottom, 16)
                    .padding(.top, 8)
                }
                .frame(maxWidth: min(720, geo.size.width - 48))
                .frame(maxHeight: geo.size.height - 36)
                .background(
                    LinearGradient(colors: [Theme.navyLight, Theme.navyDeep],
                                   startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(Theme.goldBorder, lineWidth: 1.8))
                .shadow(color: .black.opacity(0.6), radius: 22, y: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // 遮罩铺满全屏，规则面板留在安全区内
    }

    private var header: some View {
        HStack(spacing: 12) {
            ornament(flipped: true)
            Text("◆")
                .font(.system(size: 10))
                .foregroundStyle(Theme.gold)
            Text("掼蛋规则")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.goldGradient)
                .shadow(color: Theme.gold.opacity(0.45), radius: 8)
            Text("◆")
                .font(.system(size: 10))
                .foregroundStyle(Theme.gold)
            ornament(flipped: false)
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    private func ornament(flipped: Bool) -> some View {
        LinearGradient(
            colors: flipped ? [Theme.gold.opacity(0), Theme.gold.opacity(0.8)]
                            : [Theme.gold.opacity(0.8), Theme.gold.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
            .frame(height: 1.5)
            .frame(maxWidth: .infinity)
    }

    private func section(_ title: String, icon: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.goldLight)
                    .frame(width: 30, height: 30)
                    .background(Theme.gold.opacity(0.16), in: Circle())
                    .overlay(Circle().strokeBorder(Theme.gold.opacity(0.5), lineWidth: 1))
                Text(title)
                    .font(.system(size: 18, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.goldLight)
                LinearGradient(colors: [Theme.gold.opacity(0.7), Theme.gold.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1.2)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 8) {
                    Text("◆")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.gold)
                        .padding(.top, 5)
                    Text(line)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.cream.opacity(0.92))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func close() {
        SoundManager.shared.click()
        SoundManager.shared.haptic()
        withAnimation(.easeInOut(duration: 0.22)) {
            onClose()
        }
    }
}

// MARK: - 更新公告与更新日志（v2.1.4 / v2.1.5）

/// 更新公告内容（易维护条目列表）：今后升版只改这里的
/// version 与 items，公告会因版本变化在首次进入首页
/// 横屏页重新弹出一次。v2.1.4 文案 Hayden 已定稿。
struct Announcement {
    struct Item {
        var icon: String
        var title: String
        var desc: String
    }
    var version: String
    var items: [Item]

    /// 历次版本更新日志（新→旧，结构化版本条目列表）：
    /// 首页右上角「更新日志」按钮打开的列表与首次自动弹
    /// 公告共用这份数据。规矩（Hayden 2026-12-13 定）：
    /// 每次升版必须在最前面新增一条本版条目，日志写什么
    /// 内容由 Hayden 决定，先发他确认文案后再定稿打包。
    static let history: [Announcement] = [
        Announcement(
            version: "2.1.8",
            items: [
                Item(icon: "👆",
                     title: "修复牌桌部分空白区域按住透明延迟",
                     desc: ""),
                Item(icon: "👆",
                     title: "按住空白时隐藏倒计时和操作按钮",
                     desc: ""),
            ]),
        Announcement(
            version: "2.1.7",
            items: [
                Item(icon: "🃏",
                     title: "修复接风、级牌顺子大小、逢人配配牌规则",
                     desc: ""),
                Item(icon: "📱",
                     title: "修复启动动画后偶发黑屏",
                     desc: ""),
                Item(icon: "👆",
                     title: "按住空白透明化改为即时响应",
                     desc: ""),
            ]),
        Announcement(
            version: "2.1.6",
            items: [
                Item(icon: "📱",
                     title: "修复部分设备启动竖屏显示异常",
                     desc: ""),
            ]),
        Announcement(
            version: "2.1.5",
            items: [
                Item(icon: "📋",
                     title: "首页右上角新增「更新日志」按钮",
                     desc: "随时查看历次更新"),
            ]),
        Announcement(
            version: "2.1.4",
            items: [
                Item(icon: "🕐",
                     title: "牌桌左上角新增状态栏，显示时间、电量和网络",
                     desc: ""),
                Item(icon: "▶️",
                     title: "快速一局结算新增「再来一局」，点一下直接重开",
                     desc: ""),
                Item(icon: "🫥",
                     title: "按住牌桌空白处，手牌和倒计时变半透明",
                     desc: "松开恢复，方便看清桌面"),
                Item(icon: "🎉",
                     title: "首次进入首页横屏页弹出更新公告",
                     desc: "同一版本只弹一次"),
            ]),
        Announcement(
            version: "2.1.3",
            items: [
                Item(icon: "▶️",
                     title: "快速一局结算新增「再来一局」按钮",
                     desc: "点击直接重新发牌开新一局"),
            ]),
        Announcement(
            version: "2.1.2",
            items: [
                Item(icon: "🔄",
                     title: "出牌顺序改为正规掼蛋逆时针",
                     desc: "下家在右手边，发牌同步逆时针连发"),
            ]),
        Announcement(
            version: "2.1.1",
            items: [
                Item(icon: "🎴",
                     title: "发牌动画完整播放约 2.8 秒后才开打",
                     desc: "修复所有模式发牌没播完就出牌"),
            ]),
        Announcement(
            version: "2.1.0",
            items: [
                Item(icon: "📶",
                     title: "新增局域网联机",
                     desc: "同 WiFi 建房/自动发现加入，不满四人 AI 补位，掉线托管自动重连"),
            ]),
        Announcement(
            version: "2.0.37",
            items: [
                Item(icon: "🧹",
                     title: "全面代码审查清理优化",
                     desc: "删除死代码、修正过时文案，功能零回退"),
            ]),
    ]

    /// 当前版本公告（首次进首页自动弹出用）
    static let current = history[0]
}

/// 精美更新公告弹窗（v2.1.4 Hayden 要求精美无比）：
/// 深蓝渐变 + 双层金边 + 四角菱形饰 + 顶部金色光晕与
/// 漂浮金色粒子，大小王原图小牌左右点缀倾斜，金色
/// 标题配装饰线与版本号胶囊，条目图标金圈 + 分行排版
/// 逐条浮现，弹性入场，「知道了」金色突出按钮带呼吸光。
private struct AnnouncementView: View {
    var announcement: Announcement
    var size: CGSize
    var onClose: () -> Void

    @State private var appeared = false
    @State private var glowPulse = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
            goldParticles
                .allowsHitTesting(false)
            card
                .frame(width: min(660, size.width - 56))
                .frame(maxHeight: size.height - 32)
                .scaleEffect(appeared ? 1 : 0.82)
                .offset(y: appeared ? 0 : 28)
                .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(response: 0.55,
                                  dampingFraction: 0.72)) {
                appeared = true
            }
            withAnimation(.easeInOut(duration: 1.6)
                            .repeatForever(autoreverses: true)) {
                glowPulse = true
            }
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(announcement.items.enumerated()),
                            id: \.offset) { index, item in
                        itemRow(item)
                            .opacity(appeared ? 1 : 0)
                            .offset(x: appeared ? 0 : -18)
                            .animation(
                                .spring(response: 0.5,
                                        dampingFraction: 0.8)
                                .delay(0.15 + Double(index) * 0.09),
                                value: appeared)
                        if index < announcement.items.count - 1 {
                            LinearGradient(
                                colors: [Theme.gold.opacity(0),
                                         Theme.gold.opacity(0.4),
                                         Theme.gold.opacity(0)],
                                startPoint: .leading,
                                endPoint: .trailing)
                                .frame(height: 1)
                                .padding(.horizontal, 26)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            footer
        }
        .background(
            ZStack {
                LinearGradient(
                    colors: [Theme.navyLight, Theme.navy,
                             Theme.navyDeep],
                    startPoint: .top, endPoint: .bottom)
                // 顶部金色光晕
                Ellipse()
                    .fill(RadialGradient(
                        colors: [Theme.gold.opacity(
                                    glowPulse ? 0.34 : 0.22),
                                 Color.clear],
                        center: .center, startRadius: 6,
                        endRadius: 300))
                    .frame(height: 240)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(y: -90)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26)))
        // 双层金边：外层粗金渐变、内层细金线
        .overlay(RoundedRectangle(cornerRadius: 26)
            .strokeBorder(Theme.goldBorder, lineWidth: 2.4))
        .overlay(RoundedRectangle(cornerRadius: 20)
            .strokeBorder(Theme.gold.opacity(0.45), lineWidth: 1)
            .padding(6))
        .overlay(cornerOrnaments)
        .shadow(color: Theme.gold.opacity(glowPulse ? 0.45 : 0.3),
                radius: glowPulse ? 30 : 20, y: 8)
        .shadow(color: .black.opacity(0.65), radius: 26, y: 12)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            CardFaceView(rankText: "", suitText: "", isRed: false,
                         joker: 1, width: 46, selected: true)
                .rotationEffect(.degrees(-11))
                .offset(y: 4)
            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    ornamentLine(flipped: true)
                    Text("◆")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.gold)
                    Text("一起来掼蛋 v\(announcement.version) 更新公告")
                        .font(.system(size: 25, weight: .black,
                                      design: .rounded))
                        .foregroundStyle(Theme.goldGradient)
                        .shadow(color: Theme.gold.opacity(0.55),
                                radius: 10)
                    Text("◆")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.gold)
                    ornamentLine(flipped: false)
                }
                HStack(spacing: 8) {
                    Text("v\(announcement.version)")
                        .font(.system(size: 13, weight: .black,
                                      design: .rounded))
                        .foregroundStyle(
                            Color(red: 0.35, green: 0.20, blue: 0.0))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .background(Theme.goldGradient, in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            Theme.goldLight, lineWidth: 1))
                    Text("新版本来啦")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.cream.opacity(0.85))
                }
            }
            CardFaceView(rankText: "", suitText: "", isRed: true,
                         joker: 2, width: 46, selected: true)
                .rotationEffect(.degrees(11))
                .offset(y: 4)
        }
        .padding(.horizontal, 30)
        .padding(.top, 20)
        .padding(.bottom, 10)
    }

    private func ornamentLine(flipped: Bool) -> some View {
        LinearGradient(
            colors: flipped
                ? [Theme.gold.opacity(0), Theme.gold.opacity(0.85)]
                : [Theme.gold.opacity(0.85), Theme.gold.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
            .frame(width: 44, height: 1.6)
    }

    private func itemRow(_ item: Announcement.Item) -> some View {
        HStack(spacing: 14) {
            Text(item.icon)
                .font(.system(size: 19))
                .foregroundStyle(Theme.goldLight)
                .frame(width: 42, height: 42)
                .background(
                    RadialGradient(
                        colors: [Theme.gold.opacity(0.32),
                                 Theme.gold.opacity(0.10)],
                        center: .center, startRadius: 2,
                        endRadius: 24),
                    in: Circle())
                .overlay(Circle().strokeBorder(
                    Theme.gold.opacity(0.65), lineWidth: 1.2))
                .shadow(color: Theme.gold.opacity(0.4), radius: 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 16.5, weight: .black,
                                  design: .rounded))
                    .foregroundStyle(Theme.cream)
                if !item.desc.isEmpty {
                    Text(item.desc)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.cream.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Text("◆")
                .font(.system(size: 8))
                .foregroundStyle(Theme.gold.opacity(0.7))
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 9)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Text("祝打牌愉快，头游常伴！")
                .font(.system(size: 15, weight: .black,
                              design: .rounded))
                .foregroundStyle(Theme.goldGradient)
                .shadow(color: Theme.gold.opacity(0.5), radius: 6)
            Text("◆  🐔  ◆  🥚  ◆")
                .font(.system(size: 12))
                .foregroundStyle(Theme.gold.opacity(0.85))
            Button {
                SoundManager.shared.click()
                SoundManager.shared.haptic()
                onClose()
            } label: {
                Text("知道了")
                    .font(.system(size: 19, weight: .black,
                                  design: .rounded))
                    .padding(.horizontal, 64)
                    .padding(.vertical, 13)
            }
            .buttonStyle(NavyGoldButtonStyle(prominent: true))
            .shadow(color: Theme.gold.opacity(glowPulse ? 0.75 : 0.45),
                    radius: glowPulse ? 16 : 9, y: 3)
            .scaleEffect(glowPulse ? 1.03 : 1.0)
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    /// 四角菱形金饰
    private var cornerOrnaments: some View {
        GeometryReader { geo in
            ForEach(0..<4, id: \.self) { corner in
                Text("◆")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.goldGradient)
                    .shadow(color: Theme.gold.opacity(0.7),
                            radius: 4)
                    .position(
                        x: corner % 2 == 0 ? 14 : geo.size.width - 14,
                        y: corner < 2 ? 14 : geo.size.height - 14)
            }
        }
        .allowsHitTesting(false)
    }

    /// 漂浮金色粒子（确定性伪随机位置，呼吸闪烁）
    private var goldParticles: some View {
        GeometryReader { geo in
            ForEach(0..<30, id: \.self) { i in
                let seed = Double(i) * 137.508
                let x = (seed.truncatingRemainder(dividingBy: 97) / 97)
                    * geo.size.width
                let y = ((seed * 1.7).truncatingRemainder(
                    dividingBy: 89) / 89) * geo.size.height
                let r = 1.6 + Double(i % 4) * 0.9
                Circle()
                    .fill(Theme.goldLight)
                    .frame(width: r * 2, height: r * 2)
                    .shadow(color: Theme.gold, radius: 4)
                    .position(x: x, y: y)
                    .opacity(appeared
                             ? (glowPulse ? 0.85 : 0.3) : 0)
                    .animation(
                        .easeInOut(duration: 1.3
                                   + Double(i % 5) * 0.22)
                        .repeatForever(autoreverses: true)
                        .delay(Double(i % 7) * 0.14),
                        value: glowPulse)
            }
        }
    }
}

/// 更新日志页（v2.1.5）：首页右上角常驻按钮打开，
/// 复用更新公告的精美样式（深蓝渐变 + 双层金边 +
/// 四角菱形饰 + 大小王点缀），历次版本条目可滚动，
/// 关闭返回首页。数据来自 Announcement.history。
private struct ChangelogView: View {
    var size: CGSize
    var onClose: () -> Void

    @State private var appeared = false
    @State private var glowPulse = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            card
                .frame(width: min(680, size.width - 56))
                .frame(maxHeight: size.height - 32)
                .scaleEffect(appeared ? 1 : 0.86)
                .offset(y: appeared ? 0 : 24)
                .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(response: 0.55,
                                  dampingFraction: 0.74)) {
                appeared = true
            }
            withAnimation(.easeInOut(duration: 1.6)
                            .repeatForever(autoreverses: true)) {
                glowPulse = true
            }
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(Announcement.history.enumerated()),
                            id: \.offset) { index, entry in
                        versionSection(entry)
                        if index < Announcement.history.count - 1 {
                            LinearGradient(
                                colors: [Theme.gold.opacity(0),
                                         Theme.gold.opacity(0.4),
                                         Theme.gold.opacity(0)],
                                startPoint: .leading,
                                endPoint: .trailing)
                                .frame(height: 1)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 4)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            Button {
                close()
            } label: {
                Text("关闭")
                    .font(.system(size: 18, weight: .black,
                                  design: .rounded))
                    .padding(.horizontal, 58)
                    .padding(.vertical, 12)
            }
            .buttonStyle(NavyGoldButtonStyle(prominent: true))
            .shadow(color: Theme.gold.opacity(glowPulse ? 0.7 : 0.4),
                    radius: glowPulse ? 15 : 8, y: 3)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
        .background(
            ZStack {
                LinearGradient(
                    colors: [Theme.navyLight, Theme.navy,
                             Theme.navyDeep],
                    startPoint: .top, endPoint: .bottom)
                Ellipse()
                    .fill(RadialGradient(
                        colors: [Theme.gold.opacity(
                                    glowPulse ? 0.32 : 0.2),
                                 Color.clear],
                        center: .center, startRadius: 6,
                        endRadius: 300))
                    .frame(height: 240)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(y: -90)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26)))
        .overlay(RoundedRectangle(cornerRadius: 26)
            .strokeBorder(Theme.goldBorder, lineWidth: 2.4))
        .overlay(RoundedRectangle(cornerRadius: 20)
            .strokeBorder(Theme.gold.opacity(0.45), lineWidth: 1)
            .padding(6))
        .overlay(cornerOrnaments)
        .shadow(color: Theme.gold.opacity(glowPulse ? 0.42 : 0.28),
                radius: glowPulse ? 28 : 18, y: 8)
        .shadow(color: .black.opacity(0.65), radius: 26, y: 12)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            CardFaceView(rankText: "", suitText: "", isRed: false,
                         joker: 1, width: 42, selected: true)
                .rotationEffect(.degrees(-11))
                .offset(y: 4)
            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    ornamentLine(flipped: true)
                    Text("◆")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.gold)
                    Text("更新日志")
                        .font(.system(size: 26, weight: .black,
                                      design: .rounded))
                        .foregroundStyle(Theme.goldGradient)
                        .shadow(color: Theme.gold.opacity(0.55),
                                radius: 10)
                    Text("◆")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.gold)
                    ornamentLine(flipped: false)
                }
                Text("一起来掼蛋 · 历次版本更新")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.cream.opacity(0.85))
            }
            CardFaceView(rankText: "", suitText: "", isRed: true,
                         joker: 2, width: 42, selected: true)
                .rotationEffect(.degrees(11))
                .offset(y: 4)
        }
        .padding(.horizontal, 30)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    private func versionSection(_ entry: Announcement) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("v\(entry.version)")
                    .font(.system(size: 14, weight: .black,
                                  design: .rounded))
                    .foregroundStyle(
                        Color(red: 0.35, green: 0.20, blue: 0.0))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .background(Theme.goldGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        Theme.goldLight, lineWidth: 1))
                if entry.version == Announcement.current.version {
                    Text("当前版本")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.goldLight)
                }
                LinearGradient(
                    colors: [Theme.gold.opacity(0.7),
                             Theme.gold.opacity(0)],
                    startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1.2)
            }
            .padding(.horizontal, 30)
            .padding(.top, 8)
            ForEach(Array(entry.items.enumerated()),
                    id: \.offset) { _, item in
                itemRow(item)
            }
        }
    }

    private func itemRow(_ item: Announcement.Item) -> some View {
        HStack(spacing: 13) {
            Text(item.icon)
                .font(.system(size: 17))
                .foregroundStyle(Theme.goldLight)
                .frame(width: 38, height: 38)
                .background(
                    RadialGradient(
                        colors: [Theme.gold.opacity(0.32),
                                 Theme.gold.opacity(0.10)],
                        center: .center, startRadius: 2,
                        endRadius: 22),
                    in: Circle())
                .overlay(Circle().strokeBorder(
                    Theme.gold.opacity(0.65), lineWidth: 1.2))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 15.5, weight: .black,
                                  design: .rounded))
                    .foregroundStyle(Theme.cream)
                    .fixedSize(horizontal: false, vertical: true)
                if !item.desc.isEmpty {
                    Text(item.desc)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.cream.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 6)
    }

    private func ornamentLine(flipped: Bool) -> some View {
        LinearGradient(
            colors: flipped
                ? [Theme.gold.opacity(0), Theme.gold.opacity(0.85)]
                : [Theme.gold.opacity(0.85), Theme.gold.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
            .frame(width: 44, height: 1.6)
    }

    private var cornerOrnaments: some View {
        GeometryReader { geo in
            ForEach(0..<4, id: \.self) { corner in
                Text("◆")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.goldGradient)
                    .shadow(color: Theme.gold.opacity(0.7),
                            radius: 4)
                    .position(
                        x: corner % 2 == 0 ? 14 : geo.size.width - 14,
                        y: corner < 2 ? 14 : geo.size.height - 14)
            }
        }
        .allowsHitTesting(false)
    }

    private func close() {
        SoundManager.shared.click()
        SoundManager.shared.haptic()
        onClose()
    }
}
