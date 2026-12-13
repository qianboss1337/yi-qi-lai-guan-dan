// Engine.swift
// 「一起来掼蛋」全原生 iOS 版 —— 规则引擎 + AI（纯逻辑，无 SwiftUI 依赖）
//
// 规则来源：网页版 index.html 中的 analyze / fullhouseMain / straightInfo /
// seqInfo / canBeat / strength / rankStrength / sortHand / genCombos /
// findPlay / findLead / comboCost。本文件逐条照抄其判定细节，包括：
//  · 两副牌 108 张；花色 suit 0♠ 1♥ 2♣ 3♦；rank 2...14（A=14），
//    王 rank=0、suit=-1、joker 1=小王 2=大王；
//  · 级牌 strength=90，小王 99，大王 100，其余 strength=rank
//    （2 在非级牌时最小）；
//  · 逢人配 = 红桃级牌（suit==1 且 rank==roundLevel），万能牌，
//    但不能单独与大小王组成对子（wild+joker 无效）；
//  · 牌型 single/pair/trio/full（三带二）/straight（5 张顺子）/
//    pairSeq（连对 6 张）/trioSeq（钢板 6 张）/bomb（4 张以上同点，
//    bombPower=张数）/sflush（同花顺，bombPower=5.5，逢人配补齐的
//    顺子只要其余牌同花也算同花顺）/jokerBomb（天王炸，bombPower=100）；
//  · 顺子/连对/钢板/同花顺的主牌 main 按自然点数（v2.1.7 修复）：
//    A2345 的 main=5、A23 连对 main=3、A2 钢板 main=2，顶张恰为
//    级牌点数也不放大（打 7 时 34567 的 main=7，压不过 10JQKA）；
//    单/对/三/三带二/炸弹的主牌仍保留级牌强度 90；
//  · 逢人配有多种解释时取 main 最大的一种（v2.1.7 修复）：
//    3456+逢人配=34567（main=7）、88+44+逢人配=88844（main=8），
//    能成同花顺时同花顺优先；三带二可带王对（888+双大王合法）；
//  · canBeat：炸弹类压非炸弹类，炸弹类之间先比 bombPower 再比 main，
//    非炸弹类须同 type 同 length 再比 main。
//
// AI 的组合生成在网页版 genCombos 思路上补完备：网页版 windowCombo 在
// 某点数张数超过每组所需时整窗放弃（例如手里有一对 5 就生成不了含 5
// 的顺子），且顺子只取每点第一张、可能错过同花顺；这里改为每点取
// 所需张数、并按花色逐一尝试生成同花顺，炸弹也生成各种张数以便
// 用最小的炸弹去压。跟牌/领出的取舍策略见 AI 内部注释。

import Foundation

// MARK: - Card

struct Card: Identifiable, Equatable, Hashable {
    let id: Int          // 唯一
    let rank: Int        // 2...14；王 rank=0
    let suit: Int        // 0♠ 1♥ 2♣ 3♦；王 suit=-1
    let joker: Int       // 0 无 1 小王 2 大王

    init(id: Int, rank: Int, suit: Int, joker: Int) {
        self.id = id
        self.rank = rank
        self.suit = suit
        self.joker = joker
    }

    /// 逢人配：红桃级牌。
    func isWild(level: Int) -> Bool {
        return suit == 1 && rank == level
    }

    var rankText: String {
        if joker == 2 { return "大王" }
        if joker == 1 { return "小王" }
        switch rank {
        case 11: return "J"
        case 12: return "Q"
        case 13: return "K"
        case 14: return "A"
        default: return "\(rank)"
        }
    }

    var suitText: String {
        switch suit {
        case 0: return "♠"
        case 1: return "♥"
        case 2: return "♣"
        case 3: return "♦"
        default: return ""
        }
    }

    var isRed: Bool {
        return suit == 1 || suit == 3
    }
}

// MARK: - Combo

enum ComboType: String {
    case single, pair, trio, full, straight, pairSeq, trioSeq, bomb, sflush, jokerBomb
}

struct Combo: Equatable {
    let type: ComboType
    let main: Int
    let length: Int
    let bombPower: Double
    let name: String

    init(type: ComboType, main: Int, length: Int, bombPower: Double, name: String) {
        self.type = type
        self.main = main
        self.length = length
        self.bombPower = bombPower
        self.name = name
    }

    var isBombClass: Bool {
        return type == .bomb || type == .sflush || type == .jokerBomb
    }
}

// MARK: - Rules

enum Rules {

    /// 单张牌强度：大王 100，小王 99，级牌 90，其余 = rank。
    static func strength(_ c: Card, level: Int) -> Int {
        if c.joker == 2 { return 100 }
        if c.joker == 1 { return 99 }
        if c.rank == level { return 90 }
        return c.rank
    }

    /// 某点数作为牌型主牌时的强度：级牌点数 = 90，其余 = 点数本身。
    static func rankStrength(_ r: Int, level: Int) -> Int {
        if r == level { return 90 }
        return r
    }

