package com.qianboss1337.yiqilaiguandan

// Engine.kt
// 「一起来掼蛋」Android 版 —— 规则引擎 + AI（纯 Kotlin 逻辑，无 Android 依赖）
//
// 由 iOS 原生版 Engine.swift 一比一移植，判定细节逐条照抄，包括：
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
//  · 顺子/连对/钢板/同花顺等序列牌型的主牌 main 按自然点数计
//    （A2345 的 main=5、A23 连对 main=3、A2 钢板 main=2），
//    即使顶张恰为级牌也不放大为 90（v1.0.1 规则修正，与 iOS 同步）；
//  · 三带二可以带王对（三张 + 两张相同王）；
//  · 逢人配有多种解释时取 main 最大的一种（如 88+44+逢人配
//    按三张 8 计、9-10-J-Q+逢人配按 9-K 顺子计）；
//  · canBeat：炸弹类压非炸弹类，炸弹类之间先比 bombPower 再比 main，
//    非炸弹类须同 type 同 length 再比 main。
//
// AI 的组合生成补完备：每点取所需张数、并按花色逐一尝试生成同花顺，
// 炸弹也生成各种张数以便用最小的炸弹去压。跟牌/领出的取舍策略见
// AI 内部注释。

// MARK: - Card

data class Card(
    val id: Int,      // 唯一
    val rank: Int,    // 2...14；王 rank=0
    val suit: Int,    // 0♠ 1♥ 2♣ 3♦；王 suit=-1
    val joker: Int    // 0 无 1 小王 2 大王
) {
    /** 逢人配：红桃级牌。 */
    fun isWild(level: Int): Boolean {
        return suit == 1 && rank == level
    }

    val rankText: String
        get() {
            if (joker == 2) return "大王"
            if (joker == 1) return "小王"
            return when (rank) {
                11 -> "J"
                12 -> "Q"
                13 -> "K"
                14 -> "A"
                else -> "$rank"
            }
        }

    val suitText: String
        get() = when (suit) {
            0 -> "♠"
            1 -> "♥"
            2 -> "♣"
            3 -> "♦"
            else -> ""
        }

    val isRed: Boolean
        get() = suit == 1 || suit == 3
}

// MARK: - Combo

enum class ComboType {
    single, pair, trio, full, straight, pairSeq, trioSeq, bomb, sflush, jokerBomb
}

data class Combo(
    val type: ComboType,
    val main: Int,
    val length: Int,
    val bombPower: Double,
    val name: String
) {
    val isBombClass: Boolean
        get() = type == ComboType.bomb || type == ComboType.sflush ||
            type == ComboType.jokerBomb
}

// MARK: - Rules

object Rules {

    /** 单张牌强度：大王 100，小王 99，级牌 90，其余 = rank。 */
    fun strength(c: Card, level: Int): Int {
        if (c.joker == 2) return 100
        if (c.joker == 1) return 99
        if (c.rank == level) return 90
        return c.rank
    }

    /** 某点数作为牌型主牌时的强度：级牌点数 = 90，其余 = 点数本身。 */
    fun rankStrength(r: Int, level: Int): Int {
        if (r == level) return 90
        return r
    }

    /** 判定一手牌的牌型，非法返回 null。逻辑与 iOS 版 analyze 一致。 */
    fun analyze(cards: List<Card>, level: Int): Combo? {
        if (cards.isEmpty()) return null
        val n = cards.size
        val wilds = cards.filter { it.isWild(level) }
        val w = wilds.size
        val norm = cards.filter { !it.isWild(level) }
        val jokers = norm.filter { it.joker != 0 }
        val counts = mutableMapOf<Int, Int>()   // rank -> 张数（非王、非逢人配）
        for (c in norm) {
            if (c.joker == 0) {
                counts[c.rank] = (counts[c.rank] ?: 0) + 1
            }
        }
        // 点数键按升序（与网页版 Object.keys(counts).map(Number) 一致）
        val ranks = counts.keys.sorted()

        if (n == 4 && jokers.size == 4) {
            return Combo(ComboType.jokerBomb, 1000, 4, 100.0, "天王炸")
        }

        // 三带二带王对：三张（逢人配可补）+ 两张相同王（v1.0.1）
        if (n == 5 && jokers.size == 2 && jokers[0].joker == jokers[1].joker) {
            val trioCards = cards.filter { it.joker == 0 }
            val trioMain = trioMainOf(trioCards, level)
            if (trioMain != null) {
                return Combo(ComboType.full, trioMain, 5, 0.0, "三带二")
            }
            return null
        }

        if (jokers.isEmpty() || (n <= 3 && jokers.size == n)) {
            // 炸弹：4 张以上同点（逢人配可加入）
            if (n >= 4) {
                if (ranks.size == 1) {
                    return Combo(
                        ComboType.bomb, rankStrength(ranks[0], level),
                        n, n.toDouble(), "$n 张炸弹"
                    )
                }
                if (ranks.isEmpty()) {
                    return Combo(
                        ComboType.bomb, 90, n,
                        n.toDouble(), "$n 张炸弹"
                    )
                }
            }
            if (n == 1) {
                val c = cards[0]
                return Combo(
                    ComboType.single, strength(c, level),
                    1, 0.0, "单张"
                )
            }
            if (n == 2 && jokers.isEmpty()) {
                if (ranks.size == 1) {
                    return Combo(
                        ComboType.pair, rankStrength(ranks[0], level),
                        2, 0.0, "对子"
                    )
                }
                if (ranks.isEmpty()) {
                    return Combo(ComboType.pair, 90, 2, 0.0, "对子")
                }
                if (ranks.size == 2 && w == 1) {
                    return Combo(
                        ComboType.pair, rankStrength(ranks[0], level),
                        2, 0.0, "对子"
                    )
                }
            }
            if (n == 2 && jokers.size == 2 && cards[0].joker == cards[1].joker) {
                return Combo(
                    ComboType.pair, if (cards[0].joker == 2) 100 else 99,
                    2, 0.0, "对子"
                )
            }
            if (n == 3 && jokers.isEmpty()) {
                if (ranks.size == 1) {
                    return Combo(
                        ComboType.trio, rankStrength(ranks[0], level),
                        3, 0.0, "三张"
                    )
                }
                if (ranks.isEmpty()) {
                    return Combo(ComboType.trio, 90, 3, 0.0, "三张")
                }
                if (ranks.size == 2 && w >= 1) {
                    val tr = ranks.firstOrNull { counts[it] == 2 }
                    if (tr != null) {
                        return Combo(
                            ComboType.trio, rankStrength(tr, level),
                            3, 0.0, "三张"
                        )
                    }
                }
                if (ranks.size == 1 && w == 2) {
                    return Combo(
                        ComboType.trio, rankStrength(ranks[0], level),
                        3, 0.0, "三张"
                    )
                }
            }
            if (n == 5 && jokers.isEmpty()) {
                val fh = fullhouseMain(counts, ranks, w, level)
                if (fh != null) {
                    return Combo(ComboType.full, fh, 5, 0.0, "三带二")
                }
                val st = straightInfo(counts, ranks, w, cards, level)
                if (st != null) {
                    if (st.second) {
                        return Combo(ComboType.sflush, st.first, 5, 5.5, "同花顺")
                    }
                    return Combo(ComboType.straight, st.first, 5, 0.0, "顺子")
                }
            }
            if (n == 6 && jokers.isEmpty()) {
                val ps = seqInfo(counts, ranks, w, groups = 3, each = 2, level = level)
                if (ps != null) {
                    return Combo(ComboType.pairSeq, ps, 6, 0.0, "连对")
                }
                val ts = seqInfo(counts, ranks, w, groups = 2, each = 3, level = level)
                if (ts != null) {
                    return Combo(ComboType.trioSeq, ts, 6, 0.0, "钢板")
                }
            }
        }
        // 相同王的对子已在上面处理；逢人配+王 的对子无效
        return null
    }

