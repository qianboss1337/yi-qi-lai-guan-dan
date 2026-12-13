import SwiftUI
import CoreMotion
import UIKit

/// 首页：标题 + 9 张漂浮牌（缓慢浮动旋转，可拖动）+ 模式按钮 + 版本号。
struct HomeView: View {
    @ObservedObject var vm: GameViewModel
    var onRules: () -> Void
    var onSettings: () -> Void
    var onChangelog: () -> Void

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

                VStack(spacing: landscape ? 10 : 18) {
                    Spacer(minLength: 0)
                    titleBlock(landscape: landscape)
                    modeButtons(landscape: landscape, width: geo.size.width)
                    Button {
                        SoundManager.shared.click()
                        SoundManager.shared.haptic()
                        vm.lan.openLobby()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "wifi")
                            Text("局域网联机")
                                .font(.system(size: 19, weight: .black,
                                              design: .rounded))
                            Text("同 WiFi · AI 补位")
                                .font(.system(size: 12.5, weight: .semibold))
                                .opacity(0.85)
                        }
                        .padding(.horizontal, 30)
                        .padding(.vertical, landscape ? 9 : 12)
                    }
                    .buttonStyle(NavyGoldButtonStyle())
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
                        Text("v2.1.5")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.goldLight.opacity(0.85))
                            .padding(.trailing, 16)
                            .padding(.bottom, 10)
                    }
                }

                // 漂浮牌图层最高（Hayden 要求，与网页版一致）：
                // 飘到标题/模式按钮/规则设置按钮/版本号上方时完整盖在
                // 最上层。牌层只在牌本身区域拦截拖动，空白区域触摸
                // 穿透到下层按钮；设置/规则弹窗与启动动画在
                // ContentView 更高层，不会被漂浮牌盖住。
                FloatingCardsView(size: geo.size)
                    .zIndex(100)

                // 右上角常驻「更新日志」按钮（v2.1.5 Hayden
                // 要求）：图层在漂浮牌之上保证可点不被挡；
                // 首页内容层已在安全区内，避开灵动岛。
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            SoundManager.shared.click()
                            SoundManager.shared.haptic()
                            onChangelog()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.fill")
                                Text("更新日志")
                            }
                            .font(.system(size: 14, weight: .bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(NavyGoldButtonStyle())
                    }
                    Spacer()
                }
                .padding(.trailing, 14)
                .padding(.top, 6)
                .zIndex(110)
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

/// 9 张漂浮牌：无规则随意飘（Hayden 明确要求）——每张牌独立随机
/// 轨迹/速度/方向/旋转摆动，彼此不同步，像在空中随意漂浮游走；
/// 速度约比旧版正弦浮动快一倍，活泼但不眼花。碰到首页边界柔和
/// 转向不飞出屏幕，中央标题/按钮区有柔和排斥不长久遮挡。
/// 可拖动（拖动高亮放大 + 金色粒子轨迹），松手后从当前位置以
/// 拖动速度继续随意飘，不回弹回原位。
private struct FloatingCardsView: View {
    var size: CGSize

    private struct Spec {
        var rank: String
        var suit: String
        var red: Bool
        var joker: Int
        var x: CGFloat   // 初始相对位置 0...1（之后自由游走）
        var y: CGFloat
        var rot: Double
    }

    private let specs: [Spec] = [
        Spec(rank: "", suit: "", red: true, joker: 2, x: 0.10, y: 0.22, rot: -14),
        Spec(rank: "A", suit: "♠", red: false, joker: 0, x: 0.24, y: 0.78, rot: 10),
        Spec(rank: "K", suit: "♥", red: true, joker: 0, x: 0.88, y: 0.20, rot: 13),
        Spec(rank: "", suit: "", red: false, joker: 1, x: 0.91, y: 0.76, rot: -10),
        Spec(rank: "Q", suit: "♦", red: true, joker: 0, x: 0.05, y: 0.52, rot: 8),
        Spec(rank: "J", suit: "♣", red: false, joker: 0, x: 0.96, y: 0.48, rot: -7),
        Spec(rank: "10", suit: "♥", red: true, joker: 0, x: 0.36, y: 0.13, rot: -6),
        Spec(rank: "9", suit: "♠", red: false, joker: 0, x: 0.66, y: 0.86, rot: 7),
        Spec(rank: "8", suit: "♦", red: true, joker: 0, x: 0.70, y: 0.11, rot: 5)
    ]