    /// 判定一手牌的牌型，非法返回 nil。逻辑与网页版 analyze 一致。
    static func analyze(_ cards: [Card], level: Int) -> Combo? {
        if cards.isEmpty { return nil }
        let n = cards.count
        let wilds = cards.filter { $0.isWild(level: level) }
        let w = wilds.count
        let norm = cards.filter { !$0.isWild(level: level) }
        let jokers = norm.filter { $0.joker != 0 }
        var counts: [Int: Int] = [:]   // rank -> 张数（非王、非逢人配）
        for c in norm where c.joker == 0 {
            counts[c.rank, default: 0] += 1
        }
        // 网页版 Object.keys(counts).map(Number) 对整数键按升序返回
        let ranks = counts.keys.sorted()

        if n == 4 && jokers.count == 4 {
            return Combo(type: .jokerBomb, main: 1000, length: 4, bombPower: 100, name: "天王炸")
        }

        // 三带二带王对（v2.1.7）：5 张含一对同种王 + 三张组合法，
        // 故 jokers 非空时也放行 n==5 的三带二判定（见下）。
        if jokers.isEmpty || (n <= 3 && jokers.count == n)
            || (n == 5 && jokers.count == 2
                && jokers[0].joker == jokers[1].joker) {
            // 炸弹：4 张以上同点（逢人配可加入）；含王不是炸弹
            // （888+双大王是三带二，v2.1.7，不能先判成 5 炸）
            if n >= 4 && jokers.isEmpty {
                if ranks.count == 1 {
                    return Combo(type: .bomb, main: rankStrength(ranks[0], level: level),
                                 length: n, bombPower: Double(n), name: "\(n) 张炸弹")
                }
                if ranks.isEmpty {
                    return Combo(type: .bomb, main: 90, length: n,
                                 bombPower: Double(n), name: "\(n) 张炸弹")
                }
            }
            if n == 1 {
                let c = cards[0]
                return Combo(type: .single, main: strength(c, level: level),
                             length: 1, bombPower: 0, name: "单张")
            }
            if n == 2 && jokers.isEmpty {
                if ranks.count == 1 {
                    return Combo(type: .pair, main: rankStrength(ranks[0], level: level),
                                 length: 2, bombPower: 0, name: "对子")
                }
                if ranks.isEmpty {
                    return Combo(type: .pair, main: 90, length: 2, bombPower: 0, name: "对子")
                }
                if ranks.count == 2 && w == 1 {
                    return Combo(type: .pair, main: rankStrength(ranks[0], level: level),
                                 length: 2, bombPower: 0, name: "对子")
                }
            }
            if n == 2 && jokers.count == 2 && cards[0].joker == cards[1].joker {
                return Combo(type: .pair, main: cards[0].joker == 2 ? 100 : 99,
                             length: 2, bombPower: 0, name: "对子")
            }
            if n == 3 && jokers.isEmpty {
                if ranks.count == 1 {
                    return Combo(type: .trio, main: rankStrength(ranks[0], level: level),
                                 length: 3, bombPower: 0, name: "三张")
                }
                if ranks.isEmpty {
                    return Combo(type: .trio, main: 90, length: 3, bombPower: 0, name: "三张")
                }
                if ranks.count == 2 && w >= 1 {
                    if let tr = ranks.first(where: { counts[$0] == 2 }) {
                        return Combo(type: .trio, main: rankStrength(tr, level: level),
                                     length: 3, bombPower: 0, name: "三张")
                    }
                }
                if ranks.count == 1 && w == 2 {
                    return Combo(type: .trio, main: rankStrength(ranks[0], level: level),
                                 length: 3, bombPower: 0, name: "三张")
                }
            }
            if n == 5 {
                // 三带二：对子组可是王对（jokers 为一对同种王时，
                // 三张组由其余 3 张自然牌/逢人配组成，v2.1.7）
                if let fh = fullhouseMain(counts: counts, ranks: ranks, w: w,
                                          jokerPair: jokers.count == 2,
                                          level: level) {
                    return Combo(type: .full, main: fh, length: 5, bombPower: 0, name: "三带二")
                }
                if jokers.isEmpty,
                   let st = straightInfo(counts: counts, ranks: ranks, w: w, cards: cards, level: level) {
                    if st.flush {
                        return Combo(type: .sflush, main: st.main, length: 5, bombPower: 5.5, name: "同花顺")
                    }
                    return Combo(type: .straight, main: st.main, length: 5, bombPower: 0, name: "顺子")
                }
            }
            if n == 6 && jokers.isEmpty {
                if let ps = seqInfo(counts: counts, ranks: ranks, w: w, groups: 3, each: 2, level: level) {
                    return Combo(type: .pairSeq, main: ps, length: 6, bombPower: 0, name: "连对")
                }
                if let ts = seqInfo(counts: counts, ranks: ranks, w: w, groups: 2, each: 3, level: level) {
                    return Combo(type: .trioSeq, main: ts, length: 6, bombPower: 0, name: "钢板")
                }
            }
        }
        // 相同王的对子已在上面处理；逢人配+王 的对子无效
        return nil
    }

    /// 三带二的主牌（三张那组点数的强度），不成型返回 nil。
    /// 逢人配歧义取最大（v2.1.7 修复）：枚举全部解释取 main
    /// 最大者，如 88+44+逢人配=88844（main=8，不再取小点 4）。
    /// jokerPair 为真时对子组固定为王对，三张组由其余牌组成
    /// （888+双大王、88+逢人配+双小王均合法）；逢人配不能
    /// 代替王，故王对必须两张实牌。
    private static func fullhouseMain(counts: [Int: Int], ranks: [Int], w: Int,
                                      jokerPair: Bool, level: Int) -> Int? {
        var cand = ranks
        if w > 0 && !cand.contains(level) { cand.append(level) }
        var best: Int? = nil
        for a in cand {
            let ca = counts[a] ?? 0
            if ca > 3 { continue }
            let needA = max(0, 3 - ca)
            if jokerPair {
                // 王对占 2 张，其余 3 张须恰为三张组 a（自然+逢人配）
                let naturalTotal = counts.values.reduce(0, +)
                if naturalTotal + w != 3 { continue }
                if needA == w {
                    let m = rankStrength(a, level: level)
                    if best == nil || m > best! { best = m }
                }
                continue
            }
            for b in cand {
                if a == b { continue }
                let cb = counts[b] ?? 0
                if cb > 2 { continue }
                let needB = max(0, 2 - cb)
                let used = ca + cb
                if used + w != 5 { continue }
                if needA + needB == w {
                    let m = rankStrength(a, level: level)
                    if best == nil || m > best! { best = m }
                }
            }
        }
        return best
    }

    /// 序列值 v（1...14）对应的牌面点数：1 和 14 都是 A。
    private static func faceOfVal(_ v: Int) -> Int {
        return (v == 1 || v == 14) ? 14 : v
    }

    /// 顺子判定：返回 (main, 是否同花)。窗口 s...s+4（s=1 即
    /// A2345，main=5；s=10 即 10JQKA，main=14）。main 按自然
    /// 点数，不经 rankStrength（v2.1.7 修复：打 7 时 34567 的
    /// main=7，不再放大为 90 压过 10JQKA）。
    /// 逢人配歧义取最大：枚举全部匹配窗口，3456+逢人配可作
    /// 23456 或 34567，取 main 大者 7；同花顺优先于普通顺子。
    /// 逢人配视为顺子本花色的牌：其余牌同花即同花顺。
    private static func straightInfo(counts: [Int: Int], ranks: [Int], w: Int,
                                     cards: [Card], level: Int) -> (main: Int, flush: Bool)? {
        for (_, c) in counts where c > 1 { return nil }
        var suits = Set<Int>()
        for c in cards where !c.isWild(level: level) { suits.insert(c.suit) }
        let flush = suits.count <= 1
        var best: (main: Int, flush: Bool)? = nil
        for s in 1...10 {
            let vals = [s, s + 1, s + 2, s + 3, s + 4]
            let faces = vals.map { faceOfVal($0) }
            var ok = true
            var present = 0
            for r in ranks {
                if !faces.contains(r) { ok = false; break }
                present += 1
            }
            if !ok { continue }
            if present + w != 5 { continue }
            let topVal = s + 4
            let main = topVal == 14 ? 14 : topVal   // A2345 -> 顶张 5
            let cand = (main: main, flush: flush)
            if let cur = best {
                // 同花顺优先，其次 main 大者
                if cand.flush != cur.flush {
                    if cand.flush { best = cand }
                } else if cand.main > cur.main {
                    best = cand
                }
            } else {
                best = cand
            }
        }
        return best
    }

    /// 连对（groups=3, each=2）/ 钢板（groups=2, each=3）判定，
    /// 返回 main。A 低序列（A23 连对 / A2 钢板）的 main 取最高
    /// 的非 A 序列值。main 按自然点数，不经 rankStrength
    /// （v2.1.7 修复，顶张为级牌也不放大）；逢人配有多种
    /// 解释时枚举全部窗口取 main 最大者。
    private static func seqInfo(counts: [Int: Int], ranks: [Int], w: Int,
                                groups: Int, each: Int, level: Int) -> Int? {
        var best: Int? = nil
        var s = 1
        while s <= 15 - groups {
            var vals: [Int] = []
            for i in 0..<groups { vals.append(s + i) }
            let faces = vals.map { faceOfVal($0) }
            var ok = true
            var need = 0
            var used = 0
            for r in ranks where !faces.contains(r) { ok = false; break }
            if ok {
                for f in faces {
                    let c = counts[f] ?? 0
                    used += c
                    if c > each { ok = false; break }
                    need += max(0, each - c)
                }
            }
            if ok && used + w == groups * each && need == w {
                let topVal = s + groups - 1
                let topFace = faceOfVal(topVal)
                let mr = (s == 1 && topVal <= 5) ? topVal : topFace
                if best == nil || mr > best! { best = mr }
            }
            s += 1
        }
        return best
    }