    /** 三张牌能否组成三张（含逢人配补），返回 main 强度，否则 null。 */
    private fun trioMainOf(cards: List<Card>, level: Int): Int? {
        if (cards.size != 3 || cards.any { it.joker != 0 }) return null
        val w = cards.count { it.isWild(level) }
        val naturals = cards.filter { !it.isWild(level) }
        if (naturals.isEmpty()) return 90
        val rank = naturals[0].rank
        if (naturals.any { it.rank != rank }) return null
        if (naturals.size + w != 3) return null
        return rankStrength(rank, level)
    }

    /**
     * 三带二的主牌（三张那组点数的强度），不成型返回 null。
     * 逢人配歧义取 main 最大解释（v1.0.1）：88+44+逢人配按
     * 三张 8 带对 4 计，main=8，不再取先命中的小解释。
     * 对子组也可以是两张逢人配（b = -1）。
     */
    private fun fullhouseMain(
        counts: Map<Int, Int>, ranks: List<Int>, w: Int, level: Int
    ): Int? {
        val candA = ranks.toMutableList()
        if (w > 0 && !candA.contains(level)) candA.add(level)
        val candB = candA.toMutableList()
        if (w >= 2) candB.add(-1) // 对子组为两张逢人配
        var best: Int? = null
        for (a in candA) {
            for (b in candB) {
                if (a == b) continue
                val ca = counts[a] ?: 0
                val cb = if (b >= 0) (counts[b] ?: 0) else 0
                if (ca > 3 || cb > 2) continue
                if (ca + cb + w != 5) continue
                val needA = maxOf(0, 3 - ca)
                val needB = if (b >= 0) maxOf(0, 2 - cb) else 2
                if (needA + needB != w) continue
                val main = rankStrength(a, level)
                if (best == null || main > best!!) best = main
            }
        }
        return best
    }

    /** 序列值 v（1...14）对应的牌面点数：1 和 14 都是 A。 */
    private fun faceOfVal(v: Int): Int {
        return if (v == 1 || v == 14) 14 else v
    }

    /**
     * 顺子判定：返回 (main, 是否同花)。窗口 s...s+4（s=1 即 A2345，
     * main=5；s=10 即 10JQKA，main=14）。序列牌型 main 按自然点数，
     * 顶张为级牌也不放大（v1.0.1）。逢人配有多种窗口解释时取
     * main 最大者（如 9-10-J-Q+逢人配按 9-K 计 main=13）。
     * 逢人配视为顺子本花色的牌：其余牌同花即同花顺。
     */
    private fun straightInfo(
        counts: Map<Int, Int>, ranks: List<Int>, w: Int,
        cards: List<Card>, level: Int
    ): Pair<Int, Boolean>? {
        for ((_, c) in counts) {
            if (c > 1) return null
        }
        var bestMain: Int? = null
        for (s in 1..10) {
            val vals = listOf(s, s + 1, s + 2, s + 3, s + 4)
            val faces = vals.map { faceOfVal(it) }
            var ok = true
            var present = 0
            for (r in ranks) {
                if (!faces.contains(r)) {
                    ok = false
                    break
                }
                present += 1
            }
            if (!ok) continue
            if (present + w != 5) continue
            val topVal = s + 4
            val main = if (topVal == 14) 14 else topVal   // A2345 -> 顶张 5
            if (bestMain == null || main > bestMain!!) bestMain = main
        }
        val main = bestMain ?: return null
        val suits = mutableSetOf<Int>()
        for (c in cards) {
            if (!c.isWild(level)) suits.add(c.suit)
        }
        val flush = suits.size <= 1
        return Pair(main, flush)
    }

    /**
     * 连对（groups=3, each=2）/ 钢板（groups=2, each=3）判定，
     * 返回 main（自然点数，顶张为级牌不放大，v1.0.1）。
     * A 低序列（A23 连对 / A2 钢板）的 main 取最高的非 A 序列值。
     * 逢人配歧义取 main 最大窗口。
     */
    private fun seqInfo(
        counts: Map<Int, Int>, ranks: List<Int>, w: Int,
        groups: Int, each: Int, level: Int
    ): Int? {
        var best: Int? = null
        var s = 1
        while (s <= 15 - groups) {
            val vals = mutableListOf<Int>()
            for (i in 0 until groups) vals.add(s + i)
            val faces = vals.map { faceOfVal(it) }
            var ok = true
            var need = 0
            var used = 0
            for (r in ranks) {
                if (!faces.contains(r)) {
                    ok = false
                    break
                }
            }
            if (ok) {
                for (f in faces) {
                    val c = counts[f] ?: 0
                    used += c
                    if (c > each) {
                        ok = false
                        break
                    }
                    need += maxOf(0, each - c)
                }
            }
            if (ok && used + w == groups * each && need == w) {
                val topVal = s + groups - 1
                val topFace = faceOfVal(topVal)
                val mr = if (s == 1 && topVal <= 5) topVal else topFace
                if (best == null || mr > best!!) best = mr
            }
            s += 1
        }
        return best
    }

    /** info 能否压过桌面上的一手 last（last 为 null 表示领出，恒可）。 */
    fun canBeat(info: Combo, last: Combo?): Boolean {
        if (last == null) return true
        val aBomb = info.isBombClass
        val bBomb = last.isBombClass
        if (aBomb && !bBomb) return true
        if (!aBomb && bBomb) return false
        if (aBomb && bBomb) {
            if (info.bombPower != last.bombPower) return info.bombPower > last.bombPower
            return info.main > last.main
        }
        if (info.type != last.type || info.length != last.length) return false
        return info.main > last.main
    }

    /**
     * 手牌排序：强度大到小，同强度花色升序（网页版 sortHand；
     * 逢人配 strength=90，与其他级牌同列、按花色排在 ♠ 级牌之后）。
     */
    fun sortedHand(hand: List<Card>, level: Int): List<Card> {
        return hand.sortedWith { a, b ->
            val sa = strength(a, level)
            val sb = strength(b, level)
            when {
                sa != sb -> sb.compareTo(sa)
                a.suit != b.suit -> a.suit.compareTo(b.suit)
                else -> a.id.compareTo(b.id)
            }
        }
    }

