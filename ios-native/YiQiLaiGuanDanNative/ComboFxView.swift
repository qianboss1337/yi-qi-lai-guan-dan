import SwiftUI
import UIKit
import QuartzCore

/// 对局牌型特效（v2.0.15）：炸弹/天王炸/同花顺/顺子/钢板/三连对
/// 各有 distinct 的 Core Animation 特效。全部图层与动画在触发时
/// 一次性挂载，由渲染服务器（GPU）驱动，SwiftUI 不逐帧参与，
/// 不挡出牌节奏、不拦截触摸。普通牌型（单/对/三张/三带二）不触发。
enum ComboFxKind: Equatable {
    case bomb, jokerBomb, sflush, straight, trioSeq, pairSeq
}

struct ComboFxEvent: Equatable, Identifiable {
    let id: Int
    let kind: ComboFxKind
    let text: String        // 大字：如「四张炸弹」「同花顺」「三连对」
    let count: Int          // 炸弹张数（特效强度随张数），其余为牌数
    let suitText: String    // 同花顺花色符号，其余为空
    let seat: Int           // 出牌座位（粒子爆发原点）
}

struct ComboFxView: UIViewRepresentable {
    var event: ComboFxEvent
    var w: CGFloat
    var h: CGFloat
    var origin: CGPoint     // 出牌区中心（粒子原点）

    func makeUIView(context: Context) -> ComboFxCanvasView {
        let view = ComboFxCanvasView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        view.configure(event: event, w: w, h: h, origin: origin)
        return view
    }

    func updateUIView(_ view: ComboFxCanvasView, context: Context) {
        view.configure(event: event, w: w, h: h, origin: origin)
    }
}