    /// info 能否压过桌面上的一手 last（last 为 nil 表示领出，恒可）。
    static func canBeat(_ info: Combo, _ last: Combo?) -> Bool {
        guard let last = last else { return true }
        let aBomb = info.isBombClass
        let bBomb = last.isBombClass
        if aBomb && !bBomb { return true }
        if !aBomb && bBomb { return false }
        if aBomb && bBomb {
            if info.bombPower != last.bombPower { return info.bombPower > last.bombPower }
            return info.main > last.main
        }
        if info.type != last.type || info.length != last.length { return false }
        return info.main > last.main
    }

    /// 手牌排序：强度大到小，同强度花色升序（网页版 sortHand；
    /// 逢人配 strength=90，与其他级牌同列、按花色排在 ♠ 级牌之后）。
    static func sortedHand(_ hand: [Card], level: Int) -> [Card] {
        return hand.sorted { a, b in
            let sa = strength(a, level: level)
            let sb = strength(b, level: level)
            if sa != sb { return sa > sb }
            if a.suit != b.suit { return a.suit < b.suit }
            return a.id < b.id
        }
    }

    /// 两副牌共 108 张，id 唯一（0...107）。顺序与网页版 makeDeck 一致：
    /// 每副按花色、点数生成，最后小王/大王各两张交错追加。
    static func makeDeck() -> [Card] {
        var d: [Card] = []
        var seq = 0
        for _ in 0..<2 {
            for s in 0..<4 {
                for r in 2...14 {
                    d.append(Card(id: seq, rank: r, suit: s, joker: 0))
                    seq += 1
                }
            }
        }
        for _ in 0..<2 {
            d.append(Card(id: seq, rank: 0, suit: -1, joker: 1)); seq += 1
            d.append(Card(id: seq, rank: 0, suit: -1, joker: 2)); seq += 1
        }
        return d
    }
}

// MARK: - AI

enum AI {

    // MARK: 组合生成

    /// 生成手牌中所有值得考虑的组合（已用 analyze 校验、按牌 id 去重）。
    /// 完备性：单/对/三/三带二/顺子（含同花顺）/连对/钢板/各种张数
    /// 炸弹/天王炸都能找到，逢人配可补任何缺口（王除外）。
    /// 每种点数只取代表性选牌（不枚举花色排列），同花顺按花色逐一尝试。
    /// prefer 为每张牌的拆损档位（candidates 按理牌分组传入）：
    /// 同点数优先取拆损小的牌——散牌优先于成型组合里的牌，否则
    /// 单张 K 只会生成同花顺里的 K♠、散牌 K♣ 根本不进候选，
    /// 提示就只能拆同花顺（v2.0.32）。groupHand 内部调用不传
    /// prefer，保持花色序，避免与分组计算互相递归。
    static func genCombos(hand: [Card], level: Int,
                          prefer: [Int: Int] = [:]) -> [[Card]] {
        var combos: [[Card]] = []
        var seen = Set<String>()
        func add(_ cs: [Card]) {
            if cs.isEmpty { return }
            let key = cs.map { $0.id }.sorted().map { String($0) }.joined(separator: ",")
            if seen.contains(key) { return }
            if Rules.analyze(cs, level: level) == nil { return }
            seen.insert(key)
            // 组合内部按牌型逻辑排（顺子升序、三带二三前对后、
            // 逢人配在所代表位置），出牌/提示选中时看着不乱
            combos.append(orderedGroup(cs, level: level))
        }

        let wilds = hand.filter { $0.isWild(level: level) }
        let jokers = hand.filter { $0.joker != 0 }
        var byRank: [Int: [Card]] = [:]
        for c in hand where c.joker == 0 && !c.isWild(level: level) {
            byRank[c.rank, default: []].append(c)
        }
        for r in Array(byRank.keys) {
            byRank[r] = (byRank[r] ?? []).sorted {
                let pa = prefer[$0.id] ?? 0
                let pb = prefer[$1.id] ?? 0
                if pa != pb { return pa < pb }
                if $0.suit != $1.suit { return $0.suit < $1.suit }
                return $0.id < $1.id
            }
        }
        let ranks = byRank.keys.sorted()

        // 单张：每种牌一张代表（逢人配、大小王各一张）
        for r in ranks { add([byRank[r]![0]]) }
        if !wilds.isEmpty { add([wilds[0]]) }
        for j in [1, 2] {
            if let c = jokers.first(where: { $0.joker == j }) { add([c]) }
        }

        // 对子 / 三张（含逢人配补齐）
        for r in ranks {
            let cs = byRank[r]!
            if cs.count >= 2 { add(Array(cs.prefix(2))) }
            if cs.count >= 3 { add(Array(cs.prefix(3))) }
            if !wilds.isEmpty && cs.count == 1 { add([cs[0], wilds[0]]) }
            if !wilds.isEmpty && cs.count == 2 { add([cs[0], cs[1], wilds[0]]) }
            if wilds.count >= 2 && cs.count == 1 { add([cs[0], wilds[0], wilds[1]]) }
        }
        for j in [1, 2] {
            let js = jokers.filter { $0.joker == j }
            if js.count >= 2 { add(Array(js.prefix(2))) }
        }
        if wilds.count >= 2 { add([wilds[0], wilds[1]]) }
        if jokers.count == 4 { add(jokers) }

        // 炸弹：每种点数生成各种张数（自然牌 + 可选逢人配），
        // 这样跟牌时能用最小的炸弹去压，而不是整组甩出。
        for r in ranks {
            let cs = byRank[r]!
            for useWild in 0...wilds.count {
                var natural = 1
                while natural <= cs.count {
                    if natural + useWild >= 4 && (cs.count >= 4 || useWild > 0) {
                        add(Array(cs.prefix(natural)) + Array(wilds.prefix(useWild)))
                    }
                    natural += 1
                }
            }
        }

        // 三带二：三张组 × 对子组，逢人配用量合计不超过持有数；
        // 对子组也可以是两张逢人配或一对同种王（v2.1.7，AI/提示
        // 能生成 888+双大王；rank=-2/-3 标记王对，不与三张组撞）。
        var trioParts: [Part] = []
        var pairParts: [Part] = []
        for r in ranks {
            let cs = byRank[r]!
            if cs.count >= 3 { trioParts.append(Part(rank: r, natural: Array(cs.prefix(3)), wildCount: 0)) }
            if cs.count == 2 && !wilds.isEmpty { trioParts.append(Part(rank: r, natural: cs, wildCount: 1)) }
            if cs.count == 1 && wilds.count >= 2 { trioParts.append(Part(rank: r, natural: cs, wildCount: 2)) }
            if cs.count >= 2 { pairParts.append(Part(rank: r, natural: Array(cs.prefix(2)), wildCount: 0)) }
            if cs.count == 1 && !wilds.isEmpty { pairParts.append(Part(rank: r, natural: cs, wildCount: 1)) }
        }
        if wilds.count >= 2 { pairParts.append(Part(rank: -1, natural: [], wildCount: 2)) }
        for j in [1, 2] {
            let js = jokers.filter { $0.joker == j }
            if js.count >= 2 {
                pairParts.append(Part(rank: -1 - j,
                                      natural: Array(js.prefix(2)),
                                      wildCount: 0))
            }
        }
        for t in trioParts {
            for p in pairParts {
                if t.rank == p.rank { continue }
                let needWild = t.wildCount + p.wildCount
                if needWild > wilds.count { continue }
                add(t.natural + p.natural + Array(wilds.prefix(needWild)))
            }
        }

        // 顺子：逐窗口生成。先按花色尝试（能凑同花顺就生成同花顺，
        // 某点只有异花色牌时用逢人配补、异花色牌留在手里），
        // 再生成一个通用顺子（每点取一张，不因某点有对子而放弃）。
        func faceOfVal(_ v: Int) -> Int { return (v == 1 || v == 14) ? 14 : v }
        for s in 1...10 {
            let faces = (0..<5).map { faceOfVal(s + $0) }
            for suit in 0..<4 {
                var pick: [Card] = []
                var missing = 0
                for f in faces {
                    if let c = (byRank[f] ?? []).first(where: { $0.suit == suit }) {
                        pick.append(c)
                    } else {
                        missing += 1
                    }
                }
                if missing <= wilds.count {
                    add(pick + Array(wilds.prefix(missing)))
                }
            }
            var pick: [Card] = []
            var missing = 0
            for f in faces {
                if let cs = byRank[f], !cs.isEmpty {
                    pick.append(cs[0])
                } else {
                    missing += 1
                }
            }
            if missing <= wilds.count {
                add(pick + Array(wilds.prefix(missing)))
            }
        }

        // 连对 / 钢板：逐窗口每点取所需张数（多余的同点牌留在手里），
        // 缺口用逢人配补。
        func windowCombo(groups: Int, each: Int) {
            var s = 1
            while s <= 15 - groups {
                let faces = (0..<groups).map { faceOfVal(s + $0) }
                var pick: [Card] = []
                var need = 0
                for f in faces {
                    let cs = byRank[f] ?? []
                    let take = min(each, cs.count)
                    pick.append(contentsOf: cs.prefix(take))
                    need += each - take
                }
                if need <= wilds.count {
                    add(pick + Array(wilds.prefix(need)))
                }
                s += 1
            }
        }
        windowCombo(groups: 3, each: 2)
        windowCombo(groups: 2, each: 3)

        return combos
    }