    /**
     * 两副牌共 108 张，id 唯一（0...107）。顺序与网页版 makeDeck 一致：
     * 每副按花色、点数生成，最后小王/大王各两张交错追加。
     */
    fun makeDeck(): List<Card> {
        val d = mutableListOf<Card>()
        var seq = 0
        repeat(2) {
            for (s in 0 until 4) {
                for (r in 2..14) {
                    d.add(Card(seq, r, s, 0))
                    seq += 1
                }
            }
        }
        repeat(2) {
            d.add(Card(seq, 0, -1, 1)); seq += 1
            d.add(Card(seq, 0, -1, 2)); seq += 1
        }
        return d
    }
}

// MARK: - AI

object AI {

    // MARK: 组合生成

    /**
     * 生成手牌中所有值得考虑的组合（已用 analyze 校验、按牌 id 去重）。
     * 完备性：单/对/三/三带二/顺子（含同花顺）/连对/钢板/各种张数
     * 炸弹/天王炸都能找到，逢人配可补任何缺口（王除外）。
     * 每种点数只取代表性选牌（不枚举花色排列），同花顺按花色逐一尝试。
     * prefer 为每张牌的拆损档位（candidates 按理牌分组传入）：
     * 同点数优先取拆损小的牌——散牌优先于成型组合里的牌，否则
     * 单张 K 只会生成同花顺里的 K♠、散牌 K♣ 根本不进候选，
     * 提示就只能拆同花顺（v2.0.32）。groupHand 内部调用不传
     * prefer，保持花色序，避免与分组计算互相递归。
     */
    fun genCombos(
        hand: List<Card>, level: Int,
        prefer: Map<Int, Int> = emptyMap()
    ): List<List<Card>> {
        val combos = mutableListOf<List<Card>>()
        val seen = mutableSetOf<String>()
        fun add(cs: List<Card>) {
            if (cs.isEmpty()) return
            val key = cs.map { it.id }.sorted().joinToString(",")
            if (seen.contains(key)) return
            if (Rules.analyze(cs, level) == null) return
            seen.add(key)
            // 组合内部按牌型逻辑排（顺子升序、三带二三前对后、
            // 逢人配在所代表位置），出牌/提示选中时看着不乱
            combos.add(orderedGroup(cs, level))
        }

        val wilds = hand.filter { it.isWild(level) }
        val jokers = hand.filter { it.joker != 0 }
        val byRank = mutableMapOf<Int, MutableList<Card>>()
        for (c in hand) {
            if (c.joker == 0 && !c.isWild(level)) {
                byRank.getOrPut(c.rank) { mutableListOf() }.add(c)
            }
        }
        for (r in byRank.keys.toList()) {
            byRank[r] = (byRank[r] ?: mutableListOf()).sortedWith { a, b ->
                val pa = prefer[a.id] ?: 0
                val pb = prefer[b.id] ?: 0
                when {
                    pa != pb -> pa.compareTo(pb)
                    a.suit != b.suit -> a.suit.compareTo(b.suit)
                    else -> a.id.compareTo(b.id)
                }
            }.toMutableList()
        }
        val ranks = byRank.keys.sorted()

        // 单张：每种牌一张代表（逢人配、大小王各一张）
        for (r in ranks) add(listOf(byRank[r]!![0]))
        if (wilds.isNotEmpty()) add(listOf(wilds[0]))
        for (j in listOf(1, 2)) {
            val c = jokers.firstOrNull { it.joker == j }
            if (c != null) add(listOf(c))
        }

        // 对子 / 三张（含逢人配补齐）
        for (r in ranks) {
            val cs = byRank[r]!!
            if (cs.size >= 2) add(cs.take(2))
            if (cs.size >= 3) add(cs.take(3))
            if (wilds.isNotEmpty() && cs.size == 1) add(listOf(cs[0], wilds[0]))
            if (wilds.isNotEmpty() && cs.size == 2) add(listOf(cs[0], cs[1], wilds[0]))
            if (wilds.size >= 2 && cs.size == 1) add(listOf(cs[0], wilds[0], wilds[1]))
        }
        for (j in listOf(1, 2)) {
            val js = jokers.filter { it.joker == j }
            if (js.size >= 2) add(js.take(2))
        }
        if (wilds.size >= 2) add(listOf(wilds[0], wilds[1]))
        if (jokers.size == 4) add(jokers)

        // 炸弹：每种点数生成各种张数（自然牌 + 可选逢人配），
        // 这样跟牌时能用最小的炸弹去压，而不是整组甩出。
        for (r in ranks) {
            val cs = byRank[r]!!
            for (useWild in 0..wilds.size) {
                var natural = 1
                while (natural <= cs.size) {
                    if (natural + useWild >= 4 && (cs.size >= 4 || useWild > 0)) {
                        add(cs.take(natural) + wilds.take(useWild))
                    }
                    natural += 1
                }
            }
        }

        // 三带二：三张组 × 对子组，逢人配用量合计不超过持有数；
        // 对子组也可以是两张逢人配。
        val trioParts = mutableListOf<Part>()
        val pairParts = mutableListOf<Part>()
        for (r in ranks) {
            val cs = byRank[r]!!
            if (cs.size >= 3) trioParts.add(Part(r, cs.take(3), 0))
            if (cs.size == 2 && wilds.isNotEmpty()) trioParts.add(Part(r, cs.toList(), 1))
            if (cs.size == 1 && wilds.size >= 2) trioParts.add(Part(r, cs.toList(), 2))
            if (cs.size >= 2) pairParts.add(Part(r, cs.take(2), 0))
            if (cs.size == 1 && wilds.isNotEmpty()) pairParts.add(Part(r, cs.toList(), 1))
        }
        if (wilds.size >= 2) pairParts.add(Part(-1, emptyList(), 2))
        // 三带二可带王对（v1.0.1）：对子组为两张相同王
        for (j in listOf(1, 2)) {
            val js = jokers.filter { it.joker == j }
            if (js.size >= 2) pairParts.add(Part(-10 - j, js.take(2), 0))
        }
        for (t in trioParts) {
            for (p in pairParts) {
                if (t.rank == p.rank) continue
                val needWild = t.wildCount + p.wildCount
                if (needWild > wilds.size) continue
                add(t.natural + p.natural + wilds.take(needWild))
            }
        }

        // 顺子：逐窗口生成。先按花色尝试（能凑同花顺就生成同花顺，
        // 某点只有异花色牌时用逢人配补、异花色牌留在手里），
        // 再生成一个通用顺子（每点取一张，不因某点有对子而放弃）。
        fun faceOfVal(v: Int): Int = if (v == 1 || v == 14) 14 else v
        for (s in 1..10) {
            val faces = (0 until 5).map { faceOfVal(s + it) }
            for (suit in 0 until 4) {
                val pick = mutableListOf<Card>()
                var missing = 0
                for (f in faces) {
                    val c = (byRank[f] ?: emptyList()).firstOrNull { it.suit == suit }
                    if (c != null) {
                        pick.add(c)
                    } else {
                        missing += 1
                    }
                }
                if (missing <= wilds.size) {
                    add(pick + wilds.take(missing))
                }
            }
            val pick = mutableListOf<Card>()
            var missing = 0
            for (f in faces) {
                val cs = byRank[f]
                if (cs != null && cs.isNotEmpty()) {
                    pick.add(cs[0])
                } else {
                    missing += 1
                }
            }
            if (missing <= wilds.size) {
                add(pick + wilds.take(missing))
            }
        }

        // 连对 / 钢板：逐窗口每点取所需张数（多余的同点牌留在手里），
        // 缺口用逢人配补。
        fun windowCombo(groups: Int, each: Int) {
            var s = 1
            while (s <= 15 - groups) {
                val faces = (0 until groups).map { faceOfVal(s + it) }
                val pick = mutableListOf<Card>()
                var need = 0
                for (f in faces) {
                    val cs = byRank[f] ?: emptyList()
                    val take = minOf(each, cs.size)
                    pick.addAll(cs.take(take))
                    need += each - take
                }
                if (need <= wilds.size) {
                    add(pick + wilds.take(need))
                }
                s += 1
            }
        }
        windowCombo(groups = 3, each = 2)
        windowCombo(groups = 2, each = 3)

        return combos
    }

