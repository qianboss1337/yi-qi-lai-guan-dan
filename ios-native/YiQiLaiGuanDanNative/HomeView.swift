import SwiftUI

/// 首页：标题 + 9 张漂浮牌（缓慢浮动旋转，可拖动）+ 模式按钮 + 版本号。
struct HomeView: View {
    @ObservedObject var vm: GameViewModel
    var onRules: () -> Void
    var onSettings: () -> Void

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Theme.tableGradient.ignoresSafeArea()
                // 中央牌桌光晕
                Ellipse()
                    .fill(RadialGradient(
                        colors: [Theme.felt.opacity(0.9), Color.clear],
                        center: .center, startRadius: 10,
                        endRadius: max(geo.size.width, geo.size.height) * 0.55))
                    .ignoresSafeArea()

                FloatingCardsView(size: geo.size)

                VStack(spacing: landscape ? 10 : 18) {
                    Spacer(minLength: 0)
                    titleBlock(landscape: landscape)
                    modeButtons(landscape: landscape, width: geo.size.width)
                    HStack(spacing: 14) {
                        smallButton("规则", icon: "book.fill") { onRules() }
                        smallButton("设置", icon: "gearshape.fill") { onSettings() }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)

                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text("v2.0.1")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.goldLight.opacity(0.85))
                            .padding(.trailing, 16)
                            .padding(.bottom, 10)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func titleBlock(landscape: Bool) -> some View {
        VStack(spacing: 6) {
            Text("一起来掼蛋")
                .font(.system(size: landscape ? 52 : 46, weight: .black, design: .rounded))
                .foregroundStyle(Theme.goldGradient)
                .shadow(color: Theme.gold.opacity(0.45), radius: 14)
                .shadow(color: .black.opacity(0.6), radius: 4, y: 3)
            HStack(spacing: 10) {
                ornament(flipped: true)
                Text("◆ 两副牌 · 逢人配 · 升级打 A ◆")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.cream.opacity(0.85))
                ornament(flipped: false)
            }
        }
    }

    private func ornament(flipped: Bool) -> some View {
        LinearGradient(
            colors: flipped ? [Theme.gold.opacity(0), Theme.gold.opacity(0.85)]
                            : [Theme.gold.opacity(0.85), Theme.gold.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
            .frame(width: 64, height: 1.5)
    }

    private func modeButtons(landscape: Bool, width: CGFloat) -> some View {
        let buttonWidth: CGFloat = landscape ? min(300, width * 0.36) : min(340, width - 64)
        return HStack(spacing: 16) {
            modeButton(title: "快速一局", tag: "轻松短局",
                       desc: "只打一副牌 · 打完立即结算",
                       prominent: false, width: buttonWidth) {
                vm.startGame(mode: .quick)
            }
            modeButton(title: "完整对局", tag: "经典长局",
                       desc: "升级打 A · 进贡还贡，一路打到过 A",
                       prominent: true, width: buttonWidth) {
                vm.startGame(mode: .full)
            }
        }
    }

    private func modeButton(title: String, tag: String, desc: String,
                            prominent: Bool, width: CGFloat,
                            action: @escaping () -> Void) -> some View {
        Button {
            SoundManager.shared.click()
            SoundManager.shared.haptic()
            action()
        } label: {
            VStack(spacing: 4) {
                Text(tag)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(prominent
                                     ? Color(red: 0.35, green: 0.20, blue: 0.0).opacity(0.8)
                                     : Theme.gold.opacity(0.9))
                Text(title)
                    .font(.system(size: 26, weight: .black, design: .rounded))
                Text(desc)
                    .font(.system(size: 12.5, weight: .medium))
                    .opacity(0.85)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(width: width)
            .padding(.vertical, 14)
            .padding(.horizontal, 10)
        }
        .buttonStyle(NavyGoldButtonStyle(prominent: prominent))
    }

    private func smallButton(_ title: String, icon: String,
                             action: @escaping () -> Void) -> some View {
        Button {
            SoundManager.shared.click()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 16, weight: .bold))
            .padding(.horizontal, 26)
            .padding(.vertical, 10)
        }
        .buttonStyle(NavyGoldButtonStyle())
    }
}

/// 9 张漂浮牌：缓慢上下浮动 + 轻微旋转，可拖动（拖动时高亮放大，
/// 沿轨迹留下金色粒子并自然消散，照网页版效果）。
private struct FloatingCardsView: View {
    var size: CGSize

    private struct Spec {
        var rank: String
        var suit: String
        var red: Bool
        var joker: Int
        var x: CGFloat   // 相对位置 0...1
        var y: CGFloat
        var rot: Double
        var phase: Double
    }

