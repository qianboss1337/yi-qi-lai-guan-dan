import SwiftUI

/// 游戏启动动画（约 2.3 秒，点按跳过）：
/// 深蓝金边牌桌氛围渐入 → 金色粒子升起 → 大小王与一手牌扇形展开 →
/// 标题「一起来掼蛋」逐字浮现并带光泽扫过 → 与首页淡出+缩放平滑过渡。
/// TimelineView 跟随屏幕刷新率驱动，120Hz 下流畅；背景与首页一致，
/// 无黑屏闪烁。内容尊重安全区，横竖屏都居中好看。
struct LaunchView: View {
    var onFinish: () -> Void

    @State private var start = Date()
    @State private var finished = false

    /// 动画时长（秒）。父视图的兜底定时器按此值+0.5s
    /// 强制切换（v2.1.7 修偶发黑屏），两处共用一个数。
    static let duration: Double = 2.3

    private struct FanCard {
        var rank: String
        var suit: String
        var red: Bool
        var joker: Int
    }

    private let fan: [FanCard] = [
        FanCard(rank: "", suit: "", red: false, joker: 1),
        FanCard(rank: "A", suit: "♠", red: false, joker: 0),
        FanCard(rank: "K", suit: "♥", red: true, joker: 0),
        FanCard(rank: "Q", suit: "♦", red: true, joker: 0),
        FanCard(rank: "J", suit: "♣", red: false, joker: 0),
        FanCard(rank: "10", suit: "♥", red: true, joker: 0),
        FanCard(rank: "", suit: "", red: true, joker: 2)
    ]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let landscape = w > h
            // 竖屏扇形收窄（v2.0.16）：牌宽/展开步距/旋转角都
            // 小于横屏，两端大小王完整可见不被屏幕边缘裁切
            let cardW: CGFloat = landscape ? min(86, w * 0.115)
                                           : min(62, w * 0.155)
            let cardH = cardW * 1.42
            let fanY = h * (landscape ? 0.37 : 0.38)

            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSince(start)
                ZStack {
                    // 背景与首页完全一致，过渡无色差
                    Theme.tableGradient.ignoresSafeArea()
                    Ellipse()
                        .fill(RadialGradient(
                            colors: [Theme.felt.opacity(0.9), Color.clear],
                            center: .center, startRadius: 10,
                            endRadius: max(w, h) * 0.55))
                        .ignoresSafeArea()
                        .opacity(clamp01(t / 0.6))
                        .scaleEffect(0.82 + 0.18 * easeOutCubic(t / 0.9))

                    // 金色粒子升起
                    particleCanvas(t: t, size: geo.size)

                    // 扇形展开的一手牌（大小王原图在两端压阵）
                    ForEach(Array(fan.enumerated()), id: \.offset) { index, card in
                        let delay = 0.15 + Double(index) * 0.07
                        let p = easeOutBack((t - delay) / 0.75)
                        let spread = CGFloat(index - 3)
                        CardFaceView(rankText: card.rank, suitText: card.suit,
                                     isRed: card.red, joker: card.joker,
                                     width: cardW,
                                     selected: card.joker != 0)
                            .rotationEffect(
                                .degrees(Double(spread)
                                         * (landscape ? 13 : 10) * p),
                                anchor: .bottom)
                            .scaleEffect(0.55 + 0.45 * p)
                            .opacity(clamp01((t - delay) / 0.3))
                            .position(x: w / 2 + spread * cardW
                                          * (landscape ? 0.60 : 0.52)
                                          * CGFloat(p),
                                      y: fanY + abs(spread) * abs(spread) * 3.2
                                          + (1 - CGFloat(p)) * 96)
                    }

                    // 标题逐字浮现 + 光泽扫过
                    titleView(t: t, landscape: landscape)
                        .position(x: w / 2, y: fanY + cardH * 0.5 + 58)

                    Text("◆ 两副牌 · 逢人配 · 升级打 A ◆")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.cream.opacity(0.85))
                        .opacity(clamp01((t - 1.05) / 0.45))
                        .position(x: w / 2, y: fanY + cardH * 0.5 + 98)