    // MARK: 代价评估

    /**
     * 理牌分组缓存：breakPenalty 在排序里被反复调用，同一手牌的
     * groupHand 分解只算一次。键含每张牌的 id+点数+花色+王，
     * 跨局 id 复用也不会串。锁保证 AI 后台线程调用安全
     * （对应 iOS 版 NSLock）。
     */
    private val groupCache = mutableMapOf<String, List<List<Card>>>()
    private val groupCacheLock = Any()

    private fun groupedHand(hand: List<Card>, level: Int): List<List<Card>> {
        val key = "$level|" + hand
            .map { "${it.id}:${it.rank}:${it.suit}:${it.joker}" }
            .sorted().joinToString(",")
        synchronized(groupCacheLock) {
            val hit = groupCache[key]
            if (hit != null) return hit
        }
        val groups = groupHand(hand, level)
        synchronized(groupCacheLock) {
            if (groupCache.size > 64) groupCache.clear()
            groupCache[key] = groups
        }
        return groups
    }

    /**
     * 拆掉某个成型组合列的代价档位（越大越不该拆）：
     * 天王炸 > 同花顺 > 炸弹 > 钢板 > 三连对 > 顺子 > 三带二 >
     * 三张 > 对子 > 散牌（0）。breakPenalty 与 genCombos 的
     * prefer 选牌共用同一档位。
     */
    private fun breakTier(type: ComboType, count: Int): Int {
        return when (type) {
            ComboType.jokerBomb -> 6000
            ComboType.sflush -> 5500
            ComboType.bomb -> 4500 + count * 100
            ComboType.trioSeq -> 3500
            ComboType.pairSeq -> 3000
            ComboType.straight -> 2500
            ComboType.full -> 2000
            ComboType.trio -> 1000
            ComboType.pair -> 600
            ComboType.single -> 0
        }
    }

    /**
     * 拆牌代价（v2.0.32 修复提示拆同花顺）：按一键理牌的分组
     * （groupHand，与理牌列完全一致）计价——候选牌只要部分动了
     * 某个成型组合列（同花顺/炸弹/钢板/三连对/顺子/三带二/
     * 三张/对子）就按组合价值罚分；整组出、整组拼组（如三张列
     * +对子列凑三带二）、散牌（单张列）出都不罚。这样提示先用
     * 散牌里能管上的最小牌，散牌管不上才逐级拆组合（先拆对子/
     * 三带二/顺子，最后才拆同花顺/炸弹），连点轮换同序。
     * 旧逻辑只按同点数张数罚分：拆同花顺/顺子不罚分，单张 K
     * 因手里共有 4 张 K 反被误判「拆炸弹」罚 600，于是上家出
     * 10 时提示选了同花顺里的 J 而不是散牌 K。
     * 用掉逢人配另计小价（成型牌型里用便宜些）。
     */
    private fun breakPenalty(
        cards: List<Card>, hand: List<Card>, info: Combo, level: Int
    ): Int {
        val usedIds = cards.map { it.id }.toSet()
        var penalty = 0
        for (group in groupedHand(hand, level)) {
            if (group.size <= 1) continue
            val groupIds = group.map { it.id }.toSet()
            val taken = groupIds.intersect(usedIds).size
            if (taken == 0 || taken == group.size) continue
            val gInfo = Rules.analyze(group, level) ?: continue
            penalty += breakTier(gInfo.type, group.size)
        }
        val wildUsed = cards.count { it.isWild(level) }
        val structured = info.type == ComboType.full || info.type == ComboType.straight ||
            info.type == ComboType.pairSeq || info.type == ComboType.trioSeq ||
            info.type == ComboType.sflush
        penalty += wildUsed * (if (structured) 40 else 120)
        return penalty
    }

    /**
     * 跟牌代价（越小越便宜）：炸弹类恒贵于非炸弹类，炸弹类内部
     * 先比 bombPower 再比 main；非炸弹类以 main 为主、拆牌代价为辅。
     */
    private fun followCost(
        cards: List<Card>, hand: List<Card>, info: Combo, level: Int
    ): Int {
        if (info.isBombClass) {
            return 100000 + (info.bombPower * 1000).toInt() + info.main
        }
        return info.main * 20 + cards.size * 2 +
            breakPenalty(cards, hand, info, level)
    }

    /**
     * 领出评分（越小越优先）：成型牌型（三带二/连对/钢板）优先，
     * 其次顺子、三张、对子、单张；同类比 main 与拆牌代价；
     * 炸弹类领出垫底。
     */
    private fun leadScore(
        cards: List<Card>, hand: List<Card>, info: Combo, level: Int
    ): Int {
        if (info.isBombClass) {
            return 100000 + (info.bombPower * 1000).toInt() + info.main
        }
        val pref: Int = when (info.type) {
            ComboType.full, ComboType.pairSeq, ComboType.trioSeq -> 0
            ComboType.straight -> 1
            ComboType.trio -> 2
            ComboType.pair -> 3
            ComboType.single -> 4
            else -> 5
        }
        // 拆组合代价放大 3 倍：领出也不为凑成型牌型拆同花顺/炸弹
        // （拆同花顺 5500×3 超过牌型偏好档差，宁可先出散牌/整组）。
        return pref * 10000 + info.main * 20 - cards.size * 15 +
            breakPenalty(cards, hand, info, level) * 3
    }

    /** 三带二的组成部分（三张组/对子组）：自然牌 + 需用逢人配数。 */
    private data class Part(
        val rank: Int,
        val natural: List<Card>,
        val wildCount: Int
    )

    private data class Candidate(
        val cards: List<Card>,
        val info: Combo
    )

    private fun candidates(hand: List<Card>, level: Int): List<Candidate> {
        // 按理牌分组给每张牌标拆损档位，genCombos 同点数优先取
        // 散牌/低档牌，保证散牌 K♣ 这类候选真的生成出来，
        // 而不是只有同花顺里的 K♠ 一个代表（v2.0.32）。
        val prefer = mutableMapOf<Int, Int>()
        for (group in groupedHand(hand, level)) {
            val tier = Rules.analyze(group, level)
                ?.let { breakTier(it.type, group.size) } ?: 0
            for (c in group) prefer[c.id] = tier
        }
        return genCombos(hand, level, prefer).mapNotNull { cs ->
            val info = Rules.analyze(cs, level) ?: return@mapNotNull null
            Candidate(cs, info)
        }
    }

    // MARK: 领出