    private let specs: [Spec] = [
        Spec(rank: "", suit: "", red: true, joker: 2, x: 0.10, y: 0.22, rot: -14, phase: 0.0),
        Spec(rank: "A", suit: "♠", red: false, joker: 0, x: 0.24, y: 0.78, rot: 10, phase: 1.1),
        Spec(rank: "K", suit: "♥", red: true, joker: 0, x: 0.88, y: 0.20, rot: 13, phase: 2.2),
        Spec(rank: "", suit: "", red: false, joker: 1, x: 0.91, y: 0.76, rot: -10, phase: 0.7),
        Spec(rank: "Q", suit: "♦", red: true, joker: 0, x: 0.05, y: 0.52, rot: 8, phase: 3.0),
        Spec(rank: "J", suit: "♣", red: false, joker: 0, x: 0.96, y: 0.48, rot: -7, phase: 1.8),
        Spec(rank: "10", suit: "♥", red: true, joker: 0, x: 0.36, y: 0.13, rot: -6, phase: 2.7),
        Spec(rank: "9", suit: "♠", red: false, joker: 0, x: 0.66, y: 0.86, rot: 7, phase: 0.4),
        Spec(rank: "8", suit: "♦", red: true, joker: 0, x: 0.70, y: 0.11, rot: 5, phase: 3.6)
    ]

    @State private var dragOffsets: [Int: CGSize] = [:]
    @State private var dragging: Int? = nil

    // 拖动金色粒子轨迹
    private struct Particle {
        var pos: CGPoint
        var vel: CGVector
        var birth: TimeInterval
        var life: Double
        var radius: CGFloat
    }
    @State private var particles: [Particle] = []
    @State private var lastSpawnPos: CGPoint? = nil

    var body: some View {
        let cardWidth: CGFloat = min(64, max(42, size.width * 0.075))
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(Array(specs.enumerated()), id: \.offset) { index, spec in
                    let floatY = sin(t * 0.9 + spec.phase) * 9
                    let floatRot = sin(t * 0.6 + spec.phase) * 4
                    let drag = dragOffsets[index] ?? .zero
                    CardFaceView(rankText: spec.rank, suitText: spec.suit,
                                 isRed: spec.red, joker: spec.joker,
                                 width: cardWidth,
                                 selected: dragging == index)
                        .rotationEffect(.degrees(spec.rot + floatRot))
                        .scaleEffect(dragging == index ? 1.14 : 1.0)
                        .position(x: size.width * spec.x + drag.width,
                                  y: size.height * spec.y + floatY + drag.height)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    dragging = index
                                    dragOffsets[index] = value.translation
                                    // 沿拖动轨迹生成金色粒子（移动≥6pt 一批，防过密）
                                    let center = CGPoint(
                                        x: size.width * spec.x
                                            + value.translation.width,
                                        y: size.height * spec.y + floatY
                                            + value.translation.height)
                                    let now = Date()
                                        .timeIntervalSinceReferenceDate
                                    let movedEnough: Bool = {
                                        guard let last = lastSpawnPos
                                        else { return true }
                                        let dx = center.x - last.x
                                        let dy = center.y - last.y
                                        return dx * dx + dy * dy >= 36
                                    }()
                                    if movedEnough {
                                        lastSpawnPos = center
                                        particles.removeAll {
                                            now - $0.birth > $0.life
                                        }
                                        for _ in 0..<3 {
                                            particles.append(Particle(
                                                pos: CGPoint(
                                                    x: center.x + CGFloat
                                                        .random(in: -0.36...0.36)
                                                        * cardWidth,
                                                    y: center.y + CGFloat
                                                        .random(in: -0.36...0.36)
                                                        * cardWidth),
                                                vel: CGVector(
                                                    dx: CGFloat
                                                        .random(in: -14...14),
                                                    dy: CGFloat
                                                        .random(in: -26...2)),
                                                birth: now,
                                                life: Double
                                                    .random(in: 0.65...1.1),
                                                radius: CGFloat
                                                    .random(in: 1.8...4.2)))
                                        }
                                        if particles.count > 240 {
                                            particles.removeFirst(
                                                particles.count - 240)
                                        }
                                    }
                                }
                                .onEnded { _ in
                                    dragging = nil
                                    lastSpawnPos = nil
                                    withAnimation(.spring(response: 0.55,
                                                          dampingFraction: 0.72)) {
                                        dragOffsets[index] = .zero
                                    }
                                })
                }

                // 金色粒子层：最上层绘制、不拦截触摸，
                // 松手后按寿命自然淡出
                Canvas { context, _ in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    for particle in particles {
                        let age = now - particle.birth
                        guard age >= 0, age < particle.life else { continue }
                        let progress = age / particle.life
                        let alpha = (1 - progress) * (1 - progress)
                        let center = CGPoint(
                            x: particle.pos.x
                                + particle.vel.dx * CGFloat(age),
                            y: particle.pos.y
                                + particle.vel.dy * CGFloat(age)
                                + 18 * CGFloat(age * age))
                        let radius = particle.radius
                            * CGFloat(1 - progress * 0.55)
                        let glow = CGRect(
                            x: center.x - radius * 2.4,
                            y: center.y - radius * 2.4,
                            width: radius * 4.8, height: radius * 4.8)
                        context.fill(
                            Path(ellipseIn: glow),
                            with: .color(Theme.gold.opacity(alpha * 0.30)))
                        let core = CGRect(
                            x: center.x - radius, y: center.y - radius,
                            width: radius * 2, height: radius * 2)
                        context.fill(
                            Path(ellipseIn: core),
                            with: .color(Theme.goldLight.opacity(alpha)))
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}
