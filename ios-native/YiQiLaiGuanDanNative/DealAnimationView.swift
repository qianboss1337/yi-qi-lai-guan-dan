import SwiftUI
import UIKit
import QuartzCore

/// 发牌动画层（v2.0.8，Core Animation 硬件加速，不可跳过，约 2.8 秒）。
///
/// v2.0.5–v2.0.7 用 SwiftUI TimelineView 每帧重建几十个牌视图，
/// Hayden 实测仍非常掉帧——根源在 SwiftUI 每帧 body 重建/重排本身，
/// 调参数治不好。本版换路线：
///  · 每张飞牌一个 CALayer，牌面/牌背预渲染成图片并缓存
///    （大小王用 Hayden 原图）；
///  · 全部动画（弧线飞行/旋转/缩放/淡入淡出/理牌滑入/级牌提示/
///    首出标记）在发牌开始时一次性挂到 layer 上，由渲染服务器
///    （GPU 合成）驱动，主线程在发牌全程零逐帧工作；
///  · SwiftUI 只负责把这个 UIView 放上牌桌，之后不再参与。
/// 时序与 DealTiming 完全一致：中央牌堆顺时针连发四家、自己手牌
/// 逐张飞入抬高底排后理牌滑入最终定位（落点与真实手牌坐标一致，
/// 播完无缝切换）、级牌提示 + 首出标记后状态机才计时。
struct DealAnimationView: UIViewRepresentable {
    var hand: [Card]
    var levelRank: Int
    var levelRankText: String
    var firstMarkSeat: Int
    var dealID: TimeInterval
    var startedAt: Date
    var w: CGFloat
    var h: CGFloat
    var cardW: CGFloat
    var handTop: CGFloat
    var handH: CGFloat

    func makeUIView(context: Context) -> DealCanvasView {
        let view = DealCanvasView()
        view.backgroundColor = .clear
        view.isOpaque = false
        configure(view)
        return view
    }

    func updateUIView(_ view: DealCanvasView, context: Context) {
        configure(view)
    }

    private func configure(_ view: DealCanvasView) {
        view.configure(hand: hand, levelRank: levelRank,
                       levelRankText: levelRankText,
                       firstMarkSeat: firstMarkSeat,
                       dealID: dealID, startedAt: startedAt,
                       w: w, h: h, cardW: cardW,
                       handTop: handTop, handH: handH)
    }
}

/// 承载全部发牌 CALayer 的画布。同一局只构建一次（dealID+尺寸去重），
/// SwiftUI 后续 update 不重建、不打断动画。
final class DealCanvasView: UIView {
    private var builtKey: String?
    /// 发牌动画的时间原点（CACurrentMediaTime 坐标系）。
    private var t0: CFTimeInterval = 0