    // 每张牌独立的漂浮状态（位置/速度/转角/角速度/目标速度）
    @State private var positions: [CGPoint] = []
    @State private var velocities: [CGVector] = []
    @State private var rotations: [Double] = []
    @State private var rotVels: [Double] = []
    @State private var targetSpeeds: [CGFloat] = []
    @State private var lastSize: CGSize = .zero
    @State private var lastTick: Date? = nil

    @State private var dragging: Int? = nil
    @State private var dragStartPos: CGPoint = .zero
    @State private var dragVelocity: CGVector = .zero
    @State private var lastDragPos: CGPoint = .zero
    @State private var lastDragTime: Date = Date()

    // 拖动金色粒子轨迹
    private struct Particle {
        var pos: CGPoint
        var vel: CGVector
        var birth: TimeInterval
        var life: Double
        var radius: CGFloat
    }
    @State private var particles: [Particle] = []
    @StateObject private var gravity = GravitySensor()
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastSpawnPos: CGPoint? = nil

    private var cardWidth: CGFloat { min(64, max(42, size.width * 0.075)) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120.0)) { timeline in
            ZStack {
                ForEach(Array(specs.enumerated()), id: \.offset) { index, spec in
                    let pos = index < positions.count
                        ? positions[index]
                        : CGPoint(x: size.width * spec.x,
                                  y: size.height * spec.y)
                    let rot = index < rotations.count
                        ? rotations[index] : spec.rot
                    CardFaceView(rankText: spec.rank, suitText: spec.suit,
                                 isRed: spec.red, joker: spec.joker,
                                 width: cardWidth,
                                 selected: dragging == index)
                        .equatable()
                        .rotationEffect(.degrees(rot))
                        .scaleEffect(dragging == index ? 1.14 : 1.0)
                        .position(pos)
                        .zIndex(dragging == index ? 10 : Double(index))
                        .gesture(dragGesture(index: index))
                }

                // 金色粒子层：最上层绘制、不拦截触摸，松手后自然淡出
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
            .onChange(of: timeline.date) { _, now in
                step(now: now)
            }
            .onAppear { gravity.start() }
            .onDisappear { gravity.stop() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    gravity.start()
                } else {
                    gravity.stop()
                }
            }
        }
    }

    // MARK: - 拖动

    private func dragGesture(index: Int) -> some Gesture {
        // .global 坐标（v2.0.19）：.local 会与 position 位移反馈打架不跟手
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                ensureInitialized()
                guard index < positions.count else { return }
                if dragging != index {
                    dragging = index
                    dragStartPos = positions[index]
                    dragVelocity = .zero
                    lastDragPos = positions[index]
                    lastDragTime = Date()
                }
                let center = CGPoint(
                    x: dragStartPos.x + value.translation.width,
                    y: dragStartPos.y + value.translation.height)
                // 记录拖动速度，松手后以此速度继续飘
                let now = Date()
                let dt = now.timeIntervalSince(lastDragTime)
                if dt > 0.008 {
                    let vx = (center.x - lastDragPos.x) / CGFloat(dt)
                    let vy = (center.y - lastDragPos.y) / CGFloat(dt)
                    dragVelocity = CGVector(
                        dx: dragVelocity.dx * 0.55 + vx * 0.45,
                        dy: dragVelocity.dy * 0.55 + vy * 0.45)
                    lastDragPos = center
                    lastDragTime = now
                }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { positions[index] = center }
                spawnParticles(at: center)
            }
            .onEnded { _ in
                // 松手不回原位：从当前位置继续随意飘，
                // 速度取拖动速度（钳制上限，太慢则随机给一个方向）
                if index < velocities.count {
                    var v = dragVelocity
                    let speed = hypot(v.dx, v.dy)
                    if speed > 240 {
                        v = CGVector(dx: v.dx / speed * 240,
                                     dy: v.dy / speed * 240)
                    } else if speed < 26 {
                        let angle = Double.random(in: 0..<(2 * Double.pi))
                        let s = CGFloat.random(in: 32...50)
                        v = CGVector(dx: CGFloat(cos(angle)) * s,
                                     dy: CGFloat(sin(angle)) * s)
                    }
                    velocities[index] = v
                    if index < targetSpeeds.count {
                        targetSpeeds[index] = CGFloat.random(in: 30...52)
                    }
                }
                dragging = nil
                lastSpawnPos = nil
            }
    }

    private func spawnParticles(at center: CGPoint) {
        let now = Date().timeIntervalSinceReferenceDate
        if let last = lastSpawnPos {
            let dx = center.x - last.x
            let dy = center.y - last.y
            if dx * dx + dy * dy < 36 { return }
        }
        lastSpawnPos = center
        particles.removeAll { now - $0.birth > $0.life }
        for _ in 0..<3 {
            particles.append(Particle(
                pos: CGPoint(
                    x: center.x + CGFloat.random(in: -0.36...0.36) * cardWidth,
                    y: center.y + CGFloat.random(in: -0.36...0.36) * cardWidth),
                vel: CGVector(dx: CGFloat.random(in: -14...14),
                              dy: CGFloat.random(in: -26...2)),
                birth: now,
                life: Double.random(in: 0.65...1.1),
                radius: CGFloat.random(in: 1.8...4.2)))
        }
        if particles.count > 240 {
            particles.removeFirst(particles.count - 240)
        }
    }

    // MARK: - 无规则漂浮物理（逐帧，120Hz）

    private func ensureInitialized() {
        guard size.width > 10, size.height > 10 else { return }
        if positions.count != specs.count {
            positions = specs.map {
                CGPoint(x: size.width * $0.x, y: size.height * $0.y)
            }
            velocities = specs.map { _ in randomVelocity() }
            rotations = specs.map { $0.rot }
            rotVels = specs.map { _ in Double.random(in: -9...9) }
            targetSpeeds = specs.map { _ in CGFloat.random(in: 30...52) }
            lastSize = size
        } else if abs(size.width - lastSize.width) > 1
                    || abs(size.height - lastSize.height) > 1 {
            // 旋转/尺寸变化：位置按比例缩放后钳制回界内
            let sx = lastSize.width > 0 ? size.width / lastSize.width : 1
            let sy = lastSize.height > 0 ? size.height / lastSize.height : 1
            positions = positions.map {
                clamped(CGPoint(x: $0.x * sx, y: $0.y * sy))
            }
            lastSize = size
        }
    }

    private func randomVelocity() -> CGVector {
        let angle = Double.random(in: 0..<(2 * Double.pi))
        let speed = CGFloat.random(in: 30...52)
        return CGVector(dx: CGFloat(cos(angle)) * speed,
                        dy: CGFloat(sin(angle)) * speed)
    }

    private func clamped(_ pos: CGPoint) -> CGPoint {
        let margin = cardWidth * 0.72
        return CGPoint(
            x: min(max(pos.x, margin), max(margin, size.width - margin)),
            y: min(max(pos.y, margin), max(margin, size.height - margin)))
    }

    private func step(now: Date) {
        ensureInitialized()
        guard positions.count == specs.count else { return }
        let dt: CGFloat
        if let last = lastTick {
            dt = min(max(CGFloat(now.timeIntervalSince(last)), 0), 0.05)
        } else {
            dt = 0
        }
        lastTick = now
        guard dt > 0 else { return }

        var pos = positions
        var vel = velocities
        var rot = rotations
        var rotVel = rotVels
        var targets = targetSpeeds
        let margin = cardWidth * 0.72
        // 中央标题/按钮区（柔和排斥，避免长久遮挡）
        let zone = CGRect(x: size.width * 0.20, y: size.height * 0.24,
                          width: size.width * 0.60,
                          height: size.height * 0.56)
        let zoneCenter = CGPoint(x: zone.midX, y: zone.midY)

        for i in 0..<specs.count where dragging != i {
            var v = vel[i]
            var p = pos[i]

            // 随机游走转向：方向持续小幅随机变化，偶尔明显改向/变速
            let turn = Double.random(in: -1...1) * 1.9 * Double(dt)
            let cosT = CGFloat(cos(turn))
            let sinT = CGFloat(sin(turn))
            v = CGVector(dx: v.dx * cosT - v.dy * sinT,
                         dy: v.dx * sinT + v.dy * cosT)
            if Double.random(in: 0..<1) < Double(dt) * 0.22 {
                targets[i] = CGFloat.random(in: 30...52)
            }
            // 陀螺仪重力：漂移速度与手机倾斜程度/倾斜速度匹配
            // （Hayden 要求）——倾斜角度越大漂得越快，快速倾斜时
            // 明显加速涌向倾斜方向，缓慢小幅倾斜只轻轻漂移，
            // 回正后速度自然衰减恢复随意飘。拖动中的牌不受影响。
            let g = gravity.screenGravity
            let gMag = hypot(g.dx, g.dy)
            if gMag > 0.04 {
                // 非线性映射：小倾斜轻柔、大倾斜强劲；
                // rotationRate 倾斜角速度再叠加响应，快速倾斜
                // 时加速度和速度上限同步抬高
                let rateBoost = min(gravity.tiltRate, 2.2)
                let accelScale = 170 + 460 * gMag + CGFloat(rateBoost) * 300
                v.dx += g.dx * accelScale * dt
                v.dy += g.dy * accelScale * dt
                // 轻阻尼防无限加速；速度上限随倾斜速度抬高但封顶
                let damp = exp(-0.55 * Double(dt))
                v.dx *= CGFloat(damp)
                v.dy *= CGFloat(damp)
                let maxSpeed = min(330 + CGFloat(rateBoost) * 130, 580)
                let sp = hypot(v.dx, v.dy)
                if sp > maxSpeed {
                    v = CGVector(dx: v.dx / sp * maxSpeed,
                                 dy: v.dy / sp * maxSpeed)
                }
                rotVel[i] += Double(g.dx) * 14 * Double(dt)
            } else {
                // 无倾斜：速度向各自目标速度靠拢（每张牌快慢不同）
                let speed = hypot(v.dx, v.dy)
                if speed > 0.01 {
                    let newSpeed = speed + (targets[i] - speed) * min(1, dt * 0.8)
                    v = CGVector(dx: v.dx / speed * newSpeed,
                                 dy: v.dy / speed * newSpeed)
                } else {
                    v = randomVelocity()
                }
            }

            // 中央区柔和排斥：飘进去会被慢慢推开，不长久遮挡标题按钮
            if zone.contains(p) {
                var away = CGVector(dx: p.x - zoneCenter.x,
                                    dy: p.y - zoneCenter.y)
                let len = max(hypot(away.dx, away.dy), 1)
                away = CGVector(dx: away.dx / len, dy: away.dy / len)
                v.dx += away.dx * 95 * dt
                v.dy += away.dy * 95 * dt
            }

            // 牌间分离力（Hayden 要求漂浮时不要大量聚在一起）：
            // 两两排斥保持间距、均匀散布；倾斜手机时也不会全挤到
            // 一侧角落堆叠。9 张两两计算量小，不增加掉帧。
            let desiredGap = cardWidth * 2.0
            for j in 0..<specs.count where j != i {
                let dx = p.x - pos[j].x
                let dy = p.y - pos[j].y
                let dist = hypot(dx, dy)
                if dist < desiredGap {
                    let overlap = 1 - dist / desiredGap
                    // 距离越近推力越强（平方），重叠时足以分开；
                    // 完全重合时给随机方向避免除零卡死
                    let accel = 620 * overlap * overlap + 90 * overlap
                    if dist > 0.5 {
                        v.dx += dx / dist * accel * dt
                        v.dy += dy / dist * accel * dt
                    } else {
                        let angle = Double(i * 40 + j * 17) * Double.pi / 180
                        v.dx += CGFloat(cos(angle)) * accel * dt
                        v.dy += CGFloat(sin(angle)) * accel * dt
                    }
                }
            }

            // 边界柔和转向：接近边缘提前转向，硬钳制不飞出屏幕
            let soft: CGFloat = 56
            if p.x < margin + soft { v.dx += (margin + soft - p.x) * 2.6 * dt }
            if p.x > size.width - margin - soft {
                v.dx -= (p.x - (size.width - margin - soft)) * 2.6 * dt
            }
            if p.y < margin + soft { v.dy += (margin + soft - p.y) * 2.6 * dt }
            if p.y > size.height - margin - soft {
                v.dy -= (p.y - (size.height - margin - soft)) * 2.6 * dt
            }

            p = CGPoint(x: p.x + v.dx * dt, y: p.y + v.dy * dt)
            if p.x < margin { p.x = margin; v.dx = abs(v.dx) * 0.85 }
            if p.x > size.width - margin {
                p.x = size.width - margin; v.dx = -abs(v.dx) * 0.85
            }
            if p.y < margin { p.y = margin; v.dy = abs(v.dy) * 0.85 }
            if p.y > size.height - margin {
                p.y = size.height - margin; v.dy = -abs(v.dy) * 0.85
            }
            pos[i] = p
            vel[i] = v

            // 旋转随机摆动：角速度随机游走，转角软限位不翻跟头
            rotVel[i] += Double.random(in: -1...1) * 26 * Double(dt)
            rotVel[i] += (-rot[i] * 0.55) * Double(dt)
            rotVel[i] = min(max(rotVel[i], -16), 16)
            rot[i] += rotVel[i] * Double(dt)
            rot[i] = min(max(rot[i], -26), 26)
        }

        positions = pos
        velocities = vel
        rotations = rot
        rotVels = rotVel
        targetSpeeds = targets
    }
}

