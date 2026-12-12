import SwiftUI
import QuartzCore

/// 根视图：旋转提示（首次竖屏显示，见过横屏即永久退休）→ 首页/牌桌，
/// 规则与设置以覆盖层弹出；左上角可选帧率显示。
struct ContentView: View {
    @ObservedObject var vm: GameViewModel
    @ObservedObject var settings: AppSettings

    @State private var seenLandscape = false
    @State private var showLaunch = true
    @State private var showRules = false
    @State private var showSettings = false

    init(vm: GameViewModel) {
        _vm = ObservedObject(wrappedValue: vm)
        _settings = ObservedObject(wrappedValue: vm.settings)
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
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
                    // 独立子视图持有帧率计：每 0.5 秒的 FPS 更新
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

                if !landscape && !seenLandscape {
                    RotateHintView()
                        .transition(.opacity)
                        .zIndex(20)
                }

                // 启动动画最上层：播完/点按后淡出+轻微放大，
                // 露出首页（竖屏首次则顺接旋转提示，不打架）
                if showLaunch {
                    LaunchView {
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
                if landscape {
                    seenLandscape = true
                    // 横屏打开直接锁定横屏，之后不再能转回竖屏
                    AppDelegate.lockLandscape()
                }
            }
            .onChange(of: landscape) { _, isLandscape in
                if isLandscape {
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
                    .rotationEffect(.degrees(tilted ? 90 : 0))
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
    @StateObject private var meter = FPSMeter()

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

/// 帧率计（v2.0.11 重写口径）：
/// 旧版按「0.5 秒窗口内回调次数 / 窗口时长」整段结算，窗口边界
/// 只要压上一次主线程卡顿，整段就被拉到十几 FPS，看起来像持续
/// 掉帧，其实只是一次 hitch 被放大（录屏里 12/14 FPS 即此类）。
/// 新版保存最近 0.5 秒内每一帧的 displayLink.timestamp，
/// FPS = (帧数-1) / (最后一帧-第一帧) 滚动计算，数值稳定真实，
/// 短卡顿只短暂下拉、不整段崩盘；上限钳制 120。
/// 口径说明：它测的是 displayLink 回调节奏 ≈ 实际呈现刷新率；
/// ProMotion 静止画面系统可能主动降刷省电，那不是 App 掉帧，
/// 故帧率计以 preferred 120 请求高刷，动画期间数值才代表流畅度。
final class FPSMeter: NSObject, ObservableObject {
    @Published var fps: Int = 0
    private var link: CADisplayLink?
    /// 最近约 0.5 秒的帧时间戳（滚动窗口）。
    private var stamps: [CFTimeInterval] = []
    private var lastPublish: CFTimeInterval = 0

    func setEnabled(_ enabled: Bool) {
        if enabled {
            guard link == nil else { return }
            stamps.removeAll()
            lastPublish = 0
            let displayLink = CADisplayLink(target: self,
                                            selector: #selector(tick(_:)))
            // 解锁 ProMotion 120Hz：帧率计本身按最高刷新率采样，
            // FPS 显示可达 120（配合 Info.plist 的
            // CADisableMinimumFrameDurationOnPhone）
            if #available(iOS 15.0, *) {
                displayLink.preferredFrameRateRange = CAFrameRateRange(
                    minimum: 60, maximum: 120, preferred: 120)
            }
            displayLink.add(to: .main, forMode: .common)
            link = displayLink
        } else {
            link?.invalidate()
            link = nil
            stamps.removeAll()
            fps = 0
        }
    }

    @objc private func tick(_ displayLink: CADisplayLink) {
        let now = displayLink.timestamp
        stamps.append(now)
        // 只保留最近 0.5 秒窗口内的帧
        let cutoff = now - 0.5
        var drop = 0
        while drop < stamps.count && stamps[drop] < cutoff {
            drop += 1
        }
        if drop > 0 {
            stamps.removeFirst(drop)
        }
        // 每 0.25 秒最多发布一次，且数值不变不发布，
        // 避免帧率标签刷新本身触发视图重排
        guard now - lastPublish >= 0.25, stamps.count >= 2,
              let first = stamps.first, now > first else { return }
        lastPublish = now
        let value = Int((Double(stamps.count - 1) / (now - first)).rounded())
        let clamped = min(120, max(0, value))
        if clamped != fps {
            fps = clamped
        }
    }

    deinit {
        link?.invalidate()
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
                                "轮流出牌，顺时针进行；先出完者为头游，其后依次二游、三游、末游。",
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
                                "出牌按钮排可拖动并记住位置，大小在设置里调整；每回合 15 秒，超时自动处理。",
                                "托管后由 AI 代打，点「恢复」随时接管。"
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