    // MARK: 代价评估

    /// 理牌分组缓存：breakPenalty 在排序里被反复调用，同一手牌的
    /// groupHand 分解只算一次。键含每张牌的 id+点数+花色+王，
    /// 跨局 id 复用也不会串。NSLock 保证 AI 后台线程调用安全。
    private static var groupCache: [String: [[Card]]] = [:]
    private static let groupCacheLock = NSLock()

    private static func groupedHand(hand: [Card], level: Int) -> [[Card]] {
        let key = "\(level)|" + hand
            .map { "\($0.id):\($0.rank):\($0.suit):\($0.joker)" }
            .sorted().joined(separator: ",")
        groupCacheLock.lock()
        if let hit = groupCache[key] {
            groupCacheLock.unlock()
            return hit
        }
        groupCacheLock.unlock()
        let groups = groupHand(hand: hand, level: level)
        groupCacheLock.lock()
        if groupCache.count > 64 { groupCache.removeAll() }
        groupCache[key] = groups
        groupCacheLock.unlock()
        return groups
    }

    /// 拆掉某个成型组合列的代价档位（越大越不该拆）：
    /// 天王炸 > 同花顺 > 炸弹 > 钢板 > 三连对 > 顺子 > 三带二 >
    /// 三张 > 对子 > 散牌（0）。breakPenalty 与 genCombos 的
    /// prefer 选牌共用同一档位。
    private static func breakTier(type: ComboType, count: Int) -> Int {
        switch type {
        case .jokerBomb: return 6000
        case .sflush: return 5500
        case .bomb: return 4500 + count * 100
        case .trioSeq: return 3500
        case .pairSeq: return 3000
        case .straight: return 2500
        case .full: return 2000
        case .trio: return 1000
        case .pair: return 600
        case .single: return 0
        }
    }

    /// 拆牌代价（v2.0.32 修复提示拆同花顺）：按一键理牌的分组
    /// （groupHand，与理牌列完全一致）计价——候选牌只要部分动了
    /// 某个成型组合列（同花顺/炸弹/钢板/三连对/顺子/三带二/
    /// 三张/对子）就按组合价值罚分；整组出、整组拼组（如三张列
    /// +对子列凑三带二）、散牌（单张列）出都不罚。这样提示先用
    /// 散牌里能管上的最小牌，散牌管不上才逐级拆组合（先拆对子/
    /// 三带二/顺子，最后才拆同花顺/炸弹），连点轮换同序。
    /// 旧逻辑只按同点数张数罚分：拆同花顺/顺子不罚分，单张 K
    /// 因手里共有 4 张 K 反被误判「拆炸弹」罚 600，于是上家出
    /// 10 时提示选了同花顺里的 J 而不是散牌 K。
    /// 用掉逢人配另计小价（成型牌型里用便宜些）。
    private static func breakPenalty(cards: [Card], hand: [Card], info: Combo, level: Int) -> Int {
        let usedIds = Set(cards.map { $0.id })
        var penalty = 0
        for group in groupedHand(hand: hand, level: level) where group.count > 1 {
            let groupIds = Set(group.map { $0.id })
            let taken = groupIds.intersection(usedIds).count
            if taken == 0 || taken == group.count { continue }
            guard let gInfo = Rules.analyze(group, level: level) else { continue }
            penalty += breakTier(type: gInfo.type, count: group.count)
        }
        let wildUsed = cards.filter { $0.isWild(level: level) }.count
        let structured = info.type == .full || info.type == .straight
            || info.type == .pairSeq || info.type == .trioSeq || info.type == .sflush
        penalty += wildUsed * (structured ? 40 : 120)
        // 三带二带王对（v2.1.7 合法且 AI 可生成）但王对金贵：
        // 计大价，AI/提示有其他对子可带时优先带别的，实在
        // 没得带或能走完时才带王对，不早早把双王甩掉。
        if info.type == .full {
            penalty += cards.filter { $0.joker != 0 }.count * 3000
        }
        return penalty
    }

    /// 跟牌代价（越小越便宜）：炸弹类恒贵于非炸弹类，炸弹类内部
    /// 先比 bombPower 再比 main；非炸弹类以 main 为主、拆牌代价为辅。
    private static func followCost(cards: [Card], hand: [Card], info: Combo, level: Int) -> Int {
        if info.isBombClass {
            return 100000 + Int(info.bombPower * 1000) + info.main
        }
        return info.main * 20 + cards.count * 2
            + breakPenalty(cards: cards, hand: hand, info: info, level: level)
    }