/// 陀螺仪重力感应：CoreMotion deviceMotion 的 gravity 向量，
/// 低通滤波防抖，映射到当前界面坐标系（左右横屏方向都正确）。
/// 输出为相对「正持手机」的倾斜分量：正持时约 (0,0)，
/// 朝某方向倾斜时该方向分量为正。无传感器时恒为零，优雅降级。
final class GravitySensor: ObservableObject {
    /// 界面坐标系倾斜重力（x 向右为正，y 向下为正，量级约 0...1）。
    private(set) var screenGravity: CGVector = .zero
    /// 倾斜角速度（rad/s，平滑后）：快速倾斜时大、静止时衰减到 0，
    /// 用于让漂浮速度跟随手机倾斜速度。
    private(set) var tiltRate: Double = 0

    private let manager = CMMotionManager()
    private var smoothed: (x: Double, y: Double, z: Double) = (0, 0, 0)
    private var hasSample = false

    func start() {
        guard manager.isDeviceMotionAvailable,
              !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self = self, let motion = motion else { return }
            let g = motion.gravity
            if self.hasSample {
                let a = 0.18   // 低通滤波，防抖且跟手
                self.smoothed.x += (g.x - self.smoothed.x) * a
                self.smoothed.y += (g.y - self.smoothed.y) * a
                self.smoothed.z += (g.z - self.smoothed.z) * a
            } else {
                self.smoothed = (g.x, g.y, g.z)
                self.hasSample = true
            }
            self.screenGravity = Self.mapToScreen(
                gx: self.smoothed.x, gy: self.smoothed.y,
                gz: self.smoothed.z)
            // 倾斜角速度：pitch/roll 分量合成，平滑防抖；
            // 停止倾斜后随采样自然衰减回 0
            let r = motion.rotationRate
            let rate = hypot(r.x, r.y)
            self.tiltRate += (rate - self.tiltRate) * 0.30
            if self.tiltRate < 0.02 { self.tiltRate = 0 }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        screenGravity = .zero
        tiltRate = 0
        hasSample = false
    }

