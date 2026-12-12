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
//  · 顺子/连对/钢板的主牌 main 按网页版 seqInfo/straightInfo 逻辑：
//    A2345 的 main=5、A23 连对 main=3、A2 钢板 main=2，且 main 恰为
//    级牌点数时经 rankStrength 放大为 90；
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

        if jokers.isEmpty || (n <= 3 && jokers.count == n) {
            // 炸弹：4 张以上同点（逢人配可加入）
            if n >= 4 {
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
            if n == 5 && jokers.isEmpty {
                if let fh = fullhouseMain(counts: counts, ranks: ranks, w: w, level: level) {
                    return Combo(type: .full, main: fh, length: 5, bombPower: 0, name: "三带二")
                }
                if let st = straightInfo(counts: counts, ranks: ranks, w: w, cards: cards, level: level) {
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
    /// 候选顺序与网页版一致：ranks 升序，级牌点数（若可用逢人配凑）
    /// 追加在最后；先命中的三张组决定 main（例如 88+44+逢人配时
    /// 先命中三张组为 4，main=4）。
    private static func fullhouseMain(counts: [Int: Int], ranks: [Int], w: Int, level: Int) -> Int? {
        var cand = ranks
        if w > 0 && !cand.contains(level) { cand.append(level) }
        for a in cand {
            for b in cand {
                if a == b { continue }
                let needA = max(0, 3 - (counts[a] ?? 0))
                let needB = max(0, 2 - (counts[b] ?? 0))
                let used = (counts[a] ?? 0) + (counts[b] ?? 0)
                if used + w != 5 { continue }
                if needA + needB == w { return rankStrength(a, level: level) }
            }
        }
        return nil
    }

    /// 序列值 v（1...14）对应的牌面点数：1 和 14 都是 A。
    private static func faceOfVal(_ v: Int) -> Int {
        return (v == 1 || v == 14) ? 14 : v
    }

    /// 顺子判定：返回 (main, 是否同花)。窗口 s...s+4（s=1 即 A2345，
    /// main=5；s=10 即 10JQKA，main=14），main 再经 rankStrength。
    /// 逢人配视为顺子本花色的牌：其余牌同花即同花顺。
    private static func straightInfo(counts: [Int: Int], ranks: [Int], w: Int,
                                     cards: [Card], level: Int) -> (main: Int, flush: Bool)? {
        for (_, c) in counts where c > 1 { return nil }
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
            var suits = Set<Int>()
            for c in cards where !c.isWild(level: level) { suits.insert(c.suit) }
            let flush = suits.count <= 1
            return (main: rankStrength(main, level: level), flush: flush)
        }
        return nil
    }

    /// 连对（groups=3, each=2）/ 钢板（groups=2, each=3）判定，
    /// 返回 main 强度。A 低序列（A23 连对 / A2 钢板）的 main 取
    /// 最高的非 A 序列值，再经 rankStrength。
    private static func seqInfo(counts: [Int: Int], ranks: [Int], w: Int,
                                groups: Int, each: Int, level: Int) -> Int? {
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
                return rankStrength(mr, level: level)
            }
            s += 1
        }
        return nil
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
    static func genCombos(hand: [Card], level: Int) -> [[Card]] {
        var combos: [[Card]] = []
        var seen = Set<String>()
        func add(_ cs: [Card]) {
            if cs.isEmpty { return }
            let key = cs.map { $0.id }.sorted().map { String($0) }.joined(separator: ",")
            if seen.contains(key) { return }
            if Rules.analyze(cs, level: level) == nil { return }
            seen.insert(key)
            combos.append(cs)
        }

        let wilds = hand.filter { $0.isWild(level: level) }
        let jokers = hand.filter { $0.joker != 0 }
        var byRank: [Int: [Card]] = [:]
        for c in hand where c.joker == 0 && !c.isWild(level: level) {
            byRank[c.rank, default: []].append(c)
        }
        for r in Array(byRank.keys) {
            byRank[r] = (byRank[r] ?? []).sorted { $0.suit < $1.suit }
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
        // 对子组也可以是两张逢人配。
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

    /// 拆牌代价：动了成型结构要付的代价（拆炸弹最贵，其次拆三张/对子；
    /// 用掉逢人配也计价，成型牌型里用逢人配便宜些）。
    private static func breakPenalty(cards: [Card], hand: [Card], info: Combo, level: Int) -> Int {
        var handCount: [Int: Int] = [:]
        for c in hand where c.joker == 0 && !c.isWild(level: level) {
            handCount[c.rank, default: 0] += 1
        }
        var usedCount: [Int: Int] = [:]
        var wildUsed = 0
        for c in cards {
            if c.isWild(level: level) {
                wildUsed += 1
            } else if c.joker == 0 {
                usedCount[c.rank, default: 0] += 1
            }
        }
        var penalty = 0
        for (r, u) in usedCount {
            let c = handCount[r] ?? 0
            if c >= 4 && u < c && !info.isBombClass {
                penalty += 600          // 拆炸弹
            } else if c == 3 && u < 3 {
                penalty += (u == 1 ? 90 : 50)
            } else if c == 2 && u == 1 {
                penalty += 70           // 拆对子
            }
        }
        let structured = info.type == .full || info.type == .straight
            || info.type == .pairSeq || info.type == .trioSeq || info.type == .sflush
        penalty += wildUsed * (structured ? 40 : 120)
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
        return pref * 10000 + info.main * 20 - cards.count * 15
            + breakPenalty(cards: cards, hand: hand, info: info, level: level)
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
        return genCombos(hand: hand, level: level).compactMap { cs in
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
    // MARK: 一键理牌（最优分组搜索）

    /// 一键理：把整手牌分成牌型组合，目标组数少、单张少、好牌成型，
    /// 不乱拆炸弹，逢人配分配到最能成型的组合。
    /// 搜索：以最强的一张为锚，枚举包含它的候选组合递归 + 记忆化，
    /// 代价函数惩罚拆炸弹/拆三张/拆对子与浪费逢人配，奖励成型牌型。
    /// 节点数封顶防卡 UI（27 张实测毫秒级，封顶时退化为单张收尾）。
    static func groupHand(hand: [Card], level: Int) -> [[Card]] {
        if hand.isEmpty { return [] }
        var memo: [String: (cost: Int, groups: [[Card]])] = [:]
        var nodes = 0

        func groupCost(cards: [Card], info: Combo) -> Int {
            var cost = 1000
            switch info.type {
            case .single: cost += 800
            case .pair: cost += 300
            case .trio: cost += 180
            case .full: cost -= 100
            case .straight: cost -= 50
            case .pairSeq, .trioSeq: cost -= 400
            case .sflush: cost -= 400
            case .bomb: cost -= 350 + cards.count * 60
            case .jokerBomb: cost -= 600
            }
            cost += breakPenalty(cards: cards, hand: hand, info: info,
                                 level: level) * 2
            // 拆炸弹重罚：宁可多几组散牌也不把炸弹拆进小牌型
            // （代价函数否则会为了少组数把炸弹拆成三带二+顺子）
            if !info.isBombClass {
                var handCount: [Int: Int] = [:]
                for c in hand where c.joker == 0 && !c.isWild(level: level) {
                    handCount[c.rank, default: 0] += 1
                }
                var usedCount: [Int: Int] = [:]
                for c in cards where c.joker == 0 && !c.isWild(level: level) {
                    usedCount[c.rank, default: 0] += 1
                }
                for (r, u) in usedCount where (handCount[r] ?? 0) >= 4
                    && u < (handCount[r] ?? 0) {
                    cost += 6000
                }
            }
            if !info.isBombClass { cost += min(info.main, 100) }
            return cost
        }

        func solve(_ rest: [Card]) -> (cost: Int, groups: [[Card]]) {
            if rest.isEmpty { return (0, []) }
            let key = rest.map { $0.id }.sorted()
                .map { String($0) }.joined(separator: ",")
            if let hit = memo[key] { return hit }
            nodes += 1
            // 锚点：最强的一张（王/炸弹点数优先定型，剪枝效果最好）
            let anchor = rest.max {
                Rules.strength($0, level: level) < Rules.strength($1, level: level)
            }!
            var options: [[Card]] = [[anchor]]
            if nodes <= 3000 {
                for cs in genCombos(hand: rest, level: level)
                where cs.contains(where: { $0.id == anchor.id }) {
                    options.append(cs)
                }
            }
            // 去重并按本组代价升序，只试最有希望的 14 个候选
            var seen = Set<String>()
            var scored: [(cost: Int, cards: [Card])] = []
            for cs in options {
                let k = cs.map { $0.id }.sorted()
                    .map { String($0) }.joined(separator: ",")
                if seen.contains(k) { continue }
                seen.insert(k)
                guard let info = Rules.analyze(cs, level: level) else { continue }
                scored.append((groupCost(cards: cs, info: info), cs))
            }
            scored.sort { $0.cost < $1.cost }
            var best: (cost: Int, groups: [[Card]])? = nil
            for option in scored.prefix(14) {
                let ids = Set(option.cards.map { $0.id })
                let sub = solve(rest.filter { !ids.contains($0.id) })
                let total = option.cost + sub.cost
                if best == nil || total < best!.cost
                    || (total == best!.cost
                        && sub.groups.count + 1 < best!.groups.count) {
                    best = (total, [option.cards] + sub.groups)
                }
            }
            let result = best ?? (1800 * rest.count, rest.map { [$0] })
            memo[key] = result
            return result
        }

        let groups = solve(hand).groups
        // 展示顺序：天王炸/炸弹（大到小）→ 同花顺 → 钢板/连对 →
        // 三带二 → 顺子 → 三张 → 对子 → 单张；同类 main 大到小。
        func order(_ info: Combo?) -> Int {
            guard let info = info else { return 99 }
            switch info.type {
            case .jokerBomb: return 0
            case .bomb: return 1
            case .sflush: return 2
            case .trioSeq: return 3
            case .pairSeq: return 4
            case .full: return 5
            case .straight: return 6
            case .trio: return 7
            case .pair: return 8
            case .single: return 9
            }
        }
        return groups
            .map { Rules.sortedHand($0, level: level) }
            .sorted { a, b in
                let ia = Rules.analyze(a, level: level)
                let ib = Rules.analyze(b, level: level)
                if order(ia) != order(ib) { return order(ia) < order(ib) }
                let pa = ia?.bombPower ?? 0
                let pb = ib?.bombPower ?? 0
                if pa != pb { return pa > pb }
                return (ia?.main ?? 0) > (ib?.main ?? 0)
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
}