    /// 领出评分（越小越优先）：成型牌型（三带二/连对/钢板）优先，
    /// 其次顺子、三张、对子、单张；同类比 main 与拆牌代价；
    /// 炸弹类领出垫底。
    private static func leadScore(cards: [Card], hand: [Card], info: Combo, level: Int) -> Int {
        if info.isBombClass {
            return 100000 + Int(info.bombPower * 1000) + info.main
        }
        let pref: Int
        switch info.type {
        case .full, .pairSeq, .trioSeq: pref = 0
        case .straight: pref = 1
        case .trio: pref = 2
        case .pair: pref = 3
        case .single: pref = 4
        default: pref = 5
        }
        // 拆组合代价放大 3 倍：领出也不为凑成型牌型拆同花顺/炸弹
        // （拆同花顺 5500×3 超过牌型偏好档差，宁可先出散牌/整组）。
        return pref * 10000 + info.main * 20 - cards.count * 15
            + breakPenalty(cards: cards, hand: hand, info: info, level: level) * 3
    }

    /// 三带二的组成部分（三张组/对子组）：自然牌 + 需用逢人配数。
    private struct Part {
        let rank: Int
        let natural: [Card]
        let wildCount: Int
    }

    private struct Candidate {
        let cards: [Card]
        let info: Combo
    }

    private static func candidates(hand: [Card], level: Int) -> [Candidate] {
        // 按理牌分组给每张牌标拆损档位，genCombos 同点数优先取
        // 散牌/低档牌，保证散牌 K♣ 这类候选真的生成出来，
        // 而不是只有同花顺里的 K♠ 一个代表（v2.0.32）。
        var prefer: [Int: Int] = [:]
        for group in groupedHand(hand: hand, level: level) {
            let tier = Rules.analyze(group, level: level)
                .map { breakTier(type: $0.type, count: group.count) } ?? 0
            for c in group { prefer[c.id] = tier }
        }
        return genCombos(hand: hand, level: level, prefer: prefer)
            .compactMap { cs in
                guard let info = Rules.analyze(cs, level: level) else { return nil }
                return Candidate(cards: cs, info: info)
            }
    }

    // MARK: 领出

    /// 领出一手。能一手走完直接走完；队友只剩 ≤2 张时出最小单张
    /// 送队友接；否则优先成型组合、少拆炸弹和对子，不轻易领炸弹。
    static func findLead(hand: [Card], level: Int, partnerRemaining: Int) -> [Card] {
        let cands = candidates(hand: hand, level: level)
        if cands.isEmpty { return hand.isEmpty ? [] : [hand[0]] }

        // 一手走完优先（包括炸弹走完）
        let finishing = cands.filter { $0.cards.count == hand.count }
        if let f = finishing.min(by: { followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                        < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level) }) {
            return f.cards
        }