    /// 设备坐标 gravity → 界面倾斜分量。
    /// 设备坐标：x 向右、y 向上（竖屏参考系）；gravity 指向地面，
    /// 正持竖屏时约 (0,-1,0)。先按界面方向旋转到屏幕坐标
    /// （sx 向右、sy 向下），再减去正持基线 (0,1)，
    /// 得到纯倾斜分量；手机平放（|gz| 大）时不产生漂移。
    private static func mapToScreen(gx: Double, gy: Double,
                                    gz: Double) -> CGVector {
        if abs(gz) > 0.85 { return .zero }
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.interfaceOrientation ?? .portrait
        let sx: Double
        let sy: Double
        switch orientation {
        case .landscapeLeft:
            // 设备顶边朝左：界面右 = 设备 +y，界面下 = 设备 +x
            sx = gy; sy = gx
        case .landscapeRight:
            // 设备顶边朝右：界面右 = 设备 -y，界面下 = 设备 -x
            sx = -gy; sy = -gx
        case .portraitUpsideDown:
            sx = -gx; sy = gy
        default:
            sx = gx; sy = -gy
        }
        // 减正持基线 + 死区，轻微手抖不漂移
        var dx = sx
        var dy = sy - 1
        if abs(dx) < 0.03 { dx = 0 }
        if abs(dy) < 0.03 { dy = 0 }
        // 平放程度缩放：越接近平放重力感应越弱
        let scale = max(0, 1 - abs(gz))
        return CGVector(dx: CGFloat(dx * scale), dy: CGFloat(dy * scale))
    }
}