    /// 吞掉全部点按：发牌不可跳过，动画期间防误触。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        bounds.contains(point) ? self : nil
    }

    func configure(hand: [Card], levelRank: Int, levelRankText: String,
                   firstMarkSeat: Int, dealID: TimeInterval,
                   startedAt: Date, w: CGFloat, h: CGFloat,
                   cardW: CGFloat, handTop: CGFloat, handH: CGFloat) {
        let key = "\(dealID)-\(Int(w))x\(Int(h))-\(hand.count)-\(levelRank)"
        guard key != builtKey, w > 10, h > 10 else { return }
        builtKey = key
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        t0 = CACurrentMediaTime() - Date().timeIntervalSince(startedAt)
        build(hand: hand, levelRank: levelRank,
              levelRankText: levelRankText, firstMarkSeat: firstMarkSeat,
              w: w, h: h, cardW: cardW, handTop: handTop, handH: handH)
    }

    // MARK: - 构建全部 layer 与动画（一次性）

    private func build(hand: [Card], levelRank: Int, levelRankText: String,
                       firstMarkSeat: Int, w: CGFloat, h: CGFloat,
                       cardW: CGFloat, handTop: CGFloat, handH: CGFloat) {
        let deck = CGPoint(x: w / 2, y: h * 0.40)

        // v2.0.24：去掉发牌压暗层——黑压暗加重牌边缘对比，
        // 是「黑边」观感来源之一，牌桌本色即可。

        // 三家落摞（在飞牌之下）
        for seat in 1...3 {
            buildPile(seat: seat, w: w, h: h, handTop: handTop)
        }

        buildDeck(deck: deck)

        // 飞牌层拆到下一轮 runloop 再建（v2.0.13）：进桌第一帧已经
        // 要建整张牌桌，再同帧创建上百个飞牌 layer + 数百个关键帧
        // 动画，主线程一帧堵出 26–52 FPS 的低点。动画 beginTime 是
        // 绝对时间（t0+start，首发在 0.14 秒后），晚一帧挂载不
        // 影响时序，牌堆先出现、飞牌随后连发，观感不变。
        let buildKey = builtKey
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.builtKey == buildKey else { return }
            self.buildFlyingCards(hand: hand, levelRank: levelRank,
                                  deck: deck, w: w, h: h, cardW: cardW,
                                  handTop: handTop, handH: handH)
        }

        // 「发牌中…」胶囊
        let pill = imageLayer(CardImageCache.dealingPill())
        pill.position = CGPoint(x: w / 2, y: h * 0.40 + 64)
        pill.zPosition = 200
        layer.addSublayer(pill)
        addKeyframes(pill, keyPath: "opacity",
                     values: [0, 1, 1, 0],
                     keyTimes: [0, 0.25 / DealTiming.settleStart,
                                (DealTiming.settleStart - 0.25) / DealTiming.settleStart,
                                1],
                     begin: 0, duration: DealTiming.settleStart)

        // 中央级牌提示
        let prompt = imageLayer(CardImageCache.levelPrompt(levelRankText))
        prompt.position = CGPoint(x: w / 2, y: h * 0.42)
        prompt.zPosition = 210
        layer.addSublayer(prompt)
        let promptDur = DealTiming.total - DealTiming.levelStart
        addKeyframes(prompt, keyPath: "opacity",
                     values: [0, 1, 1, 0],
                     keyTimes: [0, 0.24 / promptDur,
                                (2.60 - DealTiming.levelStart) / promptDur, 1],
                     begin: DealTiming.levelStart, duration: promptDur)
        addKeyframes(prompt, keyPath: "transform.scale",
                     values: [0.72, 1.0, 1.0],
                     keyTimes: [0, 0.24 / promptDur, 1],
                     begin: DealTiming.levelStart, duration: promptDur)

        // 首出标记
        if firstMarkSeat >= 0 {
            let mark = imageLayer(CardImageCache.firstMark())
            mark.position = firstMarkPosition(seat: firstMarkSeat,
                                              w: w, h: h, handTop: handTop)
            mark.zPosition = 220
            layer.addSublayer(mark)
            let dur = DealTiming.total - DealTiming.firstMarkStart
            addKeyframes(mark, keyPath: "opacity",
                         values: [0, 1, 1],
                         keyTimes: [0, 0.24 / dur, 1],
                         begin: DealTiming.firstMarkStart, duration: dur)
            addKeyframes(mark, keyPath: "transform.scale",
                         values: [0.6, 1.0, 1.0],
                         keyTimes: [0, 0.24 / dur, 1],
                         begin: DealTiming.firstMarkStart, duration: dur)
        }
    }

    /// 飞牌：56 手顺时针连发（与 build() 分帧构建，见上）。
    private func buildFlyingCards(hand: [Card], levelRank: Int,
                                  deck: CGPoint, w: CGFloat, h: CGFloat,
                                  cardW: CGFloat, handTop: CGFloat,
                                  handH: CGFloat) {
        // 飞牌：56 手顺时针连发
        for emission in 0..<DealTiming.emissions {
            let seat = emission % 4
            let flightIndex = emission / 4
            if seat == 0 {
                for pairOffset in 0..<2 {
                    let index = flightIndex * 2 + pairOffset
                    guard index < hand.count else { continue }
                    buildOwnCard(card: hand[index], index: index,
                                 emission: emission, pairOffset: pairOffset,
                                 handCount: hand.count, deck: deck,
                                 levelRank: levelRank, w: w, cardW: cardW,
                                 handTop: handTop, handH: handH)
                }
            } else {
                let pairCount = flightIndex < 13 ? 2 : 1
                for pairOffset in 0..<pairCount {
                    buildOtherCard(seat: seat, emission: emission,
                                   pairOffset: pairOffset, deck: deck,
                                   w: w, h: h, handTop: handTop)
                }
            }
        }

    }

    /// 中央牌堆：金色呼吸光圈 + 三层牌背，连发中渐缩、理牌时淡出。
    private func buildDeck(deck: CGPoint) {
        let container = CALayer()
        container.position = deck
        container.bounds = CGRect(x: 0, y: 0, width: 92, height: 92)
        container.zPosition = 100
        layer.addSublayer(container)

        let ring = CAShapeLayer()
        ring.path = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 90, height: 90)).cgPath
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = CardImageCache.gold.withAlphaComponent(0.45).cgColor
        ring.lineWidth = 2
        ring.opacity = 0.75
        container.addSublayer(ring)
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = 1.07
        pulse.duration = 0.52
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.add(pulse, forKey: "pulse")

        let back = CardImageCache.back(width: 46)
        for i in 0..<3 {
            let cardLayer = imageLayer(back)
            cardLayer.position = CGPoint(x: 46 + CGFloat(i - 1) * 3,
                                         y: 46 + CGFloat(1 - i) * 3)
            cardLayer.transform = CATransform3DMakeRotation(
                CGFloat(i - 1) * 5 * .pi / 180, 0, 0, 1)
            container.addSublayer(cardLayer)
        }

        let dur = DealTiming.settleEnd
        addKeyframes(container, keyPath: "opacity",
                     values: [0, 1, 1, 0],
                     keyTimes: [0, 0.18 / dur, DealTiming.settleStart / dur, 1],
                     begin: 0, duration: dur)
        addKeyframes(container, keyPath: "transform.scale",
                     values: [0.7, 1.0, 0.86, 0.86],
                     keyTimes: [0, 0.18 / dur, DealTiming.settleStart / dur, 1],
                     begin: 0, duration: dur)
    }

    /// 三家面前落摞牌背：随落牌逐张出现（低频离散淡入，无逐帧工作）。
    private func buildPile(seat: Int, w: CGFloat, h: CGFloat,
                           handTop: CGFloat) {
        let center = pilePosition(seat: seat, w: w, h: h, handTop: handTop)
        let back = CardImageCache.back(width: 36)
        let rotation: CGFloat = seat == 1 ? -90 : (seat == 3 ? 90 : 0)
        for i in 0..<8 {
            let offset = CGFloat(i) - 3.5
            let cardLayer = imageLayer(back)
            cardLayer.position = CGPoint(
                x: center.x + (seat == 2 ? offset * 2 : offset * 10),
                y: center.y + (seat == 2 ? offset * 9 : offset * 1.5))
            cardLayer.transform = CATransform3DMakeRotation(
                rotation * .pi / 180, 0, 0, 1)
            cardLayer.zPosition = 10 + CGFloat(i)
            cardLayer.opacity = 0
            layer.addSublayer(cardLayer)
            // 第 i 张摞牌在已落 4i+1 张时出现
            let needed = i * 4 + 1
            let flightIndex = (needed + 1) / 2 - 1
            let appearAt = DealTiming.startDelay
                + Double(flightIndex * 4 + seat) * DealTiming.emitInterval
                + DealTiming.flightDuration + 0.03
            addKeyframes(cardLayer, keyPath: "opacity",
                         values: [0, 1], keyTimes: [0, 1],
                         begin: appearAt, duration: 0.08)
        }
    }

    /// 自己一张手牌：弧线飞入抬高底排 → 停留 → 理牌滑入最终定位。
    private func buildOwnCard(card: Card, index: Int, emission: Int,
                              pairOffset: Int, handCount: Int,
                              deck: CGPoint, levelRank: Int,
                              w: CGFloat, cardW: CGFloat,
                              handTop: CGFloat, handH: CGFloat) {
        let start = DealTiming.startDelay
            + Double(emission) * DealTiming.emitInterval
            + Double(pairOffset) * 0.035
        let finalPos = ownFinalPosition(index: index, handCount: handCount,
                                        w: w, cardW: cardW,
                                        handTop: handTop, handH: handH)
        let raisedPos = CGPoint(x: w / 2 + (finalPos.x - w / 2) * 0.97,
                                y: finalPos.y - 28)
        let control = CGPoint(x: (deck.x + raisedPos.x) / 2
                                + CGFloat((index % 3) - 1) * 26,
                              y: min(deck.y, raisedPos.y) - 46)
        let tilt = Double((index % 5) - 2) * 2.2

        let cardLayer = imageLayer(
            CardImageCache.face(card: card, width: cardW, levelRank: levelRank))
        // 牌面图统一按 58 宽预渲染（见 CardImageCache.face），
        // 图层尺寸按实际手牌宽缩放，GPU 合成缩放不增加主线程负担，
        // 落点尺寸与真实手牌一致。
        cardLayer.bounds = CGRect(x: 0, y: 0, width: cardW,
                                  height: cardW * 1.42)
        cardLayer.position = deck
        cardLayer.opacity = 0
        cardLayer.zPosition = 50 + CGFloat(index)
        layer.addSublayer(cardLayer)

        let dur = DealTiming.settleEnd - start
        let flightFrac = DealTiming.flightDuration / dur
        let settleFrac = (DealTiming.settleStart - start) / dur

        // 位置：飞行采样（easeOut 弧线）→ 停留抬高排 → 理牌滑入
        var points: [CGPoint] = []
        var times: [Double] = []
        let flightSamples = 8
        for s in 0...flightSamples {
            let p = Double(s) / Double(flightSamples)
            points.append(bezier(deck, control, raisedPos, easeOutCubic(p)))
            times.append(flightFrac * p)
        }
        points.append(raisedPos)
        times.append(settleFrac)
        let settleSamples = 4
        for s in 1...settleSamples {
            let p = Double(s) / Double(settleSamples)
            let e = easeInOut(p)
            points.append(CGPoint(
                x: raisedPos.x + (finalPos.x - raisedPos.x) * CGFloat(e),
                y: raisedPos.y + (finalPos.y - raisedPos.y) * CGFloat(e)))
            times.append(settleFrac + (1 - settleFrac) * p)
        }
        addKeyframes(cardLayer, keyPath: "position",
                     values: points.map { NSValue(cgPoint: $0) },
                     keyTimes: times, begin: start, duration: dur)
        addKeyframes(cardLayer, keyPath: "transform.rotation.z",
                     values: [-16 * Double.pi / 180, tilt * Double.pi / 180,
                              tilt * Double.pi / 180, 0],
                     keyTimes: [0, flightFrac, settleFrac, 1],
                     begin: start, duration: dur)
        addKeyframes(cardLayer, keyPath: "transform.scale",
                     values: [0.78, 1.17, 1.07, 1.07, 1.0],
                     keyTimes: [0, flightFrac / 2, flightFrac, settleFrac, 1],
                     begin: start, duration: dur)
        addKeyframes(cardLayer, keyPath: "opacity",
                     values: [0, 1, 1], keyTimes: [0, 0.02, 1],
                     begin: start, duration: dur)
    }

    /// 三家一张牌背：弧线飞向面前牌摞，落摞后淡出由牌摞接管。
    private func buildOtherCard(seat: Int, emission: Int, pairOffset: Int,
                                deck: CGPoint, w: CGFloat, h: CGFloat,
                                handTop: CGFloat) {
        let start = DealTiming.startDelay
            + Double(emission) * DealTiming.emitInterval
            + Double(pairOffset) * 0.03
        let pile = pilePosition(seat: seat, w: w, h: h, handTop: handTop)
        let fan = CGFloat((emission / 4) % 5 - 2) * 5
        let target = CGPoint(x: pile.x + (seat == 2 ? fan * 0.4 : fan),
                             y: pile.y + (seat == 2 ? fan : fan * 0.15))
        let control = CGPoint(x: (deck.x + target.x) / 2,
                              y: min(deck.y, target.y) - 52)
        let endRotation: Double = seat == 1 ? -90 : (seat == 3 ? 90 : 0)

        let cardLayer = imageLayer(CardImageCache.back(width: 36))
        cardLayer.position = deck
        cardLayer.opacity = 0
        cardLayer.zPosition = 60 + CGFloat(emission) * 0.1
        layer.addSublayer(cardLayer)

        let dur = DealTiming.flightDuration + 0.04
        var points: [CGPoint] = []
        var times: [Double] = []
        let samples = 8
        for s in 0...samples {
            let p = Double(s) / Double(samples)
            points.append(bezier(deck, control, target, easeOutCubic(p)))
            times.append(p * DealTiming.flightDuration / dur)
        }
        points.append(target)
        times.append(1)
        addKeyframes(cardLayer, keyPath: "position",
                     values: points.map { NSValue(cgPoint: $0) },
                     keyTimes: times, begin: start, duration: dur)
        addKeyframes(cardLayer, keyPath: "transform.rotation.z",
                     values: [-18 * Double.pi / 180,
                              endRotation * Double.pi / 180,
                              endRotation * Double.pi / 180],
                     keyTimes: [0, DealTiming.flightDuration / dur, 1],
                     begin: start, duration: dur)
        addKeyframes(cardLayer, keyPath: "transform.scale",
                     values: [0.80, 1.12, 1.0, 1.0],
                     keyTimes: [0, 0.5 * DealTiming.flightDuration / dur,
                                DealTiming.flightDuration / dur, 1],
                     begin: start, duration: dur)
        addKeyframes(cardLayer, keyPath: "opacity",
                     values: [0, 1, 1, 0],
                     keyTimes: [0, 0.05, DealTiming.flightDuration / dur, 1],
                     begin: start, duration: dur)
    }

    // MARK: - 坐标（与原 SwiftUI 版逐项一致，保证落点无缝）

    private func pilePosition(seat: Int, w: CGFloat, h: CGFloat,
                              handTop: CGFloat) -> CGPoint {
        // 左右牌摞内移，避免盖住座位徽章「剩 X 张」文字（录屏核查）
        let sideX = min(198, w * 0.27)
        switch seat {
        case 1: return CGPoint(x: sideX, y: h * 0.38)
        case 2: return CGPoint(x: w / 2, y: max(130, h * 0.26))
        case 3: return CGPoint(x: w - sideX, y: h * 0.38)
        default: return CGPoint(x: w / 2, y: handTop - 66)
        }
    }

    private func firstMarkPosition(seat: Int, w: CGFloat, h: CGFloat,
                                   handTop: CGFloat) -> CGPoint {
        // 锚定首出玩家面前的空位（v2.0.15 按截图调整）：不与花色/
        // 托管按钮、消息气泡、倒计时、徽章重叠。玩家首出时放在
        // 自己徽章右侧、手牌上方中央偏左的空位。
        switch seat {
        case 1: return CGPoint(x: w * 0.38, y: h * 0.38 + 70)
        case 2: return CGPoint(x: w / 2 + 132, y: 82)
        case 3: return CGPoint(x: w * 0.62, y: h * 0.38 + 70)
        default: return CGPoint(x: 196, y: handTop - 34)
        }
    }

    /// 与 TableView.normalHand 完全一致的最终落点。
    private func ownFinalPosition(index: Int, handCount: Int, w: CGFloat,
                                  cardW: CGFloat, handTop: CGFloat,
                                  handH: CGFloat) -> CGPoint {
        let n = max(handCount, 1)
        let avail = w - 24
        let step: CGFloat = n > 1
            ? min(cardW * 0.64, (avail - cardW) / CGFloat(n - 1))
            : 0
        let totalW = cardW + CGFloat(max(0, n - 1)) * step
        let startX = (w - totalW) / 2
        return CGPoint(x: startX + CGFloat(index) * step + cardW / 2,
                       y: handTop + handH - 6 - cardW * 0.71)
    }

    // MARK: - 动画工具

    private func imageLayer(_ image: UIImage) -> CALayer {
        let l = CALayer()
        l.contents = image.cgImage
        l.contentsScale = image.scale
        l.isOpaque = false
        l.backgroundColor = UIColor.clear.cgColor
        l.minificationFilter = .linear
        l.magnificationFilter = .linear
        l.allowsEdgeAntialiasing = true
        l.bounds = CGRect(origin: .zero, size: image.size)
        return l
    }

    /// 挂一个关键帧动画：begin 为相对发牌起点的秒数，
    /// fillMode both 保证开始前/结束后状态正确，渲染服务器驱动。
    private func addKeyframes(_ layer: CALayer, keyPath: String,
                              values: [Any], keyTimes: [Double],
                              begin: Double, duration: Double) {
        let anim = CAKeyframeAnimation(keyPath: keyPath)
        anim.values = values
        anim.keyTimes = keyTimes.map { NSNumber(value: $0) }
        anim.beginTime = t0 + begin
        anim.duration = max(duration, 0.01)
        anim.fillMode = .both
        anim.isRemovedOnCompletion = false
        anim.calculationMode = .linear
        layer.add(anim, forKey: keyPath)
    }

    private func easeOutCubic(_ v: Double) -> Double {
        let t = min(max(v, 0), 1)
        return 1 - pow(1 - t, 3)
    }

    private func easeInOut(_ v: Double) -> Double {
        let t = min(max(v, 0), 1)
        return t * t * (3 - 2 * t)
    }

    private func bezier(_ from: CGPoint, _ control: CGPoint,
                        _ to: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: CGFloat(u * u * Double(from.x)
                       + 2 * u * t * Double(control.x)
                       + t * t * Double(to.x)),
            y: CGFloat(u * u * Double(from.y)
                       + 2 * u * t * Double(control.y)
                       + t * t * Double(to.y)))
    }
}