    /**
     * 领出一手。能一手走完直接走完；队友只剩 ≤2 张时出最小单张
     * 送队友接；否则优先成型组合、少拆炸弹和对子，不轻易领炸弹。
     */
    fun findLead(hand: List<Card>, level: Int, partnerRemaining: Int): List<Card> {
        val cands = candidates(hand, level)
        if (cands.isEmpty()) return if (hand.isEmpty()) emptyList() else listOf(hand[0])

        // 一手走完优先（包括炸弹走完）
        val finishing = cands.filter { it.cards.size == hand.size }
        val f = finishing.minByOrNull { followCost(it.cards, hand, it.info, level) }
        if (f != null) return f.cards

        // 队友剩少牌：出最小单张送队友
        if (partnerRemaining > 0 && partnerRemaining <= 2) {
            val singles = cands.filter { it.info.type == ComboType.single }
            val s = singles.minByOrNull { followCost(it.cards, hand, it.info, level) }
            if (s != null) return s.cards
        }

        val nonBomb = cands.filter { !it.info.isBombClass }
        val pool = if (nonBomb.isEmpty()) cands else nonBomb
        val best = pool.minByOrNull { leadScore(it.cards, hand, it.info, level) }
        return best?.cards ?: listOf(hand[0])
    }

    // MARK: 跟牌

    /**
     * 跟牌：返回能压过 last 的一手，null 表示不出。
     *  · 队友正赢且队友牌不多（≤10 张）时不压队友（能一手走完除外）；
     *  · 有非炸弹能压就用最小的非炸弹压；
     *  · 只有炸弹能压时，仅在对手剩 ≤2 张、自己能走完、手牌已少
     *    （≤6 张）或桌面是炸弹类且对手剩 ≤4 张时才炸，否则忍住；
     *  · 桌面牌不大、却只能用级牌/王去压且自己手牌还多时，也忍住。
     */
    fun findFollow(
        hand: List<Card>, last: Combo, level: Int, partnerWinning: Boolean,
        partnerRemaining: Int, opponentMinRemaining: Int
    ): List<Card>? {
        val cands = candidates(hand, level)
            .filter { Rules.canBeat(it.info, last) }
        if (cands.isEmpty()) return null

        // 能一手走完：直接走完（哪怕压的是队友、哪怕是炸弹）
        val finishing = cands.filter { it.cards.size == hand.size }
        val f = finishing.minByOrNull { followCost(it.cards, hand, it.info, level) }
        if (f != null) return f.cards

        // 队友正赢：队友牌不多就不压；队友牌很多且自己手牌已少时，
        // 才用便宜的非炸弹接过来领出。
        if (partnerWinning) {
            if (partnerRemaining <= 10) return null
            if (hand.size > 6) return null
            val cheap = cands.filter { !it.info.isBombClass }
            return cheap.minByOrNull {
                followCost(it.cards, hand, it.info, level)
            }?.cards
        }

        val nonBomb = cands.filter { !it.info.isBombClass }
        val best = nonBomb.minByOrNull { followCost(it.cards, hand, it.info, level) }
        if (best != null) {
            // 桌面不大却只能甩级牌/王、自己手牌还多、对手也不告急：忍住
            if (best.info.main >= 90 && last.main < 60 && hand.size > 10 &&
                opponentMinRemaining > 5
            ) {
                return null
            }
            return best.cards
        }

        // 只有炸弹能压：值得才炸
        val worthBomb = opponentMinRemaining <= 2 ||
            hand.size <= 6 ||
            (last.isBombClass && opponentMinRemaining <= 4)
        if (!worthBomb) return null
        return cands.minByOrNull {
            followCost(it.cards, hand, it.info, level)
        }?.cards
    }

    // MARK: 提示

    /**
     * 给玩家的可出组合列表，由小到大。last 为 null 时是领出建议
     * （按领出评分排序）；否则只列能压过 last 的（按跟牌代价排序，
     * 炸弹类垫底）。同牌型/同 main/同张数只保留最便宜的一组。
     */
    fun hint(hand: List<Card>, last: Combo?, level: Int): List<List<Card>> {
        var cands = candidates(hand, level)
        if (last != null) {
            cands = cands.filter { Rules.canBeat(it.info, last) }
        }
        if (cands.isEmpty()) return emptyList()

        fun score(c: Candidate): Int {
            if (last == null) {
                return leadScore(c.cards, hand, c.info, level)
            }
            return followCost(c.cards, hand, c.info, level)
        }
        // Swift sort 非稳定排序的等价处理：Kotlin sortedBy 为稳定排序，
        // 同分时保持 genCombos 生成顺序（结果确定性更好，逻辑不变）。
        cands = cands.sortedBy { score(it) }

        val out = mutableListOf<List<Card>>()
        val seenSig = mutableSetOf<String>()
        for (c in cands) {
            val sig = "${c.info.type.name}|${c.info.main}|${c.info.length}|${c.info.bombPower}"
            if (seenSig.contains(sig)) continue
            seenSig.add(sig)
            out.add(c.cards)
            if (out.size >= 40) break
        }
        return out
    }

