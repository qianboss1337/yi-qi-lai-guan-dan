import SwiftUI
import UIKit

/// 全局配色：深蓝金边牌桌风格（液态玻璃只在设置页，牌桌按钮一律深蓝金边）。
enum Theme {
    static let navyDeep = Color(red: 0.02, green: 0.05, blue: 0.12)
    static let navy = Color(red: 0.04, green: 0.10, blue: 0.22)
    static let navyLight = Color(red: 0.10, green: 0.19, blue: 0.38)
    static let felt = Color(red: 0.03, green: 0.16, blue: 0.18)
    static let gold = Color(red: 0.98, green: 0.72, blue: 0.18)
    static let goldLight = Color(red: 1.0, green: 0.87, blue: 0.48)
    static let goldDark = Color(red: 0.72, green: 0.50, blue: 0.12)
    static let cream = Color(red: 1.0, green: 0.97, blue: 0.90)
    static let cardRed = Color(red: 0.85, green: 0.10, blue: 0.16)
    static let cardBlack = Color(red: 0.08, green: 0.10, blue: 0.16)

    static var tableGradient: LinearGradient {
        LinearGradient(colors: [navyLight, navy, navyDeep],
                       startPoint: .top, endPoint: .bottom)
    }
    static var goldGradient: LinearGradient {
        LinearGradient(colors: [goldLight, gold, goldDark],
                       startPoint: .top, endPoint: .bottom)
    }
    static var goldBorder: LinearGradient {
        LinearGradient(colors: [goldLight, goldDark, goldLight],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// 深蓝金边普通按钮（牌桌右上角/操作排用，绝不用液态玻璃）。
struct NavyGoldButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var glow: Bool = false      // 金边微光（花色按钮有同花顺时，v2.0.22）
    var dimmed: Bool = false    // 灰色置灰（花色按钮无同花顺时，v2.0.22）
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(prominent ? Color(red: 0.25, green: 0.15, blue: 0.0)
                                       : Theme.goldLight)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(prominent
                          ? AnyShapeStyle(Theme.goldGradient)
                          : dimmed
                          ? AnyShapeStyle(LinearGradient(
                                colors: [Color(red: 0.13, green: 0.15, blue: 0.19),
                                         Color(red: 0.08, green: 0.09, blue: 0.12)],
                                startPoint: .top, endPoint: .bottom))
                          : AnyShapeStyle(LinearGradient(
                                colors: [Theme.navyLight, Theme.navy],
                                startPoint: .top, endPoint: .bottom))))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(dimmed
                                  ? AnyShapeStyle(Color(red: 0.35, green: 0.38, blue: 0.43).opacity(0.7))
                                  : AnyShapeStyle(Theme.goldBorder),
                                  lineWidth: glow ? 1.6 : 1.2))
            .shadow(color: glow ? Theme.gold.opacity(0.55) : .black.opacity(0.45),
                    radius: glow ? 7 : 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
    }
}

/// Hayden 原小丑图：Bundle 内 JokerBig.b64 / JokerSmall.b64（文本 base64 jpeg）。
/// 解码后缓存；资源缺失时返回 nil，牌面回退文字「大王/小王」。
enum JokerImage {
    static let big: UIImage? = load("JokerBig")
    static let small: UIImage? = load("JokerSmall")

    private static func load(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "b64"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let cleaned = text.filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return UIImage(data: data)
    }
}

/// 通用牌面（不依赖 Card 构造方式，首页漂浮牌也用它）。
/// joker: 0 普通牌 / 1 小王 / 2 大王。levelBadge: 级牌或逢人配角标文字。
struct CardFaceView: View, Equatable {
    var rankText: String
    var suitText: String
    var isRed: Bool
    var joker: Int = 0
    var width: CGFloat = 54
    var selected: Bool = false
    var levelBadge: String? = nil
    /// 轻量模式（发牌动画用）：纯色填充、无阴影，避免每帧
    /// 大量移动牌的离屏阴影/渐变重绘造成掉帧。
    var flat: Bool = false