                    VStack {
                        Spacer()
                        Text("点按跳过")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.cream.opacity(0.45))
                            .opacity(clamp01((t - 0.9) / 0.5))
                        Text("v2.1.8")
                            .font(.system(size: 13, weight: .semibold,
                                          design: .rounded))
                            .foregroundStyle(Theme.goldLight.opacity(0.85))
                            .opacity(clamp01((t - 1.2) / 0.5))
                            .padding(.top, 4)
                            .padding(.bottom, 12)
                    }
                    .frame(width: w, height: h)
                }
                .frame(width: w, height: h)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task {
            do {
                try await Task.sleep(
                    nanoseconds: UInt64(Self.duration * 1_000_000_000))
            } catch {
                // 任务被取消（视图重建/场景变化）不算播完：
                // 旧写法 try? 吞掉取消后立刻 finish()，会
                // 在层级未就绪时提前结束动画、与方向解锁
                // 竞态露出空白（v2.1.7 偶发黑屏路径之一）。
                // 取消就放弃本次回调，父视图有动画时长
                // +0.5s 兜底定时器强制切换，不会卡住。
                return
            }
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }

    // MARK: - 标题

    private func titleView(t: Double, landscape: Bool) -> some View {
        let chars = ["一", "起", "来", "掼", "蛋"]
        // 光泽扫过：渐变起止点随时间横移
        let shine = clamp01((t - 1.0) / 0.9)
        let gradient = LinearGradient(
            colors: [Theme.gold, Theme.goldLight, Color.white,
                     Theme.goldLight, Theme.gold],
            startPoint: UnitPoint(x: -1.2 + shine * 2.2, y: 0.5),
            endPoint: UnitPoint(x: -0.2 + shine * 2.2, y: 0.5))
        return HStack(spacing: 2) {
            ForEach(Array(chars.enumerated()), id: \.offset) { index, char in
                let p = easeOutCubic((t - 0.55 - Double(index) * 0.09) / 0.5)
                Text(char)
                    .font(.system(size: landscape ? 54 : 50,
                                  weight: .black, design: .rounded))
                    .foregroundStyle(gradient)
                    .shadow(color: Theme.gold.opacity(0.45), radius: 14)
                    .shadow(color: .black.opacity(0.6), radius: 4, y: 3)
                    .opacity(p)
                    .offset(y: (1 - CGFloat(p)) * 26)
                    .scaleEffect(0.86 + 0.14 * CGFloat(p))
            }
        }
    }

    // MARK: - 金色粒子

    private func particleCanvas(t: Double, size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let fadeIn = clamp01(t / 0.5)
            for i in 0..<44 {
                let seed = Double(i)
                let xRatio = hash(seed * 12.9898)
                let speed = 0.10 + hash(seed * 78.233) * 0.16
                let phase = hash(seed * 37.719)
                let drift = sin(t * 0.9 + seed) * 10
                // 粒子自下而上循环升起
                let cycle = (phase + t * speed)
                    .truncatingRemainder(dividingBy: 1)
                let x = CGFloat(xRatio) * canvasSize.width + CGFloat(drift)
                let y = canvasSize.height * CGFloat(1.04 - cycle * 1.08)
                let alpha = fadeIn * sin(cycle * .pi)
                    * (0.35 + hash(seed * 5.31) * 0.55)
                let radius = CGFloat(1.4 + hash(seed * 9.17) * 2.8)
                let glow = CGRect(x: x - radius * 2.6, y: y - radius * 2.6,
                                  width: radius * 5.2, height: radius * 5.2)
                context.fill(Path(ellipseIn: glow),
                             with: .color(Theme.gold.opacity(alpha * 0.28)))
                let core = CGRect(x: x - radius, y: y - radius,
                                  width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: core),
                             with: .color(Theme.goldLight.opacity(alpha)))
            }
        }
        .allowsHitTesting(false)
    }

    /// 确定性伪随机（0...1），保证每帧粒子位置连续不跳
    private func hash(_ value: Double) -> Double {
        let s = sin(value) * 43758.5453
        return s - floor(s)
    }

    // MARK: - 缓动

    private func clamp01(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private func easeOutCubic(_ value: Double) -> Double {
        let x = clamp01(value)
        return 1 - pow(1 - x, 3)
    }

    private func easeOutBack(_ value: Double) -> Double {
        let x = clamp01(value)
        let c1 = 1.70158
        let c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }
}