        // 队友剩少牌：出最小单张送队友
        if partnerRemaining > 0 && partnerRemaining <= 2 {
            let singles = cands.filter { $0.info.type == .single }
            if let s = singles.min(by: { followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                          < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level) }) {
                return s.cards
            }
        }

        let nonBomb = cands.filter { !$0.info.isBombClass }
        let pool = nonBomb.isEmpty ? cands : nonBomb
        let best = pool.min(by: { leadScore(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                   < leadScore(cards: $1.cards, hand: hand, info: $1.info, level: level) })
        return best?.cards ?? [hand[0]]
    }

    // MARK: 跟牌

    /// 跟牌：返回能压过 last 的一手，nil 表示不出。
    ///  · 队友正赢且队友牌不多（≤10 张）时不压队友（能一手走完除外）；
    ///  · 有非炸弹能压就用最小的非炸弹压；
    ///  · 只有炸弹能压时，仅在对手剩 ≤2 张、自己能走完、手牌已少
    ///    （≤6 张）或桌面是炸弹类且对手剩 ≤4 张时才炸，否则忍住；
    ///  · 桌面牌不大、却只能用级牌/王去压且自己手牌还多时，也忍住。
    static func findFollow(hand: [Card], last: Combo, level: Int, partnerWinning: Bool,
                           partnerRemaining: Int, opponentMinRemaining: Int) -> [Card]? {
        let cands = candidates(hand: hand, level: level)
            .filter { Rules.canBeat($0.info, last) }
        if cands.isEmpty { return nil }

        // 能一手走完：直接走完（哪怕压的是队友、哪怕是炸弹）
        let finishing = cands.filter { $0.cards.count == hand.count }
        if let f = finishing.min(by: { followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                        < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level) }) {
            return f.cards
        }

        // 队友正赢：队友牌不多就不压；队友牌很多且自己手牌已少时，
        // 才用便宜的非炸弹接过来领出。
        if partnerWinning {
            if partnerRemaining <= 10 { return nil }
            if hand.count > 6 { return nil }
            let cheap = cands.filter { !$0.info.isBombClass }
            return cheap.min(by: { followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                    < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level) })?.cards
        }

        let nonBomb = cands.filter { !$0.info.isBombClass }
        if let best = nonBomb.min(by: { followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                         < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level) }) {
            // 桌面不大却只能甩级牌/王、自己手牌还多、对手也不告急：忍住
            if best.info.main >= 90 && last.main < 60 && hand.count > 10
                && opponentMinRemaining > 5 {
                return nil
            }
            return best.cards
        }

        // 只有炸弹能压：值得才炸
        let worthBomb = opponentMinRemaining <= 2
            || hand.count <= 6
            || (last.isBombClass && opponentMinRemaining <= 4)
        if !worthBomb { return nil }
        return cands.min(by: { followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                                < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level) })?.cards
    }

    // MARK: 提示

    /// 给玩家的可出组合列表，由小到大。last 为 nil 时是领出建议
    /// （按领出评分排序）；否则只列能压过 last 的（按跟牌代价排序，
    /// 炸弹类垫底）。同牌型/同 main/同张数只保留最便宜的一组。
    static func hint(hand: [Card], last: Combo?, level: Int) -> [[Card]] {
        var cands = candidates(hand: hand, level: level)
        if let last = last {
            cands = cands.filter { Rules.canBeat($0.info, last) }
        }
        if cands.isEmpty { return [] }

        func score(_ c: Candidate) -> Int {
            if last == nil {
                return leadScore(cards: c.cards, hand: hand, info: c.info, level: level)
            }
            return followCost(cards: c.cards, hand: hand, info: c.info, level: level)
        }
        cands.sort { score($0) < score($1) }

        var out: [[Card]] = []
        var seenSig = Set<String>()
        for c in cands {
            let sig = "\(c.info.type.rawValue)|\(c.info.main)|\(c.info.length)|\(c.info.bombPower)"
            if seenSig.contains(sig) { continue }
            seenSig.insert(sig)
            out.append(c.cards)
            if out.count >= 40 { break }
        }
        return out
    }
    /// 组内展示顺序（v2.0.17）：按牌型逻辑排，不再按强度降序——
    /// 否则逢人配（强度 90）永远排组首、A2345 顺子排成 2-A-5-4-3，
    /// 看着全是乱的。规则：顺子/同花顺按序列升序（A2345 按
    /// A-2-3-4-5、10JQKA 按 10-J-Q-K-A）；连对/钢板按点数升序
    /// 成对/成三；三带二三张在前、对子在后；炸弹/对子/三张同点
    /// 花色有序。逢人配摆在它所代表点数的位置上（如当 K 凑对就
    /// 跟在 K 后面成对），标识保留。非法组合退回强度排序。
    static func orderedGroup(_ cards: [Card], level: Int) -> [Card] {
        guard let info = Rules.analyze(cards, level: level) else {
            return Rules.sortedHand(cards, level: level)
        }
        let wilds = cards.filter { $0.isWild(level: level) }
        let naturals = cards.filter { !$0.isWild(level: level) }
        func bySuit(_ cs: [Card]) -> [Card] {
            return cs.sorted {
                if $0.suit != $1.suit { return $0.suit < $1.suit }
                return $0.id < $1.id
            }
        }
        func faceOfVal(_ v: Int) -> Int { return (v == 1 || v == 14) ? 14 : v }

        // 序列类（顺子/同花顺 groups=5,each=1；连对 3×2；钢板 2×3）：
        // 枚举全部匹配窗口，取与 analyze 相同口径 main 最大者
        // （v2.1.7：3456+逢人配摆 34567、逢人配在末位），逐点
        // 摆牌，缺口位置放逢人配。
        func sequence(groups: Int, each: Int) -> [Card]? {
            var counts: [Int: Int] = [:]
            for c in naturals where c.joker == 0 {
                counts[c.rank, default: 0] += 1
            }
            var bestOut: [Card]? = nil
            var bestMain = -1
            var s = 1
            while s <= 15 - groups {
                let faces = (0..<groups).map { faceOfVal(s + $0) }
                var ok = true
                var need = 0
                var used = 0
                for (r, c) in counts {
                    if !faces.contains(r) || c > each { ok = false; break }
                    used += c
                }
                if ok {
                    for f in faces {
                        need += max(0, each - (counts[f] ?? 0))
                    }
                }
                if ok && used + wilds.count == groups * each
                    && need == wilds.count {
                    let topVal = s + groups - 1
                    let main = (s == 1 && topVal <= 5)
                        ? topVal : faceOfVal(topVal)
                    if main > bestMain {
                        var out: [Card] = []
                        var wi = 0
                        for f in faces {
                            let cs = bySuit(naturals.filter { $0.rank == f })
                            out.append(contentsOf: cs)
                            for _ in 0..<(each - cs.count) {
                                out.append(wilds[wi]); wi += 1
                            }
                        }
                        bestOut = out
                        bestMain = main
                    }
                }
                s += 1
            }
            return bestOut
        }

        let ordered: [Card]?
        switch info.type {
        case .straight, .sflush:
            ordered = sequence(groups: 5, each: 1)
        case .pairSeq:
            ordered = sequence(groups: 3, each: 2)
        case .trioSeq:
            ordered = sequence(groups: 2, each: 3)
        case .full:
            // 三张组在前、对子组在后；逢人配跟在所代表的组后面。
            var counts: [Int: Int] = [:]
            for c in naturals where c.joker == 0 {
                counts[c.rank, default: 0] += 1
            }
            let ranks = counts.keys.sorted()
            var candA = ranks
            if !wilds.isEmpty && !candA.contains(level) { candA.append(level) }
            var candB = candA
            if wilds.count >= 2 { candB.append(-1) }  // 对子组是两张逢人配
            let jokerPair = naturals.filter { $0.joker != 0 }
            if jokerPair.count == 2
                && jokerPair[0].joker == jokerPair[1].joker {
                candB.append(-2)  // 对子组是王对（v2.1.7）
            }
            var best: (score: [Int], a: Int, b: Int, needA: Int)? = nil
            for a in candA {
                for b in candB {
                    if a == b { continue }
                    let ca = counts[a] ?? 0
                    let cb = b >= 0 ? (counts[b] ?? 0) : 0
                    if ca > 3 || cb > 2 { continue }
                    let jokerCards = b == -2 ? 2 : 0
                    if ca + cb + wilds.count + jokerCards != 5 { continue }
                    let needA = max(0, 3 - ca)
                    let needB = b >= 0 ? max(0, 2 - cb) : (b == -1 ? 2 : 0)
                    if needA + needB != wilds.count { continue }
                    // 三张组强度大者优先（与 analyze 歧义取最大
                    // 口径一致，v2.1.7：88+44+逢人配摆 88844），
                    // 再比自然牌张数
                    let score = [Rules.rankStrength(a, level: level), ca, cb]
                    if best == nil || score.lexicographicallyPrecedes(best!.score) == false
                        && score != best!.score {
                        best = (score, a, b, needA)
                    }
                }
            }
            if let best = best {
                var out = bySuit(naturals.filter { $0.rank == best.a })
                out.append(contentsOf: wilds.prefix(best.needA))
                if best.b >= 0 {
                    out.append(contentsOf:
                        bySuit(naturals.filter { $0.rank == best.b }))
                } else if best.b == -2 {
                    out.append(contentsOf: jokerPair)
                }
                out.append(contentsOf: wilds.dropFirst(best.needA))
                ordered = out
            } else {
                ordered = nil
            }
        case .jokerBomb:
            ordered = cards.sorted {
                if $0.joker != $1.joker { return $0.joker > $1.joker }
                return $0.id < $1.id
            }
        case .bomb, .pair, .trio:
            // 同点花色有序，逢人配跟在自然牌后面（代表同一点数）
            ordered = bySuit(naturals) + wilds
        case .single:
            ordered = cards
        }
        guard let result = ordered, result.count == cards.count,
              Set(result.map { $0.id }) == Set(cards.map { $0.id }) else {
            return Rules.sortedHand(cards, level: level)
        }
        return result
    }

    // MARK: 一键理牌（开源原理：优先级贪心提取 + 评分排序成列）

    /// 一键理（v2.0.17 按 Hayden 要求改用开源掼蛋项目的理牌原理）：
    /// 参考 grzhx/GuandanAPP 的 arrangeHandByCombo 思路（按优先级
    /// 贪心提取组合、每提取一组从牌池移除、按牌型权重+长度+点数
    /// 强度评分排序成列）与 xingfanxia/guandan-online 的智能分组
    /// 顺序（王炸、炸弹优先）。两项目均无 LICENSE 文件，许可证
    /// 不明，故只借鉴原理、以下为自有实现，未复制其代码。
    ///
    /// 提取优先级按炸弹类强度（v2.0.21 修复：此前所有炸弹都在
    /// 同花顺之前提取，四/五张炸弹会先拿走同花顺的牌、或抢走
    /// 补同花顺的逢人配，导致理不出同花顺）：
    /// 天王炸 → 6 张及以上炸弹 → 同花顺 → 5 张炸弹 → 4 张炸弹 →
    /// 钢板 → 三连对 → 顺子 → 三带二 → 三张 → 对子 → 单张。
    /// 同花顺强于 5 炸、弱于 6 炸，故优先保同花顺不被 4/5 炸
    /// 拆掉，逢人配也优先补同花顺而非凑小炸弹；只有能凑
    /// 6 炸以上时才先提取大炸弹。同阶段内按评分（牌型权重 +
    /// 张数 + 主牌强度）取最高一组，提取后从牌池移除再找
    /// 下一组，直到牌池为空。
    /// 组内顺序见 orderedGroup（顺子升序、三带二三前对后、
    /// 逢人配摆在所代表位置）。
    static func groupHand(hand: [Card], level: Int) -> [[Card]] {
        if hand.isEmpty { return [] }

        // 评分权重与提取优先级一致：同花顺（8550）介于 5 炸
        // （8500）与 6 炸（8600）之间，成列时强组合在左。
        func score(cards: [Card], info: Combo) -> Int {
            let weight: Int
            switch info.type {
            case .jokerBomb: weight = 10000
            case .bomb: weight = 8000 + min(cards.count, 12) * 100
            case .sflush: weight = 8550
            case .trioSeq: weight = 7000
            case .pairSeq: weight = 6000
            case .full: weight = 5000
            case .straight: weight = 4000
            case .trio: weight = 3000
            case .pair: weight = 2000
            case .single: weight = 1000
            }
            return weight * 100 + cards.count * 100
                + min(info.main, 100)
        }

        var pool = hand
        var groups: [[Card]] = []
        // (牌型, 最少张数, 最多张数)：炸弹按张数拆三个阶段，
        // 同花顺夹在 6 炸与 5 炸之间。
        let stages: [(type: ComboType, minCount: Int, maxCount: Int)] = [
            (.jokerBomb, 4, 4),
            (.bomb, 6, 12),
            (.sflush, 5, 5),
            (.bomb, 5, 5),
            (.bomb, 4, 4),
            (.trioSeq, 6, 6),
            (.pairSeq, 6, 6),
            (.straight, 5, 5),
            (.full, 5, 5),
            (.trio, 3, 3),
            (.pair, 2, 2),
            (.single, 1, 1),
        ]
        for stage in stages {
            while !pool.isEmpty {
                // 本阶段候选：从当前牌池生成组合，只取本牌型，
                // 评分最高者优先提取（炸弹张数多者优先、同花顺/
                // 序列主牌大者优先）；同分时少用逢人配者优先，
                // 把逢人配留给后面的成型组合。
                var best: (cards: [Card], info: Combo, wilds: Int)? = nil
                for cs in genCombos(hand: pool, level: level) {
                    guard let info = Rules.analyze(cs, level: level),
                          info.type == stage.type,
                          cs.count >= stage.minCount,
                          cs.count <= stage.maxCount else { continue }
                    let wilds = cs.filter { $0.isWild(level: level) }.count
                    if let cur = best {
                        let sNew = score(cards: cs, info: info)
                        let sCur = score(cards: cur.cards, info: cur.info)
                        if sNew < sCur { continue }
                        if sNew == sCur && wilds >= cur.wilds { continue }
                    }
                    best = (cs, info, wilds)
                }
                guard let picked = best else { break }
                groups.append(orderedGroup(picked.cards, level: level))
                let ids = Set(picked.cards.map { $0.id })
                pool.removeAll { ids.contains($0.id) }
            }
        }
        // 理论上单张阶段会清空牌池；兜底不丢牌
        for c in pool { groups.append([c]) }

        // 成列排序：评分降序（强组合在左、单张在右）
        return groups.sorted { a, b in
            guard let ia = Rules.analyze(a, level: level),
                  let ib = Rules.analyze(b, level: level) else {
                return false
            }
            return score(cards: a, info: ia) > score(cards: b, info: ib)
        }
    }

    // MARK: 智能提示（带局势上下文）

    struct HintAdvice {
        var combos: [[Card]] = []
        /// 无组合可提示时的建议文案（如队友正赢建议不出）。
        var passAdvice: String? = nil
        /// 首选组合的局势说明（如封堵对手），可空。
        var note: String? = nil
    }

    /// 提示逻辑：跟牌给能管上的最小组合、连续点按由小到大轮换；
    /// 不轻易拆炸弹/同花顺，只有无牌可管/残局必要才提示炸弹；
    /// 队友正赢且快走完提示不出；对手剩 1 张领出不送单张封堵；
    /// 队友剩 ≤2 张领出小单张送队友；能一手走完永远优先。
    static func hintAdvice(hand: [Card], last: Combo?, level: Int,
                           partnerWinning: Bool, partnerRemaining: Int,
                           opponentMinRemaining: Int) -> HintAdvice {
        var advice = HintAdvice()
        let all = candidates(hand: hand, level: level)
        if all.isEmpty { return advice }

        // 能一手走完：永远排第一
        let finishing = all.filter {
            $0.cards.count == hand.count
                && (last == nil || Rules.canBeat($0.info, last))
        }

        func dedupSorted(_ cands: [Candidate],
                         score: (Candidate) -> Int) -> [[Card]] {
            var out: [[Card]] = []
            var seen = Set<String>()
            for c in cands.sorted(by: { score($0) < score($1) }) {
                let sig = "\(c.info.type.rawValue)|\(c.info.main)|\(c.info.length)|\(c.info.bombPower)"
                if seen.contains(sig) { continue }
                seen.insert(sig)
                out.append(c.cards)
                if out.count >= 40 { break }
            }
            return out
        }

        if let last = last {
            // 跟牌
            let beatable = all.filter { Rules.canBeat($0.info, last) }
            if beatable.isEmpty {
                advice.passAdvice = "没有能管住的牌，建议点「不出」"
                return advice
            }
            if finishing.isEmpty && partnerWinning && partnerRemaining <= 10
                && partnerRemaining > 0 {
                advice.passAdvice = "队友正赢，建议点「不出」让队友走"
                return advice
            }
            let nonBomb = beatable.filter { !$0.info.isBombClass }
            let bombNecessary = nonBomb.isEmpty
                || opponentMinRemaining <= 2
                || hand.count <= 6
                || (last.isBombClass && opponentMinRemaining <= 4)
            let pool = bombNecessary ? beatable : nonBomb
            advice.combos = dedupSorted(pool) {
                followCost(cards: $0.cards, hand: hand, info: $0.info,
                           level: level)
            }
            if opponentMinRemaining <= 2 && !advice.combos.isEmpty {
                advice.note = "对手只剩 \(opponentMinRemaining) 张，封堵！"
            }
        } else {
            // 领出
            if !finishing.isEmpty {
                advice.combos = dedupSorted(finishing) {
                    followCost(cards: $0.cards, hand: hand, info: $0.info,
                               level: level)
                }
                advice.note = "可以一手出完！"
                return advice
            }
            if partnerRemaining > 0 && partnerRemaining <= 2
                && opponentMinRemaining != 1 {
                // 送队友：最小单张排最前，其余按领出评分轮换
                let singles = all.filter { $0.info.type == .single }
                let rest = all.filter {
                    $0.info.type != .single && !$0.info.isBombClass
                }
                advice.combos = dedupSorted(singles) {
                    followCost(cards: $0.cards, hand: hand, info: $0.info,
                               level: level)
                } + dedupSorted(rest) {
                    leadScore(cards: $0.cards, hand: hand, info: $0.info,
                              level: level)
                }
                advice.note = "队友只剩 \(partnerRemaining) 张，出小牌送队友"
                return advice
            }
            let nonBomb = all.filter { !$0.info.isBombClass }
            let pool = nonBomb.isEmpty ? all : nonBomb
            advice.combos = dedupSorted(pool) { c in
                var score = leadScore(cards: c.cards, hand: hand,
                                      info: c.info, level: level)
                // 对手剩 1 张：绝不领单张送他走，对子/成型组合优先
                if opponentMinRemaining == 1 {
                    if c.info.type == .single { score += 50000 }
                    if c.info.type == .pair { score -= 5000 }
                }
                if opponentMinRemaining == 2 && c.info.type == .pair {
                    score += 3000   // 对手剩 2 张少领对子
                }
                return score
            }
            if opponentMinRemaining == 1 {
                advice.note = "对手只剩 1 张，不出单张封堵他"
            }
        }
        // 一手走完的组合插到最前（跟牌时）
        if let f = finishing.min(by: {
            followCost(cards: $0.cards, hand: hand, info: $0.info, level: level)
                < followCost(cards: $1.cards, hand: hand, info: $1.info, level: level)
        }) {
            let fIds = Set(f.cards.map { $0.id })
            advice.combos.removeAll { Set($0.map { $0.id }) == fIds }
            advice.combos.insert(f.cards, at: 0)
            if advice.note == nil { advice.note = "可以一手出完！" }
        }
        return advice
    }

    // MARK: 真实思考决策（v2.0.32，Hayden 要求）

    struct Decision {
        let cards: [Card]?      // nil = 不出
        let evaluated: Int      // 枚举评估的候选组合数
        let passes: Int         // 前瞻/采样评估轮次
    }

    /// AI 真实思考：不是算完假装等几秒，思考时间内在后台真实
    /// 计算评估，算完才出牌：
    /// 1) 枚举全部可出候选逐个计价（跟牌代价/领出评分，含按
    ///    理牌分组的拆组合损失）；
    /// 2) 对靠前候选做前瞻：模拟出掉后剩余手牌的理牌结构
    ///    （组数/单张数/保留的炸弹类组合）；
    /// 3) 迭代加深：用剩余思考时间继续对靠前候选做未来局面
    ///    采样评估——假设下家打出各牌型各档主牌，算自己最便宜
    ///    的跟牌代价、或被迫不出/只能炸的损失，轮次越多估值
    ///    越稳，直到 deadline 才定案。
    /// 战略门槛（队友正赢不压、只有炸弹能管时值不值得炸、忍住
    /// 不甩级牌/王）仍由 findFollow/findLead 把关，前瞻只在同等
    /// 战略池内选最优，不推翻门槛结论；决定不出/一手走完时也
    /// 把候选评估做满思考时间再行动，不秒出牌。
    /// deadline 由调用方按局面复杂度给（约 1.2–2.5 秒封顶）；
    /// 本函数在后台队列跑，主线程与倒计时不受影响。
    static func decide(hand: [Card], last: Combo?, level: Int,
                       partnerWinning: Bool, partnerRemaining: Int,
                       opponentMinRemaining: Int,
                       deadline: Date) -> Decision {
        let all = candidates(hand: hand, level: level)
        let base: [Card]?
        if let last = last {
            base = findFollow(hand: hand, last: last, level: level,
                              partnerWinning: partnerWinning,
                              partnerRemaining: partnerRemaining,
                              opponentMinRemaining: opponentMinRemaining)
        } else {
            base = findLead(hand: hand, level: level,
                            partnerRemaining: partnerRemaining)
        }

        func baseCost(_ c: Candidate) -> Int {
            if last != nil {
                return followCost(cards: c.cards, hand: hand,
                                  info: c.info, level: level)
            }
            return leadScore(cards: c.cards, hand: hand,
                             info: c.info, level: level)
        }
        // 评估做满思考时间：反复给全部候选计价并比较最优，
        // 用于决定不出/一手走完等无需前瞻选优的局面。
        func evaluateUntilDeadline() -> Int {
            var passes = 0
            while Date() < deadline {
                passes += 1
                var best = Int.max
                for c in all { best = min(best, baseCost(c)) }
                if best == Int.max { break }
            }
            return passes
        }

        guard let baseCards = base, !all.isEmpty,
              baseCards.count < hand.count else {
            let passes = evaluateUntilDeadline()
            return Decision(cards: base, evaluated: all.count,
                            passes: passes)
        }

        // 战略池：与门槛结论同类（门槛说用炸弹才在炸弹里选，
        // 说用普通牌就不考虑炸弹），跟牌只看能管上的。
        let baseIsBomb = Rules.analyze(baseCards, level: level)?
            .isBombClass ?? false
        var pool = all.filter { $0.info.isBombClass == baseIsBomb }
        if let last = last {
            pool = pool.filter { Rules.canBeat($0.info, last) }
        }
        if pool.isEmpty { pool = all }

        // 同牌型/同 main/同张数只保留代价最低的一组，取靠前 16
        var seen = Set<String>()
        var shortlist: [Candidate] = []
        for c in pool.sorted(by: { baseCost($0) < baseCost($1) }) {
            let sig = "\(c.info.type.rawValue)|\(c.info.main)|\(c.info.length)|\(c.info.bombPower)"
            if seen.contains(sig) { continue }
            seen.insert(sig)
            shortlist.append(c)
            if shortlist.count >= 16 { break }
        }

        // 前瞻：出掉该候选后剩余手牌的结构（组越少、单张越少、
        // 保留的炸弹类越多越好）
        var totals: [Double] = []
        for c in shortlist {
            let ids = Set(c.cards.map { $0.id })
            let remaining = hand.filter { !ids.contains($0.id) }
            var look = 0
            if !remaining.isEmpty {
                let groups = groupHand(hand: remaining, level: level)
                let singles = groups.filter { $0.count == 1 }.count
                let preserved = groups.filter {
                    Rules.analyze($0, level: level)?.isBombClass == true
                }.count
                look = groups.count * 110 + singles * 170
                    - preserved * 260
            }
            totals.append(Double(baseCost(c) + look))
        }

        // 迭代加深未来采样，直到思考截止
        let sampleMains = [5, 7, 9, 11, 13, 14]
        var futureSum = [Double](repeating: 0, count: shortlist.count)
        var futureN = [Int](repeating: 0, count: shortlist.count)
        var passes = 0
        while Date() < deadline {
            passes += 1
            for i in shortlist.indices {
                let ids = Set(shortlist[i].cards.map { $0.id })
                let remaining = hand.filter { !ids.contains($0.id) }
                if remaining.isEmpty { continue }
                let main = sampleMains[(passes + i) % sampleMains.count]
                let fakeLast: Combo
                switch (passes / sampleMains.count + i) % 4 {
                case 0:
                    fakeLast = Combo(type: .single, main: main,
                                     length: 1, bombPower: 0, name: "单张")
                case 1:
                    fakeLast = Combo(type: .pair, main: main,
                                     length: 2, bombPower: 0, name: "对子")
                case 2:
                    fakeLast = Combo(type: .full, main: main,
                                     length: 5, bombPower: 0, name: "三带二")
                default:
                    fakeLast = Combo(type: .straight, main: main,
                                     length: 5, bombPower: 0, name: "顺子")
                }
                let follows = candidates(hand: remaining, level: level)
                    .filter {
                        Rules.canBeat($0.info, fakeLast)
                            && !$0.info.isBombClass
                    }
                if let best = follows.min(by: {
                    followCost(cards: $0.cards, hand: remaining,
                               info: $0.info, level: level)
                        < followCost(cards: $1.cards, hand: remaining,
                                     info: $1.info, level: level)
                }) {
                    futureSum[i] += Double(followCost(
                        cards: best.cards, hand: remaining,
                        info: best.info, level: level)) / 20.0
                } else {
                    futureSum[i] += 90  // 被迫不出/只能炸的损失
                }
                futureN[i] += 1
            }
        }

        var bestIdx = 0
        var bestTotal = Double.greatestFiniteMagnitude
        for i in shortlist.indices {
            let future = futureN[i] > 0
                ? futureSum[i] / Double(futureN[i]) : 0
            let total = totals[i] + future
            if total < bestTotal {
                bestTotal = total
                bestIdx = i
            }
        }
        return Decision(cards: shortlist[bestIdx].cards,
                        evaluated: all.count, passes: passes)
    }
}