// MARK: - 牌面/牌背预渲染图片缓存

/// 牌面图片一次渲染、全局缓存：发牌层只合成图片，不逐帧绘图。
/// 绘制规格与 CardFaceView/CardBackView 一致（深蓝金边、大小王原图、
/// 级牌/逢人配角标），保证与真实手牌无缝衔接。
enum CardImageCache {
    static let gold = UIColor(red: 0.98, green: 0.72, blue: 0.18, alpha: 1)
    private static let goldLight = UIColor(red: 1.0, green: 0.87, blue: 0.48, alpha: 1)
    private static let goldDark = UIColor(red: 0.72, green: 0.50, blue: 0.12, alpha: 1)
    private static let navy = UIColor(red: 0.04, green: 0.10, blue: 0.22, alpha: 1)
    private static let navyLight = UIColor(red: 0.10, green: 0.19, blue: 0.38, alpha: 1)
    private static let navyDeep = UIColor(red: 0.02, green: 0.05, blue: 0.12, alpha: 1)
    private static let cream = UIColor(red: 1.0, green: 0.97, blue: 0.90, alpha: 1)
    private static let cardRed = UIColor(red: 0.85, green: 0.10, blue: 0.16, alpha: 1)
    private static let cardBlack = UIColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 1)

    private static var cache: [String: UIImage] = [:]
    private static let cacheLock = NSLock()
    private static var prewarmed = false

    private static func cached(_ key: String) -> UIImage? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache[key]
    }

    private static func store(_ key: String, _ image: UIImage) {
        // v2.0.12 紧急修复：这里以前误写成递归调用 store(key, image)
        // 自身，NSLock 非递归，后台预热线程第一次存图就在锁内
        // 自我死锁并一直占着 cacheLock；点进对局时主线程在
        // cached() 等同一把锁，画面全部卡住。必须写字典本身。
        cacheLock.lock(); defer { cacheLock.unlock() }
        cache[key] = image
    }

    /// 启动时后台预渲染牌面/牌背/提示图（v2.0.13 瘦身）：
    /// v2.0.11 预热 5 个宽度 × 全部牌面约 530 张图，后台渲染
    /// 还没跑完用户就点进对局，预热线程与发牌抢 CPU、缓存锁
    /// 频繁争用，反而在发牌开始压出低点。现在牌面图统一只按
    /// 58 宽渲染一份（图层按实际手牌宽 GPU 缩放），预热总量
    /// 约 106 张，启动动画期间即可跑完。
    static func prewarm() {
        cacheLock.lock()
        if prewarmed { cacheLock.unlock(); return }
        prewarmed = true
        cacheLock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            for rank in 2...14 {
                for suit in 0...3 {
                    let card = Card(id: rank * 10 + suit, rank: rank,
                                    suit: suit, joker: 0)
                    _ = face(card: card, width: 58, levelRank: -1)
                    _ = face(card: card, width: 58, levelRank: rank)
                }
            }
            _ = face(card: Card(id: 901, rank: 0, suit: -1, joker: 1),
                     width: 58, levelRank: 2)
            _ = face(card: Card(id: 902, rank: 0, suit: -1, joker: 2),
                     width: 58, levelRank: 2)
            _ = back(width: 36)
            _ = back(width: 46)
            _ = dealingPill()
            _ = firstMark()
            for rank in ["2", "3", "4", "5", "6", "7", "8", "9", "10",
                         "J", "Q", "K", "A"] {
                _ = levelPrompt(rank)
            }
        }
    }

    private static func renderer(size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        // 飞行牌图 cap 2x：3x 纹理首次上 GPU 上传量大一截，
        // 飞行中 2x 足够清晰，落定后真实手牌仍是矢量渲染。
        format.scale = min(UIScreen.main.scale, 2)
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func roundedFont(_ size: CGFloat,
                                    _ weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let descriptor = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: descriptor, size: size)
        }
        return base
    }

    private static func drawText(_ text: String, font: UIFont,
                                 color: UIColor, at point: CGPoint) {
        (text as NSString).draw(
            at: point,
            withAttributes: [.font: font, .foregroundColor: color])
    }

    private static func textSize(_ text: String, font: UIFont) -> CGSize {
        (text as NSString).size(withAttributes: [.font: font])
    }

    static func face(card: Card, width: CGFloat, levelRank: Int) -> UIImage {
        // 统一按 58 宽渲染并缓存（v2.0.13）：调用方用图层 bounds
        // 缩放到实际手牌宽，避免每个宽度各渲染一份拖慢预热。
        let width: CGFloat = 58
        let badge: String? = (card.joker == 0 && card.rank == levelRank)
            ? (card.suit == 1 ? "配" : "级") : nil
        let key = "face-\(card.rank)-\(card.suit)-\(card.joker)-\(badge ?? "")"
        if let cached = cached(key) { return cached }
        let height = width * 1.42
        let corner = max(4, width * 0.12)
        let image = renderer(size: CGSize(width: width, height: height))
            .image { ctx in
                // v2.0.23 修黑边：牌形内缩 1pt 绘制，描边整条落在
                // 图片内、边缘留透明抗锯齿带。以前牌形顶满图片
                // 边缘+黑色描边居中压边，旋转/缩放时外半条描边
                // 被裁、半透明黑像素与透明底混合，飞行牌一圈黑框。
                let rect = CGRect(x: 1, y: 1, width: width - 2,
                                  height: height - 2)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: corner)
                ctx.cgContext.saveGState()
                path.addClip()
                // 牌面底：白到米白渐变（与 CardFaceView 非 flat 一致，
                // 落点与真实手牌完全一致）
                let colors = [UIColor.white.cgColor,
                              UIColor(red: 0.96, green: 0.94, blue: 0.88,
                                      alpha: 1).cgColor] as CFArray
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(
                        gradient, start: .zero,
                        end: CGPoint(x: 0, y: height), options: [])
                }
                if card.joker != 0 {
                    drawJoker(card: card, width: width, height: height)
                } else {
                    let ink = card.isRed ? cardRed : cardBlack
                    let rankFont = roundedFont(width * 0.34, .heavy)
                    drawText(card.rankText, font: rankFont, color: ink,
                             at: CGPoint(x: width * 0.09, y: width * 0.03))
                    let suitFont = UIFont.systemFont(ofSize: width * 0.30)
                    drawText(card.suitText, font: suitFont, color: ink,
                             at: CGPoint(x: width * 0.09,
                                         y: width * 0.03 + width * 0.30))
                    let bigFont = UIFont.systemFont(ofSize: width * 0.62)
                    let bigSize = textSize(card.suitText, font: bigFont)
                    drawText(card.suitText, font: bigFont,
                             color: ink.withAlphaComponent(0.92),
                             at: CGPoint(x: width * 0.60 - bigSize.width / 2,
                                         y: height * 0.66 - bigSize.height / 2))
                }
                ctx.cgContext.restoreGState()
                // 柔和暖灰金边代替黑描边（与落位手牌一致）
                goldDark.withAlphaComponent(0.38).setStroke()
                path.lineWidth = 0.8
                path.stroke()
                if let badge {
                    drawBadge(badge, width: width)
                }
            }
        store(key, image)
        return image
    }

    private static func drawJoker(card: Card, width: CGFloat, height: CGFloat) {
        let image = card.joker == 2 ? JokerImage.big : JokerImage.small
        if let image {
            // aspect-fill 铺满牌面（Hayden 原图）
            let scale = max(width / image.size.width, height / image.size.height)
            let drawSize = CGSize(width: image.size.width * scale,
                                  height: image.size.height * scale)
            image.draw(in: CGRect(x: (width - drawSize.width) / 2,
                                  y: (height - drawSize.height) / 2,
                                  width: drawSize.width,
                                  height: drawSize.height))
            let label = card.joker == 2 ? "大王" : "小王"
            let font = UIFont.systemFont(ofSize: max(8, width * 0.19),
                                         weight: .heavy)
            let size = textSize(label, font: font)
            let pill = CGRect(x: width * 0.05, y: width * 0.05,
                              width: size.width + 8, height: size.height + 2)
            let pillPath = UIBezierPath(roundedRect: pill,
                                        cornerRadius: pill.height / 2)
            UIColor.black.withAlphaComponent(0.62).setFill()
            pillPath.fill()
            (card.joker == 2 ? gold : UIColor.white.withAlphaComponent(0.7))
                .setStroke()
            pillPath.lineWidth = 0.8
            pillPath.stroke()
            drawText(label, font: font,
                     color: card.joker == 2 ? goldLight : .white,
                     at: CGPoint(x: pill.minX + 4, y: pill.minY + 1))
        } else {
            let ink = card.joker == 2 ? cardRed : cardBlack
            let font = UIFont.systemFont(ofSize: width * 0.44, weight: .black)
            for (i, ch) in ["大", "王"].enumerated() {
                let text = (card.joker == 2 || i == 1) ? ch : "小"
                let size = textSize(text, font: font)
                drawText(text, font: font, color: ink,
                         at: CGPoint(x: (width - size.width) / 2,
                                     y: height * 0.22 + CGFloat(i) * width * 0.50))
            }
        }
    }

    private static func drawBadge(_ badge: String, width: CGFloat) {
        let font = UIFont.systemFont(ofSize: max(8, width * 0.20),
                                     weight: .heavy)
        let size = textSize(badge, font: font)
        let pill = CGRect(x: width - size.width - 8 - width * 0.05,
                          y: width * 0.05,
                          width: size.width + 8, height: size.height + 2)
        let path = UIBezierPath(roundedRect: pill,
                                cornerRadius: pill.height / 2)
        gold.setFill()
        path.fill()
        goldDark.setStroke()
        path.lineWidth = 0.8
        path.stroke()
        drawText(badge, font: font,
                 color: UIColor(red: 0.30, green: 0.18, blue: 0, alpha: 1),
                 at: CGPoint(x: pill.minX + 4, y: pill.minY + 1))
    }

    static func back(width: CGFloat) -> UIImage {
        let key = "back-\(Int(width))"
        if let cached = cached(key) { return cached }
        let height = width * 1.42
        let corner = max(3, width * 0.12)
        let image = renderer(size: CGSize(width: width, height: height))
            .image { ctx in
                // v2.0.24 真正的黑边来源（放大截图确认）：旧牌背
                // 深蓝渐变到近黑（navyDeep 0.02/0.05/0.12），
                // 内金框又离边缘 9% 宽，中间一圈厚厚的近黑带，
                // 飞行旋转时就是一圈黑框。改经典牌背：白边框 +
                // 亮宝蓝面板 + 金框贴近边缘，无任何近黑区域。
                let rect = CGRect(x: 1, y: 1, width: width - 2,
                                  height: height - 2)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: corner)
                ctx.cgContext.saveGState()
                path.addClip()
                // 白边框底
                UIColor(red: 0.98, green: 0.96, blue: 0.90, alpha: 1).setFill()
                path.fill()
                // 亮宝蓝面板（内缩 7%）
                let panel = rect.insetBy(dx: width * 0.07, dy: width * 0.07)
                let panelPath = UIBezierPath(
                    roundedRect: panel,
                    cornerRadius: max(2, width * 0.08))
                ctx.cgContext.saveGState()
                panelPath.addClip()
                let colors = [UIColor(red: 0.18, green: 0.36, blue: 0.68,
                                      alpha: 1).cgColor,
                              UIColor(red: 0.10, green: 0.22, blue: 0.50,
                                      alpha: 1).cgColor] as CFArray
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(
                        gradient, start: .zero,
                        end: CGPoint(x: width, y: height), options: [])
                }
                ctx.cgContext.restoreGState()
                // 面板金框
                gold.setStroke()
                panelPath.lineWidth = 1.2
                panelPath.stroke()
                let font = UIFont.systemFont(ofSize: width * 0.34)
                let size = textSize("◆", font: font)
                drawText("◆", font: font, color: goldLight,
                         at: CGPoint(x: (width - size.width) / 2,
                                     y: (height - size.height) / 2))
                ctx.cgContext.restoreGState()
                // 外圈亮金描边整条落在图片内
                gold.setStroke()
                path.lineWidth = 1.4
                path.stroke()
            }
        store(key, image)
        return image
    }

    static func dealingPill() -> UIImage {
        if let cached = cached("dealingPill") { return cached }
        let font = roundedFont(15, .heavy)
        let size = textSize("发牌中…", font: font)
        let pillSize = CGSize(width: size.width + 32, height: size.height + 12)
        let image = renderer(size: pillSize).image { _ in
            let rect = CGRect(origin: .zero, size: pillSize)
            let path = UIBezierPath(roundedRect: rect,
                                    cornerRadius: pillSize.height / 2)
            UIColor.black.withAlphaComponent(0.45).setFill()
            path.fill()
            gold.withAlphaComponent(0.55).setStroke()
            path.lineWidth = 1
            path.stroke()
            drawText("发牌中…", font: font, color: goldLight,
                     at: CGPoint(x: 16, y: 6))
        }
        store("dealingPill", image)
        return image
    }

    static func firstMark() -> UIImage {
        if let cached = cached("firstMark") { return cached }
        let font = roundedFont(16, .black)
        let size = textSize("首 出", font: font)
        let pillSize = CGSize(width: size.width + 36, height: size.height + 14)
        let image = renderer(size: pillSize).image { ctx in
            let rect = CGRect(origin: .zero, size: pillSize)
            let path = UIBezierPath(roundedRect: rect,
                                    cornerRadius: pillSize.height / 2)
            ctx.cgContext.saveGState()
            path.addClip()
            let colors = [UIColor(red: 1.0, green: 0.88, blue: 0.40, alpha: 1).cgColor,
                          UIColor(red: 0.96, green: 0.65, blue: 0.10, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(
                    gradient, start: .zero,
                    end: CGPoint(x: 0, y: pillSize.height), options: [])
            }
            ctx.cgContext.restoreGState()
            UIColor(red: 1.0, green: 0.95, blue: 0.75, alpha: 1).setStroke()
            path.lineWidth = 2
            path.stroke()
            drawText("首 出", font: font,
                     color: UIColor(red: 0.48, green: 0.24, blue: 0, alpha: 1),
                     at: CGPoint(x: 18, y: 7))
        }
        store("firstMark", image)
        return image
    }

    /// 中央级牌提示整图：白牌大红字级牌 +「本局打 X · 逢人配 ♥X」。
    static func levelPrompt(_ rankText: String) -> UIImage {
        let key = "levelPrompt-\(rankText)"
        if let cached = cached(key) { return cached }
        let size = CGSize(width: 308, height: 124)
        let image = renderer(size: size).image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let panel = UIBezierPath(roundedRect: rect, cornerRadius: 18)
            navy.withAlphaComponent(0.92).setFill()
            panel.fill()
            gold.setStroke()
            panel.lineWidth = 1.6
            panel.stroke()

            // 左侧白牌
            let cardRect = CGRect(x: 24, y: 18, width: 62, height: 88)
            let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 10)
            ctx.cgContext.saveGState()
            cardPath.addClip()
            let colors = [UIColor.white.cgColor,
                          UIColor(red: 0.96, green: 0.94, blue: 0.88,
                                  alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(
                    gradient, start: CGPoint(x: 0, y: cardRect.minY),
                    end: CGPoint(x: 0, y: cardRect.maxY), options: [])
            }
            ctx.cgContext.restoreGState()
            gold.setStroke()
            cardPath.lineWidth = 1.6
            cardPath.stroke()
            let rankFont = roundedFont(40, .black)
            let rankSize = textSize(rankText, font: rankFont)
            drawText(rankText, font: rankFont, color: cardRed,
                     at: CGPoint(x: cardRect.midX - rankSize.width / 2,
                                 y: cardRect.minY + 8))
            let heartFont = UIFont.systemFont(ofSize: 22, weight: .bold)
            let heartSize = textSize("♥", font: heartFont)
            drawText("♥", font: heartFont, color: cardRed,
                     at: CGPoint(x: cardRect.midX - heartSize.width / 2,
                                 y: cardRect.minY + 52))
            // 「级牌」橙色角标
            let badgeFont = UIFont.systemFont(ofSize: 11, weight: .heavy)
            let badgeSize = textSize("级牌", font: badgeFont)
            let badgeRect = CGRect(x: cardRect.maxX - badgeSize.width - 6,
                                   y: cardRect.minY - 6,
                                   width: badgeSize.width + 14,
                                   height: badgeSize.height + 4)
            let badgePath = UIBezierPath(roundedRect: badgeRect,
                                         cornerRadius: badgeRect.height / 2)
            UIColor(red: 0.96, green: 0.45, blue: 0.07, alpha: 1).setFill()
            badgePath.fill()
            drawText("级牌", font: badgeFont, color: .white,
                     at: CGPoint(x: badgeRect.minX + 7, y: badgeRect.minY + 2))

            // 右侧文字
            drawText("本局打 \(rankText)", font: roundedFont(26, .black),
                     color: goldLight, at: CGPoint(x: 104, y: 32))
            drawText("逢人配 ♥\(rankText)",
                     font: UIFont.systemFont(ofSize: 16, weight: .bold),
                     color: cream, at: CGPoint(x: 104, y: 72))
        }
        store(key, image)
        return image
    }
}
