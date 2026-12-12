import SwiftUI
import UIKit

/// 牌桌背景选项（v2.0.26，Hayden 要求 8 张生成图都放进去、设置中可切换）。
/// 方桌 4 张 + 椭圆桌 4 张以 .b64 资源进包（1600×900 JPEG），
/// 另保留原「经典深蓝」矢量背景。默认方桌1深蓝金边。
struct TableBackgroundOption: Identifiable {
    let id: String          // 持久化键值
    let name: String        // 设置里显示名
    let resource: String?   // Bundle 内 .b64 资源名；nil = 经典深蓝矢量背景

    static let all: [TableBackgroundOption] = [
        .init(id: "square1", name: "方桌·深蓝金边", resource: "TableBgSquare1"),
        .init(id: "square2", name: "方桌·翡翠茶馆", resource: "TableBgSquare2"),
        .init(id: "square3", name: "方桌·中国红", resource: "TableBgSquare3"),
        .init(id: "square4", name: "方桌·紫色星空", resource: "TableBgSquare4"),
        .init(id: "oval1", name: "椭圆·深蓝金边", resource: "TableBgOval1"),
        .init(id: "oval2", name: "椭圆·翡翠茶馆", resource: "TableBgOval2"),
        .init(id: "oval3", name: "椭圆·中国红", resource: "TableBgOval3"),
        .init(id: "oval4", name: "椭圆·紫色星空", resource: "TableBgOval4"),
        .init(id: "classic", name: "经典深蓝", resource: nil),
    ]

    static let defaultID = "square1"

    static func option(for id: String) -> TableBackgroundOption {
        all.first { $0.id == id } ?? all[0]
    }
}

/// 背景图解码缓存：首次用到才解码 .b64，之后常驻（每张约 100–175KB JPEG）。
enum TableBackgroundImage {
    private static var cache: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func image(for option: TableBackgroundOption) -> UIImage? {
        guard let resource = option.resource else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[resource] { return hit }
        guard let url = Bundle.main.url(forResource: resource, withExtension: "b64"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let cleaned = text.filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: cleaned),
              let image = UIImage(data: data) else {
            return nil
        }
        cache[resource] = image
        return image
    }
}

/// 牌桌全屏背景：图片铺满（aspect fill，含安全区外），叠轻微暗角保证
/// 头像/按钮/手牌/气泡在所有背景上清晰；经典深蓝走原矢量画法。
struct TableBackgroundView: View {
    let optionID: String

    var body: some View {
        let option = TableBackgroundOption.option(for: optionID)
        GeometryReader { geo in
            ZStack {
                if let uiImage = TableBackgroundImage.image(for: option) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    // 轻微整体压暗 + 四边暗角：保证金边按钮/奶油字对比度
                    Color.black.opacity(0.10)
                    RadialGradient(
                        colors: [Color.clear, Color.black.opacity(0.30)],
                        center: .center,
                        startRadius: min(geo.size.width, geo.size.height) * 0.42,
                        endRadius: max(geo.size.width, geo.size.height) * 0.72)
                } else {
                    // 经典深蓝（原背景）
                    Theme.tableGradient
                    Ellipse()
                        .fill(RadialGradient(
                            colors: [Theme.felt.opacity(0.95), Color.clear],
                            center: .center, startRadius: 20, endRadius: 520))
                        .padding(.horizontal, 60)
                        .padding(.vertical, 40)
                    Ellipse()
                        .strokeBorder(Theme.gold.opacity(0.28), lineWidth: 1.5)
                        .padding(.horizontal, 90)
                        .padding(.vertical, 56)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
    }
}