final class ComboFxCanvasView: UIView {
    private var builtID: Int = -1
    private var t0: CFTimeInterval = 0

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        nil   // 特效层永不拦截触摸，手牌操作不受影响
    }

    func configure(event: ComboFxEvent, w: CGFloat, h: CGFloat, origin: CGPoint) {
        guard event.id != builtID, w > 10, h > 10 else { return }
        builtID = event.id
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        t0 = CACurrentMediaTime()
        build(event: event, w: w, h: h, origin: origin)
    }

    // MARK: - 构建（一次性挂载全部动画）

    private func build(event: ComboFxEvent, w: CGFloat, h: CGFloat, origin: CGPoint) {
        let center = CGPoint(x: w / 2, y: h * 0.38)
        switch event.kind {
        case .bomb:
            buildBomb(event: event, w: w, h: h, center: center, origin: origin, joker: false)
        case .jokerBomb:
            buildBomb(event: event, w: w, h: h, center: center, origin: origin, joker: true)
        case .sflush:
            buildSflush(event: event, w: w, h: h, center: center, origin: origin)
        case .straight:
            buildStraight(event: event, w: w, h: h, center: center)
        case .trioSeq:
            buildSteel(event: event, w: w, h: h, center: center)
        case .pairSeq:
            buildPairSeq(event: event, w: w, h: h, center: center)
        }
        addTitle(event: event, center: center)
    }

    /// 炸弹：火光闪 + 冲击波环 + 火星粒子爆发；张数越大越强。
    /// 天王炸：全屏金光 + 放射光线 + 更多粒子，最强。
    private func buildBomb(event: ComboFxEvent, w: CGFloat, h: CGFloat,
                           center: CGPoint, origin: CGPoint, joker: Bool) {
        let power = joker ? 1.6 : min(1.45, 0.75 + CGFloat(event.count) * 0.11)

        if joker {
            // 全屏金光闪
            let flash = CALayer()
            flash.frame = CGRect(x: 0, y: 0, width: w, height: h)
            flash.backgroundColor = UIColor(red: 1.0, green: 0.82, blue: 0.30,
                                            alpha: 0.55).cgColor
            flash.opacity = 0
            layer.addSublayer(flash)
            keyframes(flash, "opacity", [0, 1, 0], [0, 0.18, 1], duration: 0.9)

            // 放射光线
            for i in 0..<12 {
                let ray = CALayer()
                let len = max(w, h) * 0.62
                ray.bounds = CGRect(x: 0, y: 0, width: len, height: 7)
                ray.anchorPoint = CGPoint(x: 0, y: 0.5)
                ray.position = center
                ray.cornerRadius = 3.5
                ray.backgroundColor = UIColor(red: 1.0, green: 0.78, blue: 0.25,
                                              alpha: 0.5).cgColor
                ray.opacity = 0
                ray.transform = CATransform3DMakeRotation(
                    CGFloat(i) * .pi / 6, 0, 0, 1)
                layer.addSublayer(ray)
                keyframes(ray, "opacity", [0, 1, 0], [0, 0.25, 1], duration: 1.0)
                keyframes(ray, "transform.scale.x", [0.25, 1.0], [0, 1],
                          duration: 0.85)
            }
        }

        // 火光核心
        let core = CALayer()
        let coreR: CGFloat = 92 * power
        core.bounds = CGRect(x: 0, y: 0, width: coreR * 2, height: coreR * 2)
        core.cornerRadius = coreR
        core.position = origin
        core.backgroundColor = UIColor(red: 1.0, green: 0.55, blue: 0.12,
                                       alpha: 0.85).cgColor
        core.shadowColor = UIColor.orange.cgColor
        core.shadowRadius = 42
        core.shadowOpacity = 0.95
        core.shadowOffset = .zero
        core.opacity = 0
        layer.addSublayer(core)
        keyframes(core, "opacity", [0, 1, 0.55, 0], [0, 0.14, 0.45, 1],
                  duration: 0.85)
        keyframes(core, "transform.scale", [0.25, 1.25, 1.7], [0, 0.35, 1],
                  duration: 0.85)

        // 冲击波环（两圈错开）
        for ringIndex in 0..<2 {
            let ring = CAShapeLayer()
            let r: CGFloat = 60
            ring.path = UIBezierPath(arcCenter: .zero, radius: r,
                                     startAngle: 0, endAngle: .pi * 2,
                                     clockwise: true).cgPath
            ring.fillColor = UIColor.clear.cgColor
            ring.strokeColor = (ringIndex == 0
                ? UIColor(red: 1.0, green: 0.72, blue: 0.20, alpha: 0.95)
                : UIColor(red: 1.0, green: 0.45, blue: 0.10, alpha: 0.8)).cgColor
            ring.lineWidth = ringIndex == 0 ? 7 : 4
            ring.position = origin
            ring.opacity = 0
            layer.addSublayer(ring)
            let delay = Double(ringIndex) * 0.13
            let reach = (3.4 + power * 1.6) - CGFloat(ringIndex) * 0.7
            keyframes(ring, "opacity", [0, 1, 0], [0, 0.16, 1],
                      duration: 0.8, delay: delay)
            keyframes(ring, "transform.scale", [0.4, reach], [0, 1],
                      duration: 0.8, delay: delay)
        }

        // 火星粒子：向外爆发后受重力下落
        let sparkCount = joker ? 64 : Int(26 + power * 18)
        let colors: [UIColor] = [
            UIColor(red: 1.0, green: 0.80, blue: 0.25, alpha: 1),
            UIColor(red: 1.0, green: 0.55, blue: 0.12, alpha: 1),
            UIColor(red: 0.95, green: 0.30, blue: 0.10, alpha: 1),
            UIColor(red: 1.0, green: 0.92, blue: 0.60, alpha: 1),
        ]
        for i in 0..<sparkCount {
            let rnd = Self.pseudoRandom(seed: i * 7 + event.id)
            let angle = rnd.0 * .pi * 2
            let dist = (70 + rnd.1 * 190) * power
            let size = 4 + rnd.2 * 6
            let spark = CALayer()
            spark.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            spark.cornerRadius = size / 2
            spark.backgroundColor = colors[i % colors.count].cgColor
            spark.position = origin
            spark.opacity = 0
            layer.addSublayer(spark)
            let mid = CGPoint(x: origin.x + cos(angle) * dist * 0.75,
                              y: origin.y + sin(angle) * dist * 0.75 - 26)
            let end = CGPoint(x: origin.x + cos(angle) * dist,
                              y: origin.y + sin(angle) * dist + 64)
            keyframes(spark, "position",
                      [NSValue(cgPoint: origin), NSValue(cgPoint: mid),
                       NSValue(cgPoint: end)],
                      [0, 0.55, 1], duration: 0.95)
            keyframes(spark, "opacity", [0, 1, 1, 0], [0, 0.12, 0.7, 1],
                      duration: 0.95)
            keyframes(spark, "transform.scale", [1.2, 0.35], [0, 1],
                      duration: 0.95)
        }
    }

    /// 同花顺：金色流光带斜扫 + 花色粒子升腾，不震屏，比炸弹华丽。
    private func buildSflush(event: ComboFxEvent, w: CGFloat, h: CGFloat,
                             center: CGPoint, origin: CGPoint) {
        // 金色流光带（斜向扫过中央）
        for bandIndex in 0..<2 {
            let band = CAGradientLayer()
            band.colors = [UIColor.clear.cgColor,
                           UIColor(red: 1.0, green: 0.84, blue: 0.35,
                                   alpha: 0.75).cgColor,
                           UIColor(red: 1.0, green: 0.95, blue: 0.70,
                                   alpha: 0.95).cgColor,
                           UIColor.clear.cgColor]
            band.locations = [0, 0.38, 0.55, 1]
            band.startPoint = CGPoint(x: 0, y: 0.5)
            band.endPoint = CGPoint(x: 1, y: 0.5)
            band.bounds = CGRect(x: 0, y: 0, width: w * 0.62,
                                 height: bandIndex == 0 ? 130 : 56)
            band.position = CGPoint(x: -w * 0.35, y: center.y)
            band.transform = CATransform3DMakeRotation(-0.32, 0, 0, 1)
            band.opacity = 0
            layer.addSublayer(band)
            let delay = Double(bandIndex) * 0.16
            keyframes(band, "position.x", [-w * 0.35, w * 1.35], [0, 1],
                      duration: 0.95, delay: delay)
            keyframes(band, "opacity", [0, 1, 1, 0], [0, 0.2, 0.75, 1],
                      duration: 0.95, delay: delay)
        }

        // 花色粒子：该花色符号 + 金点交替升腾
        let suit = event.suitText.isEmpty ? "♠" : event.suitText
        let isRed = suit == "♥" || suit == "♦"
        for i in 0..<26 {
            let rnd = Self.pseudoRandom(seed: i * 11 + event.id)
            let startX = center.x + (rnd.0 - 0.5) * w * 0.52
            let startY = center.y + 58 + rnd.1 * 30
            let rise = 120 + rnd.2 * 110
            let drift = (rnd.1 - 0.5) * 70
            if i % 2 == 0 {
                let glyph = CATextLayer()
                glyph.string = suit
                glyph.fontSize = 24 + rnd.2 * 18
                glyph.font = UIFont.systemFont(ofSize: glyph.fontSize,
                                               weight: .bold)
                glyph.foregroundColor = (isRed
                    ? UIColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1)
                    : UIColor(red: 1.0, green: 0.86, blue: 0.45, alpha: 1)).cgColor
                glyph.alignmentMode = .center
                glyph.contentsScale = 2
                glyph.bounds = CGRect(x: 0, y: 0, width: 52, height: 52)
                glyph.position = CGPoint(x: startX, y: startY)
                glyph.opacity = 0
                layer.addSublayer(glyph)
                animateRise(glyph, from: CGPoint(x: startX, y: startY),
                            drift: drift, rise: rise,
                            delay: Double(i) * 0.022)
            } else {
                let size = 4 + rnd.2 * 5
                let dot = CALayer()
                dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                dot.cornerRadius = size / 2
                dot.backgroundColor = UIColor(red: 1.0, green: 0.82,
                                              blue: 0.32, alpha: 1).cgColor
                dot.position = CGPoint(x: startX, y: startY)
                dot.opacity = 0
                layer.addSublayer(dot)
                animateRise(dot, from: CGPoint(x: startX, y: startY),
                            drift: drift, rise: rise,
                            delay: Double(i) * 0.022)
            }
        }
        _ = origin
    }

    /// 顺子：清风流线光带横扫，轻量。
    private func buildStraight(event: ComboFxEvent, w: CGFloat, h: CGFloat,
                               center: CGPoint) {
        // 主光带
        let band = CAGradientLayer()
        band.colors = [UIColor.clear.cgColor,
                       UIColor(red: 0.55, green: 0.90, blue: 1.0,
                               alpha: 0.55).cgColor,
                       UIColor(red: 1.0, green: 0.88, blue: 0.50,
                               alpha: 0.8).cgColor,
                       UIColor.clear.cgColor]
        band.locations = [0, 0.4, 0.58, 1]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.bounds = CGRect(x: 0, y: 0, width: w * 0.55, height: 84)
        band.position = CGPoint(x: -w * 0.32, y: center.y)
        band.transform = CATransform3DMakeRotation(-0.10, 0, 0, 1)
        band.opacity = 0
        layer.addSublayer(band)
        keyframes(band, "position.x", [-w * 0.32, w * 1.32], [0, 1],
                  duration: 0.9)
        keyframes(band, "opacity", [0, 1, 1, 0], [0, 0.2, 0.72, 1],
                  duration: 0.9)

        // 五道流线依次横扫（对应顺子五张）
        for i in 0..<5 {
            let streak = CALayer()
            let len: CGFloat = 120 + CGFloat(i) * 26
            streak.bounds = CGRect(x: 0, y: 0, width: len, height: 5)
            streak.cornerRadius = 2.5
            streak.backgroundColor = UIColor(red: 0.75, green: 0.94,
                                             blue: 1.0, alpha: 0.85).cgColor
            let y = center.y - 52 + CGFloat(i) * 26
            streak.position = CGPoint(x: -len, y: y)
            streak.opacity = 0
            layer.addSublayer(streak)
            let delay = Double(i) * 0.07
            keyframes(streak, "position.x", [-len, w + len], [0, 1],
                      duration: 0.72, delay: delay)
            keyframes(streak, "opacity", [0, 1, 1, 0], [0, 0.18, 0.78, 1],
                      duration: 0.72, delay: delay)
        }
        _ = event
    }

    /// 钢板：金属板面砸落 + 银金光泽扫过 + 火花。
    private func buildSteel(event: ComboFxEvent, w: CGFloat, h: CGFloat,
                            center: CGPoint) {
        // 金属板
        let plateW = min(w * 0.46, 380)
        let plateH: CGFloat = 118
        let plate = CAGradientLayer()
        plate.colors = [UIColor(red: 0.78, green: 0.82, blue: 0.88, alpha: 0.96).cgColor,
                        UIColor(red: 0.42, green: 0.48, blue: 0.58, alpha: 0.96).cgColor,
                        UIColor(red: 0.88, green: 0.74, blue: 0.42, alpha: 0.96).cgColor,
                        UIColor(red: 0.50, green: 0.54, blue: 0.62, alpha: 0.96).cgColor]
        plate.locations = [0, 0.42, 0.68, 1]
        plate.startPoint = CGPoint(x: 0, y: 0)
        plate.endPoint = CGPoint(x: 1, y: 1)
        plate.bounds = CGRect(x: 0, y: 0, width: plateW, height: plateH)
        plate.cornerRadius = 18
        plate.borderWidth = 3
        plate.borderColor = UIColor(red: 1.0, green: 0.82, blue: 0.35,
                                    alpha: 1).cgColor
        plate.shadowColor = UIColor.black.cgColor
        plate.shadowRadius = 16
        plate.shadowOpacity = 0.55
        plate.shadowOffset = CGSize(width: 0, height: 6)
        plate.position = center
        plate.opacity = 0
        plate.masksToBounds = true
        layer.addSublayer(plate)
        // 砸落：放大落下 + 轻微回弹
        keyframes(plate, "opacity", [0, 1, 1, 0], [0, 0.16, 0.8, 1],
                  duration: 1.1)
        keyframes(plate, "transform.scale", [1.55, 0.96, 1.03, 1.0],
                  [0, 0.30, 0.48, 1], duration: 1.1)
        keyframes(plate, "position.y",
                  [center.y - 46, center.y + 4, center.y], [0, 0.30, 1],
                  duration: 1.1)

        // 板面光泽扫过（子图层随板一起缩放/淡出）
        let sheen = CAGradientLayer()
        sheen.colors = [UIColor.clear.cgColor,
                        UIColor(white: 1.0, alpha: 0.85).cgColor,
                        UIColor.clear.cgColor]
        sheen.locations = [0, 0.5, 1]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.bounds = CGRect(x: 0, y: 0, width: plateW * 0.42,
                              height: plateH * 1.7)
        sheen.position = CGPoint(x: -plateW * 0.3, y: plateH / 2)
        sheen.transform = CATransform3DMakeRotation(0.42, 0, 0, 1)
        plate.addSublayer(sheen)
        keyframes(sheen, "position.x", [-plateW * 0.3, plateW * 1.3],
                  [0, 1], duration: 0.62, delay: 0.30)

        // 铆钉四角闪光 + 边缘火花
        for i in 0..<16 {
            let rnd = Self.pseudoRandom(seed: i * 13 + event.id)
            let side: CGFloat = i % 2 == 0 ? -1 : 1
            let start = CGPoint(x: center.x + side * plateW * 0.5,
                                y: center.y + (rnd.0 - 0.5) * plateH)
            let end = CGPoint(x: start.x + side * (36 + rnd.1 * 70),
                              y: start.y + (rnd.2 - 0.5) * 90 + 30)
            let size = 3 + rnd.1 * 4
            let spark = CALayer()
            spark.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            spark.cornerRadius = size / 2
            spark.backgroundColor = UIColor(red: 1.0, green: 0.88,
                                            blue: 0.55, alpha: 1).cgColor
            spark.position = start
            spark.opacity = 0
            layer.addSublayer(spark)
            keyframes(spark, "position",
                      [NSValue(cgPoint: start), NSValue(cgPoint: end)],
                      [0, 1], duration: 0.55, delay: 0.26)
            keyframes(spark, "opacity", [0, 1, 0], [0, 0.25, 1],
                      duration: 0.55, delay: 0.26)
        }
    }

    /// 三连对：三道光弧依次点亮 + 三颗光点节奏跳动。
    private func buildPairSeq(event: ComboFxEvent, w: CGFloat, h: CGFloat,
                              center: CGPoint) {
        let arcColors: [UIColor] = [
            UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 1),
            UIColor(red: 0.55, green: 0.90, blue: 1.0, alpha: 1),
            UIColor(red: 1.0, green: 0.55, blue: 0.65, alpha: 1),
        ]
        for i in 0..<3 {
            let radius = 86 + CGFloat(i) * 34
            let arc = CAShapeLayer()
            // 上半弧（从左下扫到右下，留开口在下方不挡手牌）
            arc.path = UIBezierPath(
                arcCenter: .zero, radius: radius,
                startAngle: .pi * 0.92, endAngle: .pi * 2.08,
                clockwise: true).cgPath
            arc.fillColor = UIColor.clear.cgColor
            arc.strokeColor = arcColors[i].cgColor
            arc.lineWidth = 7
            arc.lineCap = .round
            arc.position = CGPoint(x: center.x, y: center.y + 26)
            arc.opacity = 0
            arc.shadowColor = arcColors[i].cgColor
            arc.shadowRadius = 10
            arc.shadowOpacity = 0.8
            arc.shadowOffset = .zero
            layer.addSublayer(arc)
            let delay = Double(i) * 0.17
            keyframes(arc, "strokeEnd", [0, 1], [0, 1],
                      duration: 0.55, delay: delay)
            keyframes(arc, "opacity", [0, 1, 1, 0], [0, 0.18, 0.78, 1],
                      duration: 1.05, delay: delay)

            // 弧顶光点随点亮节奏跳一下
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 15, height: 15)
            dot.cornerRadius = 7.5
            dot.backgroundColor = arcColors[i].cgColor
            dot.position = CGPoint(x: center.x, y: center.y + 26 - radius)
            dot.opacity = 0
            layer.addSublayer(dot)
            keyframes(dot, "opacity", [0, 1, 1, 0], [0, 0.2, 0.8, 1],
                      duration: 1.0, delay: delay + 0.18)
            keyframes(dot, "transform.scale", [0.4, 1.45, 1.0],
                      [0, 0.45, 1], duration: 0.8, delay: delay + 0.18)
        }
        _ = event
        _ = w
        _ = h
    }

    // MARK: - 大字

    private func addTitle(event: ComboFxEvent, center: CGPoint) {
        let fontSize: CGFloat
        switch event.kind {
        case .jokerBomb: fontSize = 76
        case .bomb: fontSize = 58 + min(22, CGFloat(event.count) * 3)
        case .sflush: fontSize = 64
        case .trioSeq, .pairSeq: fontSize = 60
        case .straight: fontSize = 52
        }
        let image = Self.titleImage(text: event.text, fontSize: fontSize,
                                    steel: event.kind == .trioSeq)
        let title = CALayer()
        title.contents = image.cgImage
        title.bounds = CGRect(x: 0, y: 0, width: image.size.width,
                              height: image.size.height)
        title.position = center
        title.opacity = 0
        title.zPosition = 100
        layer.addSublayer(title)
        keyframes(title, "opacity", [0, 1, 1, 0], [0, 0.14, 0.78, 1],
                  duration: 1.15)
        keyframes(title, "transform.scale", [0.42, 1.14, 1.0, 1.02],
                  [0, 0.30, 0.48, 1], duration: 1.15)
        keyframes(title, "position.y",
                  [center.y + 14, center.y - 3, center.y], [0, 0.35, 1],
                  duration: 1.15)
    }

    private static var titleCache: [String: UIImage] = [:]

    /// 金色大字预渲染（深蓝描边 + 金字 + 高光），缓存复用不逐帧画。
    private static func titleImage(text: String, fontSize: CGFloat,
                                   steel: Bool) -> UIImage {
        let key = "\(text)-\(Int(fontSize))-\(steel)"
        if let cached = titleCache[key] { return cached }
        let base = UIFont.systemFont(ofSize: fontSize, weight: .black)
        let font: UIFont
        if let rounded = base.fontDescriptor.withDesign(.rounded) {
            font = UIFont(descriptor: rounded, size: fontSize)
        } else {
            font = base
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: steel
                ? UIColor(red: 0.16, green: 0.22, blue: 0.34, alpha: 1)
                : UIColor(red: 1.0, green: 0.80, blue: 0.28, alpha: 1),
            .strokeColor: steel
                ? UIColor(red: 1.0, green: 0.88, blue: 0.55, alpha: 1)
                : UIColor(red: 0.10, green: 0.16, blue: 0.34, alpha: 1),
            .strokeWidth: -4.5,
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 30
        let size = CGSize(width: ceil(textSize.width) + pad * 2,
                          height: ceil(textSize.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let rect = CGRect(x: pad, y: pad,
                              width: textSize.width, height: textSize.height)
            // 投影
            ctx.cgContext.setShadow(
                offset: CGSize(width: 0, height: 4), blur: 14,
                color: UIColor(red: 1.0, green: 0.55, blue: 0.10,
                               alpha: 0.85).cgColor)
            (text as NSString).draw(in: rect, withAttributes: attrs)
            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            // 顶部高光
            var hi = attrs
            hi[.foregroundColor] = UIColor(white: 1.0, alpha: 0.38)
            hi[.strokeWidth] = 0
            (text as NSString).draw(
                in: rect.offsetBy(dx: 0, dy: -2), withAttributes: hi)
        }
        titleCache[key] = image
        return image
    }

    // MARK: - 动画工具

    private func animateRise(_ layer: CALayer, from start: CGPoint,
                             drift: CGFloat, rise: CGFloat, delay: Double) {
        let mid = CGPoint(x: start.x + drift * 0.5, y: start.y - rise * 0.55)
        let end = CGPoint(x: start.x + drift, y: start.y - rise)
        keyframes(layer, "position",
                  [NSValue(cgPoint: start), NSValue(cgPoint: mid),
                   NSValue(cgPoint: end)],
                  [0, 0.55, 1], duration: 1.0, delay: delay)
        keyframes(layer, "opacity", [0, 1, 1, 0], [0, 0.18, 0.72, 1],
                  duration: 1.0, delay: delay)
        keyframes(layer, "transform.rotation.z",
                  [-0.35, 0.35], [0, 1], duration: 1.0, delay: delay)
    }

    private func keyframes(_ layer: CALayer, _ keyPath: String,
                           _ values: [Any], _ keyTimes: [Double],
                           duration: Double, delay: Double = 0) {
        let anim = CAKeyframeAnimation(keyPath: keyPath)
        anim.values = values
        anim.keyTimes = keyTimes.map { NSNumber(value: $0) }
        anim.duration = duration
        anim.beginTime = t0 + delay
        anim.fillMode = .both
        anim.isRemovedOnCompletion = false
        anim.timingFunctions = Array(
            repeating: CAMediaTimingFunction(name: .easeOut),
            count: max(1, values.count - 1))
        layer.add(anim, forKey: nil)
    }

    /// 确定性伪随机（同一次特效重建结果一致），返回 3 个 0..<1。
    private static func pseudoRandom(seed: Int) -> (CGFloat, CGFloat, CGFloat) {
        var state = UInt64(bitPattern: Int64(seed &* 2654435761 &+ 97))
        func next() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % 10000) / 10000.0
        }
        return (next(), next(), next())
    }
}