    /**
     * 组内展示顺序（v2.0.17）：按牌型逻辑排，不再按强度降序——
     * 否则逢人配（强度 90）永远排组首、A2345 顺子排成 2-A-5-4-3，
     * 看着全是乱的。规则：顺子/同花顺按序列升序（A2345 按
     * A-2-3-4-5、10JQKA 按 10-J-Q-K-A）；连对/钢板按点数升序
     * 成对/成三；三带二三张在前、对子在后；炸弹/对子/三张同点
     * 花色有序。逢人配摆在它所代表点数的位置上（如当 K 凑对就
     * 跟在 K 后面成对），标识保留。非法组合退回强度排序。
     */
    fun orderedGroup(cards: List<Card>, level: Int): List<Card> {
        val info = Rules.analyze(cards, level)
            ?: return Rules.sortedHand(cards, level)
        val wilds = cards.filter { it.isWild(level) }
        val naturals = cards.filter { !it.isWild(level) }
        fun bySuit(cs: List<Card>): List<Card> {
            return cs.sortedWith { a, b ->
                if (a.suit != b.suit) a.suit.compareTo(b.suit)
                else a.id.compareTo(b.id)
            }
        }
        fun faceOfVal(v: Int): Int = if (v == 1 || v == 14) 14 else v

        // 序列类（顺子/同花顺 groups=5,each=1；连对 3×2；钢板 2×3）：
        // 与 analyze 相同口径取 main 最大（窗口最大）的匹配窗口，
        // 逐点摆牌，缺口位置放逢人配（v1.0.1 歧义取最大解释）。
        fun sequence(groups: Int, each: Int): List<Card>? {
            val counts = mutableMapOf<Int, Int>()
            for (c in naturals) {
                if (c.joker == 0) counts[c.rank] = (counts[c.rank] ?: 0) + 1
            }
            var best: List<Card>? = null
            var s = 1
            while (s <= 15 - groups) {
                val faces = (0 until groups).map { faceOfVal(s + it) }
                var ok = true
                var need = 0
                var used = 0
                for ((r, c) in counts) {
                    if (!faces.contains(r) || c > each) {
                        ok = false
                        break
                    }
                    used += c
                }
                if (ok) {
                    for (f in faces) {
                        need += maxOf(0, each - (counts[f] ?: 0))
                    }
                }
                if (ok && used + wilds.size == groups * each &&
                    need == wilds.size
                ) {
                    // 窗口 s 越大 main 越大，后命中的覆盖先命中的
                    val out = mutableListOf<Card>()
                    var wi = 0
                    for (f in faces) {
                        val cs = bySuit(naturals.filter { it.rank == f })
                        out.addAll(cs)
                        repeat(each - cs.size) {
                            out.add(wilds[wi]); wi += 1
                        }
                    }
                    best = out
                }
                s += 1
            }
            return best
        }

        val ordered: List<Card>? = when (info.type) {
            ComboType.straight, ComboType.sflush -> sequence(groups = 5, each = 1)
            ComboType.pairSeq -> sequence(groups = 3, each = 2)
            ComboType.trioSeq -> sequence(groups = 2, each = 3)
            ComboType.full -> {
                // 三张组在前、对子组在后；逢人配跟在所代表的组后面。
                // 带王对时王对即对子组，摆在三张组之后（v1.0.1）。
                val jokerPair = naturals.filter { it.joker != 0 }
                if (jokerPair.size == 2) {
                    val trioCards = cards.filter { it.joker == 0 }
                    val trioNaturals = bySuit(trioCards.filter { !it.isWild(level) })
                    trioNaturals + wilds + jokerPair
                } else {
                    val counts = mutableMapOf<Int, Int>()
                    for (c in naturals) {
                        if (c.joker == 0) counts[c.rank] = (counts[c.rank] ?: 0) + 1
                    }
                    val ranks = counts.keys.sorted()
                    val candA = ranks.toMutableList()
                    if (wilds.isNotEmpty() && !candA.contains(level)) candA.add(level)
                    val candB = candA.toMutableList()
                    if (wilds.size >= 2) candB.add(-1)  // 对子组是两张逢人配
                    // best = (score, a, b, needA)
                    var best: IntArray? = null
                    var bestScore: List<Int>? = null
                    for (a in candA) {
                        for (b in candB) {
                            if (a == b) continue
                            val ca = counts[a] ?: 0
                            val cb = if (b >= 0) (counts[b] ?: 0) else 0
                            if (ca > 3 || cb > 2) continue
                            if (ca + cb + wilds.size != 5) continue
                            val needA = maxOf(0, 3 - ca)
                            val needB = if (b >= 0) maxOf(0, 2 - cb) else 2
                            if (needA + needB != wilds.size) continue
                            // 与 analyze 一致：歧义取 main 最大解释，
                            // 再比自然牌张数（v1.0.1）
                            val score = listOf(Rules.rankStrength(a, level), ca, cb)
                            val cur = bestScore
                            if (cur == null ||
                                (!lexicographicallyPrecedes(score, cur) && score != cur)
                            ) {
                                bestScore = score
                                best = intArrayOf(a, b, needA)
                            }
                        }
                    }
                    val picked = best
                    if (picked != null) {
                        val out = mutableListOf<Card>()
                        out.addAll(bySuit(naturals.filter { it.rank == picked[0] && it.joker == 0 }))
                        out.addAll(wilds.take(picked[2]))
                        if (picked[1] >= 0) {
                            out.addAll(bySuit(naturals.filter { it.rank == picked[1] && it.joker == 0 }))
                        }
                        out.addAll(wilds.drop(picked[2]))
                        out
                    } else {
                        null
                    }
                }
            }
            ComboType.jokerBomb -> cards.sortedWith { a, b ->
                if (a.joker != b.joker) b.joker.compareTo(a.joker)
                else a.id.compareTo(b.id)
            }
            ComboType.bomb, ComboType.pair, ComboType.trio ->
                // 同点花色有序，逢人配跟在自然牌后面（代表同一点数）
                bySuit(naturals) + wilds
            ComboType.single -> cards
        }
        if (ordered == null || ordered.size != cards.size ||
            ordered.map { it.id }.toSet() != cards.map { it.id }.toSet()
        ) {
            return Rules.sortedHand(cards, level)
        }
        return ordered
    }

    /** 字典序比较（对应 Swift Array.lexicographicallyPrecedes）。 */
    private fun lexicographicallyPrecedes(a: List<Int>, b: List<Int>): Boolean {
        val n = minOf(a.size, b.size)
        for (i in 0 until n) {
            if (a[i] != b[i]) return a[i] < b[i]
        }
        return a.size < b.size
    }

    // MARK: 一键理牌（开源原理：优先级贪心提取 + 评分排序成列）

    /**
     * 一键理（v2.0.17 按 Hayden 要求改用开源掼蛋项目的理牌原理）：
     * 参考 grzhx/GuandanAPP 的 arrangeHandByCombo 思路（按优先级
     * 贪心提取组合、每提取一组从牌池移除、按牌型权重+长度+点数
     * 强度评分排序成列）与 xingfanxia/guandan-online 的智能分组
     * 顺序（王炸、炸弹优先）。两项目均无 LICENSE 文件，许可证
     * 不明，故只借鉴原理、以下为自有实现，未复制其代码。
     *
     * 提取优先级按炸弹类强度（v2.0.21 修复：此前所有炸弹都在
     * 同花顺之前提取，四/五张炸弹会先拿走同花顺的牌、或抢走
     * 补同花顺的逢人配，导致理不出同花顺）：
     * 天王炸 → 6 张及以上炸弹 → 同花顺 → 5 张炸弹 → 4 张炸弹 →
     * 钢板 → 三连对 → 顺子 → 三带二 → 三张 → 对子 → 单张。
     * 同花顺强于 5 炸、弱于 6 炸，故优先保同花顺不被 4/5 炸
     * 拆掉，逢人配也优先补同花顺而非凑小炸弹；只有能凑
     * 6 炸以上时才先提取大炸弹。同阶段内按评分（牌型权重 +
     * 张数 + 主牌强度）取最高一组，提取后从牌池移除再找
     * 下一组，直到牌池为空。
     * 组内顺序见 orderedGroup（顺子升序、三带二三前对后、
     * 逢人配摆在所代表位置）。
     */
    fun groupHand(hand: List<Card>, level: Int): List<List<Card>> {
        if (hand.isEmpty()) return emptyList()

        // 评分权重与提取优先级一致：同花顺（8550）介于 5 炸
        // （8500）与 6 炸（8600）之间，成列时强组合在左。
        fun score(cards: List<Card>, info: Combo): Int {
            val weight: Int = when (info.type) {
                ComboType.jokerBomb -> 10000
                ComboType.bomb -> 8000 + minOf(cards.size, 12) * 100
                ComboType.sflush -> 8550
                ComboType.trioSeq -> 7000
                ComboType.pairSeq -> 6000
                ComboType.full -> 5000
                ComboType.straight -> 4000
                ComboType.trio -> 3000
                ComboType.pair -> 2000
                ComboType.single -> 1000
            }
            return weight * 100 + cards.size * 100 +
                minOf(info.main, 100)
        }

        var pool = hand.toMutableList()
        val groups = mutableListOf<List<Card>>()
        // (牌型, 最少张数, 最多张数)：炸弹按张数拆三个阶段，
        // 同花顺夹在 6 炸与 5 炸之间。
        // Triple(牌型, 最少张数, 最多张数)
        val stages = listOf(
            Triple(ComboType.jokerBomb, 4, 4),
            Triple(ComboType.bomb, 6, 12),
            Triple(ComboType.sflush, 5, 5),
            Triple(ComboType.bomb, 5, 5),
            Triple(ComboType.bomb, 4, 4),
            Triple(ComboType.trioSeq, 6, 6),
            Triple(ComboType.pairSeq, 6, 6),
            Triple(ComboType.straight, 5, 5),
            Triple(ComboType.full, 5, 5),
            Triple(ComboType.trio, 3, 3),
            Triple(ComboType.pair, 2, 2),
            Triple(ComboType.single, 1, 1)
        )
        for ((stageType, stageMin, stageMax) in stages) {
            while (pool.isNotEmpty()) {
                // 本阶段候选：从当前牌池生成组合，只取本牌型，
                // 评分最高者优先提取（炸弹张数多者优先、同花顺/
                // 序列主牌大者优先）；同分时少用逢人配者优先，
                // 把逢人配留给后面的成型组合。
                var bestCards: List<Card>? = null
                var bestInfo: Combo? = null
                var bestWilds = 0
                for (cs in genCombos(pool, level)) {
                    val info = Rules.analyze(cs, level) ?: continue
                    if (info.type != stageType ||
                        cs.size < stageMin ||
                        cs.size > stageMax
                    ) continue
                    val wilds = cs.count { it.isWild(level) }
                    val curCards = bestCards
                    val curInfo = bestInfo
                    if (curCards != null && curInfo != null) {
                        val sNew = score(cs, info)
                        val sCur = score(curCards, curInfo)
                        if (sNew < sCur) continue
                        if (sNew == sCur && wilds >= bestWilds) continue
                    }
                    bestCards = cs
                    bestInfo = info
                    bestWilds = wilds
                }
                val picked = bestCards ?: break
                groups.add(orderedGroup(picked, level))
                val ids = picked.map { it.id }.toSet()
                pool = pool.filter { !ids.contains(it.id) }.toMutableList()
            }
        }
        // 理论上单张阶段会清空牌池；兜底不丢牌
        for (c in pool) groups.add(listOf(c))

        // 成列排序：评分降序（强组合在左、单张在右）
        return groups.sortedWith { a, b ->
            val ia = Rules.analyze(a, level)
            val ib = Rules.analyze(b, level)
            if (ia == null || ib == null) {
                0
            } else {
                score(b, ib).compareTo(score(a, ia))
            }
        }
    }