    private var height: CGFloat { width * 1.42 }
    private var ink: Color { isRed ? Theme.cardRed : Theme.cardBlack }
    private var cornerRadius: CGFloat { max(4, width * 0.12) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(flat ? AnyShapeStyle(Color.white)
                           : AnyShapeStyle(LinearGradient(
                                colors: [Color.white,
                                         Color(red: 0.96, green: 0.94, blue: 0.88)],
                                startPoint: .top, endPoint: .bottom)))
            if joker != 0 {
                jokerFace
            } else {
                normalFace
            }
            if let badge = levelBadge {
                Text(badge)
                    .font(.system(size: max(8, width * 0.20), weight: .heavy))
                    .foregroundStyle(Color(red: 0.30, green: 0.18, blue: 0.0))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Theme.goldGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.goldDark, lineWidth: 0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .topTrailing)
                    .padding(width * 0.05)
            }
        }
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                // v2.0.23：暖灰金边代替黑描边，阴影柔和不发黑，
                // 与发牌飞行牌边缘一致（首页漂浮/出牌同此）
                .strokeBorder(selected ? Theme.gold
                                       : Theme.goldDark.opacity(0.38),
                              lineWidth: selected ? 2.4 : 0.8))
        .shadow(color: flat ? .clear
                            : (selected ? Theme.gold.opacity(0.65)
                                        : Theme.navyDeep.opacity(0.35)),
                radius: flat ? 0 : (selected ? 7 : 3), y: flat ? 0 : 2)
    }

    private var normalFace: some View {
        ZStack {
            VStack(spacing: -width * 0.04) {
                Text(rankText)
                    .font(.system(size: width * 0.34, weight: .heavy, design: .rounded))
                Text(suitText)
                    .font(.system(size: width * 0.30))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, width * 0.09)
            .padding(.top, width * 0.05)

            Text(suitText)
                .font(.system(size: width * 0.62))
                .foregroundStyle(ink.opacity(0.92))
                .offset(x: width * 0.10, y: height * 0.16)
        }
    }

    @ViewBuilder
    private var jokerFace: some View {
        let image = joker == 2 ? JokerImage.big : JokerImage.small
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            // 左上角小字标注，图片上也看得清大小王
            Text(joker == 2 ? "大王" : "小王")
                .font(.system(size: max(8, width * 0.19), weight: .heavy))
                .foregroundStyle(joker == 2 ? Theme.goldLight : Color.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.black.opacity(0.62), in: Capsule())
                .overlay(Capsule().strokeBorder(
                    joker == 2 ? Theme.gold : Color.white.opacity(0.7), lineWidth: 0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(width * 0.05)
        } else {
            // 兜底：无图时文字牌面
            VStack(spacing: width * 0.06) {
                Text(joker == 2 ? "大" : "小")
                    .font(.system(size: width * 0.44, weight: .black))
                Text("王")
                    .font(.system(size: width * 0.44, weight: .black))
                Text(joker == 2 ? "JOKER" : "joker")
                    .font(.system(size: width * 0.16, weight: .bold))
            }
            .foregroundStyle(joker == 2 ? Theme.cardRed : Theme.cardBlack)
        }
    }
}

/// 单张牌视图。levelRank 为本局级牌点数（2...14），用于角标：
/// 红桃级牌 = 逢人配，其余级牌标「级」。
struct CardView: View, Equatable {
    var card: Card
    var width: CGFloat = 54
    var selected: Bool = false
    var levelRank: Int? = nil
    var flat: Bool = false
    var dimmed: Bool = false  // 单张牌自身变暗，不套整条覆盖带

    private var badge: String? {
        guard let level = levelRank, card.joker == 0, card.rank == level else {
            return nil
        }
        return card.suit == 1 ? "配" : "级"
    }

    var body: some View {
        CardFaceView(rankText: card.rankText,
                     suitText: card.suitText,
                     isRed: card.isRed,
                     joker: card.joker,
                     width: width,
                     selected: selected,
                     levelBadge: badge,
                     flat: flat)
            // 托管只轻微变暗：饱和接近正常、亮度小幅下调，
            // 不再重度置灰——重度置灰时整排牌顶对齐看起来
            // 像一条灰色覆盖带（Hayden 截图反馈）
            .saturation(dimmed ? 0.78 : 1.0)
            .brightness(dimmed ? -0.07 : 0)
    }
}

/// 牌背（v2.0.24）：经典白边框 + 亮宝蓝面板 + 金框。
/// 旧版深蓝渐变到近黑、内金框离边缘远，中间一圈近黑带
/// 被 Hayden 看成黑边；与发牌预渲染牌背同规格。
struct CardBackView: View, Equatable {
    var width: CGFloat = 34
    var flat: Bool = false
    private var height: CGFloat { width * 1.42 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: max(3, width * 0.12))
                .fill(Color(red: 0.98, green: 0.96, blue: 0.90))
            RoundedRectangle(cornerRadius: max(2, width * 0.08))
                .fill(LinearGradient(
                    colors: [Color(red: 0.18, green: 0.36, blue: 0.68),
                             Color(red: 0.10, green: 0.22, blue: 0.50)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: max(2, width * 0.08))
                        .strokeBorder(Theme.gold, lineWidth: 1.2))
                .padding(width * 0.07)
            Image(systemName: "diamond.fill")
                .font(.system(size: width * 0.34))
                .foregroundStyle(Theme.goldLight)
        }
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: max(3, width * 0.12))
                .strokeBorder(Theme.gold, lineWidth: 1.4))
        .shadow(color: flat ? .clear : Theme.navy.opacity(0.30),
                radius: flat ? 0 : 2.5, y: flat ? 0 : 1.5)
    }
}


/// AI 真人头像（v2.0.29）：Bundle 内 Avatar*.b64（256×256 JPEG
/// 文本 base64），首次用到解码并缓存；缺失返回 nil 回退首字徽章。
enum AvatarImage {
    private static var cache: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func image(_ resource: String) -> UIImage? {
        if resource.isEmpty { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[resource] { return hit }
        guard let url = Bundle.main.url(forResource: resource,
                                        withExtension: "b64"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let data = Data(base64Encoded: text.trimmingCharacters(
                  in: .whitespacesAndNewlines)),
              let img = UIImage(data: data) else { return nil }
        cache[resource] = img
        return img
    }
}
