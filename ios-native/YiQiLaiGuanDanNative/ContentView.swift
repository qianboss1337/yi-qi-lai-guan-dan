import SwiftUI
import QuartzCore

/// 根视图：旋转提示（首次竖屏显示，见过横屏即永久退休）→ 首页/牌桌，
/// 规则与设置以覆盖层弹出；左上角可选帧率显示。
struct ContentView: View {
    @ObservedObject var vm: GameViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var lan: LanManager

    @State private var seenLandscape = false
    @State private var showLaunch = true
    @State private var showRules = false
    @State private var showSettings = false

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
                if vm.screen == .home {
                    HomeView(vm: vm,
                             onRules: { showRules = true },
                             onSettings: { showSettings = true })
                        .scaleEffect(showLaunch ? 0.985 : 1.0)
                } else {
                    TableView(vm: vm, settings: settings,
                              onRules: { showRules = true },
                              onSettings: { showSettings = true })
                }

                if settings.fps {
                    // 独立子视图持有帧率计：每 1 秒的 FPS 更新
                    // 只重排这个小标签，不触发整桌重排（防发牌掉帧）
                    FPSLabelView()
                        .allowsHitTesting(false)
                }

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

                // 旋转提示在启动动画播完后才出现（动画期间锁竖屏）
                if !showLaunch && !landscape && !seenLandscape {
                    RotateHintView()
                        .transition(.opacity)
                        .zIndex(20)
                }

                // 启动动画最上层：动画期间锁竖屏（AppDelegate 初始
                // mask 仅竖屏），播完/点按跳过后才解除竖屏锁定，
                // 淡出+轻微放大露出旋转提示或横屏首页
                if showLaunch {
                    LaunchView {
                        AppDelegate.finishLaunch()
                        withAnimation(.easeInOut(duration: 0.55)) {
                            showLaunch = false
                        }
                    }
                    .transition(.opacity
                        .combined(with: .scale(scale: 1.05)))
                    .zIndex(30)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                // 启动动画期间锁竖屏，横屏打开也先以竖屏播动画，
                // 播完由 finishLaunch 直接请求横屏进首页
                if landscape && !showLaunch {
                    seenLandscape = true
                    AppDelegate.lockLandscape()
                }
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
            }
        }
        // 内容层尊重安全区（横屏灵动岛/Home 指示条不遮挡），
        // 只有各页背景层 ignoresSafeArea 铺满全屏。
        .statusBarHidden(true)
    }
}

/// 首次竖屏旋转提示页：转到横屏后消失，之后再转回竖屏不再显示。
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
        VStack {
            HStack {
                Text("\(meter.fps) FPS")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.goldLight)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.45), in: Capsule())
                    .padding(.leading, 12)
                    .padding(.top, 6)
                Spacer()
            }
            Spacer()
        }
        .onAppear { meter.setEnabled(true) }
        .onDisappear { meter.setEnabled(false) }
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
                                "上一局末游向头游进贡一张最大的牌（逢人配除外）；双下时两名输家分别向两名赢家进贡。",
                                "头游回一张不大于 10 的小牌给进贡者（还贡）。",
                                "进贡方手中有两张大王可以抗贡，免除进贡；无人进贡时由头游先出。",
                                "进贡的人先出牌。"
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