    // MARK: 智能提示（带局势上下文）

    data class HintAdvice(
        var combos: List<List<Card>> = emptyList(),
        /** 无组合可提示时的建议文案（如队友正赢建议不出）。 */
        var passAdvice: String? = null,
        /** 首选组合的局势说明（如封堵对手），可空。 */
        var note: String? = null
    )

    /**
     * 提示逻辑：跟牌给能管上的最小组合、连续点按由小到大轮换；
     * 不轻易拆炸弹/同花顺，只有无牌可管/残局必要才提示炸弹；
     * 队友正赢且快走完提示不出；对手剩 1 张领出不送单张封堵；
     * 队友剩 ≤2 张领出小单张送队友；能一手走完永远优先。
     */
    fun hintAdvice(
        hand: List<Card>, last: Combo?, level: Int,
        partnerWinning: Boolean, partnerRemaining: Int,
        opponentMinRemaining: Int
    ): HintAdvice {
        val advice = HintAdvice()
        val all = candidates(hand, level)
        if (all.isEmpty()) return advice

        // 能一手走完：永远排第一
        val finishing = all.filter {
            it.cards.size == hand.size &&
                (last == null || Rules.canBeat(it.info, last))
        }

        fun dedupSorted(
            cands: List<Candidate>,
            score: (Candidate) -> Int
        ): List<List<Card>> {
            val out = mutableListOf<List<Card>>()
            val seen = mutableSetOf<String>()
            for (c in cands.sortedBy { score(it) }) {
                val sig = "${c.info.type.name}|${c.info.main}|${c.info.length}|${c.info.bombPower}"
                if (seen.contains(sig)) continue
                seen.add(sig)
                out.add(c.cards)
                if (out.size >= 40) break
            }
            return out
        }

        if (last != null) {
            // 跟牌
            val beatable = all.filter { Rules.canBeat(it.info, last) }
            if (beatable.isEmpty()) {
                advice.passAdvice = "没有能管住的牌，建议点「不出」"
                return advice
            }
            if (finishing.isEmpty() && partnerWinning && partnerRemaining <= 10 &&
                partnerRemaining > 0
            ) {
                advice.passAdvice = "队友正赢，建议点「不出」让队友走"
                return advice
            }
            val nonBomb = beatable.filter { !it.info.isBombClass }
            val bombNecessary = nonBomb.isEmpty() ||
                opponentMinRemaining <= 2 ||
                hand.size <= 6 ||
                (last.isBombClass && opponentMinRemaining <= 4)
            val pool = if (bombNecessary) beatable else nonBomb
            advice.combos = dedupSorted(pool) {
                followCost(it.cards, hand, it.info, level)
            }
            if (opponentMinRemaining <= 2 && advice.combos.isNotEmpty()) {
                advice.note = "对手只剩 $opponentMinRemaining 张，封堵！"
            }
        } else {
            // 领出
            if (finishing.isNotEmpty()) {
                advice.combos = dedupSorted(finishing) {
                    followCost(it.cards, hand, it.info, level)
                }
                advice.note = "可以一手出完！"
                return advice
            }
            if (partnerRemaining > 0 && partnerRemaining <= 2 &&
                opponentMinRemaining != 1
            ) {
                // 送队友：最小单张排最前，其余按领出评分轮换
                val singles = all.filter { it.info.type == ComboType.single }
                val rest = all.filter {
                    it.info.type != ComboType.single && !it.info.isBombClass
                }
                advice.combos = dedupSorted(singles) {
                    followCost(it.cards, hand, it.info, level)
                } + dedupSorted(rest) {
                    leadScore(it.cards, hand, it.info, level)
                }
                advice.note = "队友只剩 $partnerRemaining 张，出小牌送队友"
                return advice
            }
            val nonBomb = all.filter { !it.info.isBombClass }
            val pool = if (nonBomb.isEmpty()) all else nonBomb
            advice.combos = dedupSorted(pool) { c ->
                var score = leadScore(c.cards, hand, c.info, level)
                // 对手剩 1 张：绝不领单张送他走，对子/成型组合优先
                if (opponentMinRemaining == 1) {
                    if (c.info.type == ComboType.single) score += 50000
                    if (c.info.type == ComboType.pair) score -= 5000
                }
                if (opponentMinRemaining == 2 && c.info.type == ComboType.pair) {
                    score += 3000   // 对手剩 2 张少领对子
                }
                score
            }
            if (opponentMinRemaining == 1) {
                advice.note = "对手只剩 1 张，不出单张封堵他"
            }
        }
        // 一手走完的组合插到最前（跟牌时）
        val f = finishing.minByOrNull {
            followCost(it.cards, hand, it.info, level)
        }
        if (f != null) {
            val fIds = f.cards.map { it.id }.toSet()
            advice.combos = advice.combos.filter {
                it.map { c -> c.id }.toSet() != fIds
            }
            advice.combos = listOf(f.cards) + advice.combos
            if (advice.note == null) advice.note = "可以一手出完！"
        }
        return advice
    }

    // MARK: 真实思考决策（v2.0.32，Hayden 要求）

    data class Decision(
        val cards: List<Card>?,   // null = 不出
        val evaluated: Int,       // 枚举评估的候选组合数
        val passes: Int           // 前瞻/采样评估轮次
    )

    /**
     * AI 真实思考：不是算完假装等几秒，思考时间内在后台真实
     * 计算评估，算完才出牌：
     * 1) 枚举全部可出候选逐个计价（跟牌代价/领出评分，含按
     *    理牌分组的拆组合损失）；
     * 2) 对靠前候选做前瞻：模拟出掉后剩余手牌的理牌结构
     *    （组数/单张数/保留的炸弹类组合）；
     * 3) 迭代加深：用剩余思考时间继续对靠前候选做未来局面
     *    采样评估——假设下家打出各牌型各档主牌，算自己最便宜
     *    的跟牌代价、或被迫不出/只能炸的损失，轮次越多估值
     *    越稳，直到 deadline 才定案。
     * 战略门槛（队友正赢不压、只有炸弹能管时值不值得炸、忍住
     * 不甩级牌/王）仍由 findFollow/findLead 把关，前瞻只在同等
     * 战略池内选最优，不推翻门槛结论；决定不出/一手走完时也
     * 把候选评估做满思考时间再行动，不秒出牌。
     * deadlineMillis 为截止时刻的 epoch 毫秒（对应 iOS 版
     * deadline: Date），由调用方按局面复杂度给（约 1.2–2.5 秒
     * 封顶）；本函数应在后台线程跑，主线程与倒计时不受影响。
     */
    fun decide(
        hand: List<Card>, last: Combo?, level: Int,
        partnerWinning: Boolean, partnerRemaining: Int,
        opponentMinRemaining: Int,
        deadlineMillis: Long
    ): Decision {
        val all = candidates(hand, level)
        val base: List<Card>? = if (last != null) {
            findFollow(
                hand, last, level,
                partnerWinning, partnerRemaining,
                opponentMinRemaining
            )
        } else {
            findLead(hand, level, partnerRemaining)
        }

        fun baseCost(c: Candidate): Int {
            if (last != null) {
                return followCost(c.cards, hand, c.info, level)
            }
            return leadScore(c.cards, hand, c.info, level)
        }
        // 评估做满思考时间：反复给全部候选计价并比较最优，
        // 用于决定不出/一手走完等无需前瞻选优的局面。
        fun evaluateUntilDeadline(): Int {
            var passes = 0
            while (System.currentTimeMillis() < deadlineMillis) {
                passes += 1
                var best = Int.MAX_VALUE
                for (c in all) best = minOf(best, baseCost(c))
                if (best == Int.MAX_VALUE) break
            }
            return passes
        }

        if (base == null || all.isEmpty() || base.size >= hand.size) {
            val passes = evaluateUntilDeadline()
            return Decision(cards = base, evaluated = all.size, passes = passes)
        }
        val baseCards: List<Card> = base!!

        // 战略池：与门槛结论同类（门槛说用炸弹才在炸弹里选，
        // 说用普通牌就不考虑炸弹），跟牌只看能管上的。
        val baseIsBomb = Rules.analyze(baseCards, level)?.isBombClass ?: false
        var pool = all.filter { it.info.isBombClass == baseIsBomb }
        if (last != null) {
            pool = pool.filter { Rules.canBeat(it.info, last) }
        }
        if (pool.isEmpty()) pool = all

        // 同牌型/同 main/同张数只保留代价最低的一组，取靠前 16
        val seen = mutableSetOf<String>()
        val shortlist = mutableListOf<Candidate>()
        for (c in pool.sortedBy { baseCost(it) }) {
            val sig = "${c.info.type.name}|${c.info.main}|${c.info.length}|${c.info.bombPower}"
            if (seen.contains(sig)) continue
            seen.add(sig)
            shortlist.add(c)
            if (shortlist.size >= 16) break
        }

        // 前瞻：出掉该候选后剩余手牌的结构（组越少、单张越少、
        // 保留的炸弹类越多越好）
        val totals = mutableListOf<Double>()
        for (c in shortlist) {
            val ids = c.cards.map { it.id }.toSet()
            val remaining = hand.filter { !ids.contains(it.id) }
            var look = 0
            if (remaining.isNotEmpty()) {
                val groups = groupHand(remaining, level)
                val singles = groups.count { it.size == 1 }
                val preserved = groups.count {
                    Rules.analyze(it, level)?.isBombClass == true
                }
                look = groups.size * 110 + singles * 170 -
                    preserved * 260
            }
            totals.add((baseCost(c) + look).toDouble())
        }

        // 迭代加深未来采样，直到思考截止
        val sampleMains = listOf(5, 7, 9, 11, 13, 14)
        val futureSum = DoubleArray(shortlist.size)
        val futureN = IntArray(shortlist.size)
        var passes = 0
        while (System.currentTimeMillis() < deadlineMillis) {
            passes += 1
            for (i in shortlist.indices) {
                val ids = shortlist[i].cards.map { it.id }.toSet()
                val remaining = hand.filter { !ids.contains(it.id) }
                if (remaining.isEmpty()) continue
                val main = sampleMains[(passes + i) % sampleMains.size]
                val fakeLast: Combo = when ((passes / sampleMains.size + i) % 4) {
                    0 -> Combo(ComboType.single, main, 1, 0.0, "单张")
                    1 -> Combo(ComboType.pair, main, 2, 0.0, "对子")
                    2 -> Combo(ComboType.full, main, 5, 0.0, "三带二")
                    else -> Combo(ComboType.straight, main, 5, 0.0, "顺子")
                }
                val follows = candidates(remaining, level)
                    .filter {
                        Rules.canBeat(it.info, fakeLast) &&
                            !it.info.isBombClass
                    }
                val best = follows.minByOrNull {
                    followCost(it.cards, remaining, it.info, level)
                }
                if (best != null) {
                    futureSum[i] += followCost(
                        best.cards, remaining, best.info, level
                    ) / 20.0
                } else {
                    futureSum[i] += 90.0  // 被迫不出/只能炸的损失
                }
                futureN[i] += 1
            }
        }

        var bestIdx = 0
        var bestTotal = Double.MAX_VALUE
        for (i in shortlist.indices) {
            val future = if (futureN[i] > 0) {
                futureSum[i] / futureN[i].toDouble()
            } else {
                0.0
            }
            val total = totals[i] + future
            if (total < bestTotal) {
                bestTotal = total
                bestIdx = i
            }
        }
        return Decision(
            cards = shortlist[bestIdx].cards,
            evaluated = all.size, passes = passes
        )
    }
}

// 顶层别名：与 AI.HintAdvice / AI.Decision 同一类型，方便调用方直接引用。
typealias HintAdvice = AI.HintAdvice
typealias Decision = AI.Decision
