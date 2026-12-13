package com.qianboss1337.yiqilaiguandan

/**
 * Engine JVM 自测（纯 Kotlin，无 Android 依赖）。
 * 运行：kotlinc Engine.kt EngineTest.kt -include-runtime -d engine-test.jar
 *       java -jar engine-test.jar
 * 全部断言通过打印 PASS，失败抛 AssertionError 并指出用例。
 */
object EngineTest {

    private var nextId = 0
    private var checks = 0

    /** 普通牌：suit 0♠ 1♥ 2♣ 3♦，rank 2...14（A=14）。 */
    private fun c(rank: Int, suit: Int = 0): Card = Card(nextId++, rank, suit, 0)

    /** 王：joker 1=小王 2=大王。 */
    private fun joker(j: Int): Card = Card(nextId++, 0, -1, j)

    /** 逢人配：红桃级牌。 */
    private fun wild(level: Int): Card = Card(nextId++, level, 1, 0)

    private fun check(cond: Boolean, msg: String) {
        checks++
        if (!cond) throw AssertionError("FAIL: $msg")
    }

    private fun <T> eq(actual: T, expected: T, msg: String) {
        checks++
        if (actual != expected) {
            throw AssertionError("FAIL: $msg (expected=$expected, actual=$actual)")
        }
    }

    private fun combo(cards: List<Card>, level: Int, msg: String): Combo {
        val info = Rules.analyze(cards, level)
        check(info != null, "$msg 应为合法牌型")
        return info!!
    }

    @JvmStatic
    fun main(args: Array<String>) {
        testDeckAndCardText()
        testStrengthAndBasicCombos()
        testInvalidCombos()
        testWildCards()
        testSequencesAndLevelMain()
        testBombLadderCanBeat()
        testSortedHandAndOrderedGroup()
        testGenCombos()
        testGroupHand()
        testHintDoesNotBreakSflush()
        testFindLeadAndFollow()
        testHintAdvice()
        testDecide()
        println("PASS ($checks checks)")
    }

    private fun testDeckAndCardText() {
        val deck = Rules.makeDeck()
        eq(deck.size, 108, "两副牌 108 张")
        eq(deck.map { it.id }.toSet().size, 108, "id 唯一")
        eq(deck.map { it.id }, (0..107).toList(), "id 0...107")
        eq(deck.count { it.joker == 1 }, 2, "小王两张")
        eq(deck.count { it.joker == 2 }, 2, "大王两张")
        for (suit in 0..3) {
            for (rank in 2..14) {
                eq(
                    deck.count { it.suit == suit && it.rank == rank && it.joker == 0 },
                    2, "每种花色点数两张 suit=$suit rank=$rank"
                )
            }
        }
        // 顺序与 makeDeck 一致：每副按花色、点数，最后大小王交错
        eq(deck[0].rank, 2, "首张 rank")
        eq(deck[0].suit, 0, "首张 suit")
        eq(deck[13].suit, 1, "第 14 张进入红桃")
        eq(deck[13].rank, 2, "红桃首张 rank")
        eq(deck[52].suit, 0, "第二副首张 suit")
        eq(deck[104].joker, 1, "尾部小王")
        eq(deck[105].joker, 2, "尾部大王")
        eq(deck[106].joker, 1, "尾部小王 2")
        eq(deck[107].joker, 2, "尾部大王 2")

        eq(c(11).rankText, "J", "rankText J")
        eq(c(12).rankText, "Q", "rankText Q")
        eq(c(13).rankText, "K", "rankText K")
        eq(c(14).rankText, "A", "rankText A")
        eq(c(10).rankText, "10", "rankText 10")
        eq(joker(1).rankText, "小王", "rankText 小王")
        eq(joker(2).rankText, "大王", "rankText 大王")
        eq(c(3, 0).suitText, "♠", "suitText ♠")
        eq(c(3, 1).suitText, "♥", "suitText ♥")
        eq(c(3, 2).suitText, "♣", "suitText ♣")
        eq(c(3, 3).suitText, "♦", "suitText ♦")
        eq(joker(1).suitText, "", "王无花色")
        check(c(3, 1).isRed && c(3, 3).isRed, "红桃方块为红")
        check(!c(3, 0).isRed && !c(3, 2).isRed && !joker(2).isRed, "黑桃梅花王非红")
    }

    private fun testStrengthAndBasicCombos() {
        val level = 5
        eq(Rules.strength(joker(2), level), 100, "大王强度 100")
        eq(Rules.strength(joker(1), level), 99, "小王强度 99")
        eq(Rules.strength(c(5, 0), level), 90, "级牌强度 90")
        eq(Rules.strength(wild(level), level), 90, "逢人配强度 90")
        eq(Rules.strength(c(14), level), 14, "A 强度 14")
        eq(Rules.strength(c(2), level), 2, "非级牌 2 最小")
        eq(Rules.rankStrength(5, level), 90, "级牌点数主牌强度 90")
        eq(Rules.rankStrength(13, level), 13, "普通点数主牌强度")

        var info = combo(listOf(c(9)), level, "单张")
        eq(info.type, ComboType.single, "单张 type")
        eq(info.main, 9, "单张 main")
        eq(info.length, 1, "单张 length")
        check(!info.isBombClass, "单张非炸弹类")

        info = combo(listOf(joker(2)), level, "单张大王")
        eq(info.main, 100, "单张大王 main")

        info = combo(listOf(c(9, 0), c(9, 2)), level, "对子")
        eq(info.type, ComboType.pair, "对子 type")
        eq(info.main, 9, "对子 main")

        info = combo(listOf(joker(1), joker(1)), level, "对小王")
        eq(info.type, ComboType.pair, "对小王 type")
        eq(info.main, 99, "对小王 main")
        info = combo(listOf(joker(2), joker(2)), level, "对大王")
        eq(info.main, 100, "对大王 main")

        // 级牌对子（非红桃，避免逢人配）main 放大为 90
        info = combo(listOf(c(5, 0), c(5, 2)), level, "级牌对子")
        eq(info.main, 90, "级牌对子 main=90")

        info = combo(listOf(c(8, 0), c(8, 2), c(8, 3)), level, "三张")
        eq(info.type, ComboType.trio, "三张 type")
        eq(info.main, 8, "三张 main")

        info = combo(
            listOf(c(8, 0), c(8, 2), c(8, 3), c(4, 0), c(4, 2)),
            level, "三带二"
        )
        eq(info.type, ComboType.full, "三带二 type")
        eq(info.main, 8, "三带二 main 为三张组")
        eq(info.length, 5, "三带二 length")

        // 逢人配歧义取 main 最大解释：88+44+逢人配按三张 8 计（v1.0.1）
        info = combo(
            listOf(c(8, 0), c(8, 2), c(4, 0), c(4, 2), wild(2)),
            2, "88+44+逢人配"
        )
        eq(info.type, ComboType.full, "88+44+逢人配 type")
        eq(info.main, 8, "88+44+逢人配 main=8（歧义取最大解释）")

        info = combo(
            listOf(c(3, 0), c(4, 2), c(5, 0), c(6, 3), c(7, 0)),
            2, "顺子"
        )
        eq(info.type, ComboType.straight, "顺子 type")
        eq(info.main, 7, "顺子 main")

        info = combo(
            listOf(c(3, 0), c(3, 2), c(4, 0), c(4, 2), c(5, 0), c(5, 2)),
            2, "连对"
        )
        eq(info.type, ComboType.pairSeq, "连对 type")
        eq(info.main, 5, "连对 main")

        info = combo(
            listOf(c(3, 0), c(3, 2), c(3, 3), c(4, 0), c(4, 2), c(4, 3)),
            2, "钢板"
        )
        eq(info.type, ComboType.trioSeq, "钢板 type")
        eq(info.main, 4, "钢板 main")

        info = combo(
            listOf(c(8, 0), c(8, 1), c(8, 2), c(8, 3)),
            2, "四张炸弹"
        )
        eq(info.type, ComboType.bomb, "炸弹 type")
        eq(info.main, 8, "炸弹 main")
        eq(info.bombPower, 4.0, "四炸 bombPower=4")
        check(info.isBombClass, "炸弹为炸弹类")

        info = combo(
            listOf(c(9, 0), c(10, 0), c(11, 0), c(12, 0), c(13, 0)),
            2, "同花顺"
        )
        eq(info.type, ComboType.sflush, "同花顺 type")
        eq(info.main, 13, "同花顺 main")
        eq(info.bombPower, 5.5, "同花顺 bombPower=5.5")
        check(info.isBombClass, "同花顺为炸弹类")

        info = combo(listOf(joker(1), joker(2), joker(1), joker(2)), 2, "天王炸")
        eq(info.type, ComboType.jokerBomb, "天王炸 type")
        eq(info.main, 1000, "天王炸 main")
        eq(info.bombPower, 100.0, "天王炸 bombPower=100")
        check(info.isBombClass, "天王炸为炸弹类")
    }

    private fun testInvalidCombos() {
        val level = 2
        check(Rules.analyze(emptyList(), level) == null, "空牌非法")
        check(Rules.analyze(listOf(c(3), c(4)), level) == null, "杂牌对子非法")
        check(
            Rules.analyze(listOf(wild(level), joker(1)), level) == null,
            "逢人配+小王对子无效"
        )
        check(
            Rules.analyze(listOf(wild(level), joker(2)), level) == null,
            "逢人配+大王对子无效"
        )
        check(
            Rules.analyze(listOf(joker(1), joker(2)), level) == null,
            "大小王各一张不是对子"
        )
        check(
            Rules.analyze(listOf(c(3, 0), c(3, 2), c(4, 0)), level) == null,
            "杂牌三张非法"
        )
        check(
            Rules.analyze(listOf(c(3, 0), c(3, 2), c(4, 0), c(4, 2)), level) == null,
            "两对不是牌型"
        )
        check(
            Rules.analyze(
                listOf(c(3, 0), c(4, 2), c(5, 0), c(6, 3), c(8, 0)), level
            ) == null,
            "断顺非法"
        )
        check(
            Rules.analyze(
                listOf(c(3, 0), c(3, 2), c(4, 0), c(5, 3), c(6, 0)), level
            ) == null,
            "带对子的五张不是顺子"
        )
        check(
            Rules.analyze(
                listOf(c(12, 0), c(13, 2), c(14, 0), c(3, 3), c(4, 0)), level
            ) == null,
            "QKA34 不是顺子"
        )
        check(
            Rules.analyze(
                listOf(c(3, 0), c(3, 2), c(4, 0), c(4, 2), c(5, 0), c(6, 2)),
                level
            ) == null,
            "连对缺对非法"
        )
        check(
            Rules.analyze(
                listOf(c(8, 0), c(8, 2), c(8, 3), joker(1)), level
            ) == null,
            "三张+王不是炸弹"
        )
        check(
            Rules.analyze(
                listOf(c(3, 0), c(3, 2), c(3, 3), c(4, 0), c(5, 0)), level
            ) == null,
            "三带两单非法"
        )
    }

    private fun testWildCards() {
        val level = 2
        check(wild(level).isWild(level), "红桃级牌是逢人配")
        check(!c(level, 0).isWild(level), "黑桃级牌不是逢人配")
        check(!c(3, 1).isWild(level), "红桃非级牌不是逢人配")

        var info = combo(listOf(c(13, 2), wild(level)), level, "逢人配凑对")
        eq(info.type, ComboType.pair, "逢人配凑对 type")
        eq(info.main, 13, "逢人配凑对 main 为自然牌点数")

        info = combo(listOf(wild(level), wild(level)), level, "两张逢人配对子")
        eq(info.type, ComboType.pair, "两张逢人配 type")
        eq(info.main, 90, "两张逢人配 main=90")

        info = combo(listOf(c(13, 0), c(13, 2), wild(level)), level, "逢人配凑三")
        eq(info.type, ComboType.trio, "逢人配凑三 type")
        eq(info.main, 13, "逢人配凑三 main")

        info = combo(listOf(c(13, 2), wild(level), wild(level)), level, "两逢人配凑三")
        eq(info.type, ComboType.trio, "两逢人配凑三 type")
        eq(info.main, 13, "两逢人配凑三 main")

        info = combo(
            listOf(c(8, 0), c(8, 2), c(8, 3), wild(level)), level, "逢人配凑炸弹"
        )
        eq(info.type, ComboType.bomb, "逢人配凑炸弹 type")
        eq(info.main, 8, "逢人配凑炸弹 main")
        eq(info.bombPower, 4.0, "逢人配凑炸弹 bombPower")

        // 三带二：三张 4 + 对 8 缺一张用逢人配
        info = combo(
            listOf(c(4, 0), c(4, 2), c(4, 3), c(8, 0), wild(level)),
            level, "逢人配凑三带二"
        )
        eq(info.type, ComboType.full, "逢人配凑三带二 type")
        eq(info.main, 4, "逢人配凑三带二 main")

        // 逢人配补顺子：其余牌同花即同花顺
        info = combo(
            listOf(c(9, 0), c(10, 0), c(11, 0), c(12, 0), wild(level)),
            level, "逢人配补同花顺"
        )
        eq(info.type, ComboType.sflush, "逢人配补齐同花顺 type")
        eq(info.main, 13, "逢人配补同花顺 main（歧义取最大窗口 9-K）")
        eq(info.bombPower, 5.5, "逢人配同花顺 bombPower")

        // 逢人配补顺子：其余牌异花只是普通顺子
        info = combo(
            listOf(c(9, 0), c(10, 2), c(11, 3), c(12, 0), wild(level)),
            level, "逢人配补普通顺子"
        )
        eq(info.type, ComboType.straight, "逢人配补普通顺子 type")
        eq(info.main, 13, "逢人配补普通顺子 main（歧义取最大窗口 9-K）")

        info = combo(
            listOf(c(3, 0), c(3, 2), c(4, 0), c(4, 2), c(5, 0), wild(level)),
            level, "逢人配补连对"
        )
        eq(info.type, ComboType.pairSeq, "逢人配补连对 type")
        eq(info.main, 5, "逢人配补连对 main")

        info = combo(
            listOf(c(3, 0), c(3, 2), c(3, 3), c(4, 0), c(4, 2), wild(level)),
            level, "逢人配补钢板"
        )
        eq(info.type, ComboType.trioSeq, "逢人配补钢板 type")
        eq(info.main, 4, "逢人配补钢板 main")
    }

    private fun testSequencesAndLevelMain() {
        // A2345 main=5；序列牌型 main 按自然点数，级牌为 5 时也不放大（v1.0.1）
        var info = combo(
            listOf(c(14, 0), c(2, 2), c(3, 3), c(4, 0), c(5, 0)), 6, "A2345"
        )
        eq(info.type, ComboType.straight, "A2345 type")
        eq(info.main, 5, "A2345 main=5")
        info = combo(
            listOf(c(14, 0), c(2, 2), c(3, 3), c(4, 0), c(5, 0)), 5, "A2345 级牌5"
        )
        eq(info.main, 5, "A2345 main 恰为级牌点数仍按自然点数 5")

        info = combo(
            listOf(c(10, 0), c(11, 2), c(12, 3), c(13, 0), c(14, 0)), 2, "10JQKA"
        )
        eq(info.main, 14, "10JQKA main=14")

        // A23 连对 main=3，A2 钢板 main=2
        info = combo(
            listOf(c(14, 0), c(14, 2), c(2, 0), c(2, 2), c(3, 0), c(3, 2)),
            6, "A23 连对"
        )
        eq(info.type, ComboType.pairSeq, "A23 连对 type")
        eq(info.main, 3, "A23 连对 main=3")
        info = combo(
            listOf(c(14, 0), c(14, 2), c(14, 3), c(2, 0), c(2, 2), c(2, 3)),
            6, "A2 钢板"
        )
        eq(info.type, ComboType.trioSeq, "A2 钢板 type")
        eq(info.main, 2, "A2 钢板 main=2")

        // 连对/钢板 main 恰为级牌点数时仍按自然点数（v1.0.1）
        info = combo(
            listOf(c(3, 0), c(3, 2), c(4, 0), c(4, 2), c(5, 0), c(5, 2)),
            5, "334455 级牌5"
        )
        eq(info.main, 5, "连对 main=级牌点数仍按自然点数 5")
        info = combo(
            listOf(c(4, 0), c(4, 2), c(4, 3), c(5, 0), c(5, 2), c(5, 3)),
            5, "444555 级牌5"
        )
        eq(info.main, 5, "钢板 main=级牌点数仍按自然点数 5")

        // 级牌三张/炸弹 main=90
        info = combo(listOf(c(5, 0), c(5, 2), c(5, 3)), 5, "级牌三张")
        eq(info.main, 90, "级牌三张 main=90")
        info = combo(listOf(c(5, 0), c(5, 2), c(5, 3), c(5, 0)), 5, "级牌炸弹")
        eq(info.type, ComboType.bomb, "级牌炸弹 type")
        eq(info.main, 90, "级牌炸弹 main=90")
    }

    private fun testBombLadderCanBeat() {
        val level = 2
        fun bombOf(rank: Int, n: Int): Combo =
            combo((0 until n).map { c(rank, it % 4) }, level, "$n 张炸弹")
        val bomb4 = bombOf(8, 4)
        val bomb5 = bombOf(8, 5)
        val bomb6 = bombOf(3, 6)
        val sflush = combo(
            listOf(c(9, 0), c(10, 0), c(11, 0), c(12, 0), c(13, 0)),
            level, "同花顺"
        )
        val sflushHigh = combo(
            listOf(c(10, 2), c(11, 2), c(12, 2), c(13, 2), c(14, 2)),
            level, "大同花顺"
        )
        val jokerBomb = combo(
            listOf(joker(1), joker(2), joker(1), joker(2)), level, "天王炸"
        )
        val singleA = combo(listOf(c(14)), level, "单 A")
        val pairK = combo(listOf(c(13, 0), c(13, 2)), level, "对 K")
        val pairQ = combo(listOf(c(12, 0), c(12, 2)), level, "对 Q")

        // 同花顺阶梯：4 炸 < 5 炸 < 同花顺(5.5) < 6 炸 < 天王炸
        check(Rules.canBeat(sflush, bomb4), "同花顺压 4 炸")
        check(Rules.canBeat(sflush, bomb5), "同花顺压 5 炸")
        check(!Rules.canBeat(bomb5, sflush), "5 炸压不过同花顺")
        check(Rules.canBeat(bomb6, sflush), "6 炸压同花顺")
        check(!Rules.canBeat(sflush, bomb6), "同花顺压不过 6 炸")
        check(Rules.canBeat(jokerBomb, bomb6), "天王炸压 6 炸")
        check(Rules.canBeat(jokerBomb, sflush), "天王炸压同花顺")
        check(!Rules.canBeat(bomb6, jokerBomb), "6 炸压不过天王炸")

        // 炸弹类同 bombPower 比 main；同花顺之间比 main
        check(Rules.canBeat(bombOf(9, 4), bomb4), "同张数炸弹比 main")
        check(!Rules.canBeat(bomb4, bombOf(9, 4)), "小 main 炸弹压不过大 main")
        check(Rules.canBeat(sflushHigh, sflush), "同花顺之间比 main")
        check(!Rules.canBeat(sflush, sflushHigh), "小同花顺压不过大同花顺")

        // 炸弹类压非炸弹类，反之不可
        check(Rules.canBeat(bomb4, singleA), "炸弹压单张")
        check(Rules.canBeat(sflush, pairK), "同花顺压对子")
        check(!Rules.canBeat(singleA, bomb4), "单张压不过炸弹")

        // 非炸弹类须同 type 同 length 再比 main
        check(Rules.canBeat(pairK, pairQ), "对 K 压对 Q")
        check(!Rules.canBeat(pairQ, pairK), "对 Q 压不过对 K")
        check(!Rules.canBeat(pairK, pairK), "同 main 不能压")
        check(!Rules.canBeat(singleA, pairQ), "单张不能压对子")
        check(Rules.canBeat(pairQ, null), "领出恒可")
        check(Rules.canBeat(bomb4, null), "炸弹领出恒可")
    }

    private fun testSortedHandAndOrderedGroup() {
        val level = 2
        val big = joker(2)
        val small = joker(1)
        val wildCard = wild(level)
        val levelSpade = c(2, 0)
        val ace = c(14, 0)
        val king = c(13, 0)
        val three = c(3, 0)
        val sorted = Rules.sortedHand(
            listOf(three, king, wildCard, ace, small, levelSpade, big), level
        )
        eq(
            sorted.map { it.id },
            listOf(big, small, levelSpade, wildCard, ace, king, three).map { it.id },
            "sortedHand 强度降序、同强度花色升序（♠级牌在逢人配前）"
        )

        // orderedGroup：A2345 按 A-2-3-4-5
        val straight = listOf(c(5, 0), c(14, 2), c(3, 3), c(2, 0), c(4, 2))
        eq(
            AI.orderedGroup(straight, 6).map { it.rank },
            listOf(14, 2, 3, 4, 5),
            "orderedGroup A2345 升序"
        )
        // 10JQKA 按 10-J-Q-K-A
        val high = listOf(c(14, 0), c(12, 2), c(10, 3), c(13, 0), c(11, 2))
        eq(
            AI.orderedGroup(high, 2).map { it.rank },
            listOf(10, 11, 12, 13, 14),
            "orderedGroup 10JQKA 升序"
        )
        // 三带二三张在前对子在后，逢人配跟在所代表的组后
        val w = wild(2)
        val full = listOf(c(4, 0), c(8, 0), w, c(4, 2), c(8, 2))
        val orderedFull = AI.orderedGroup(full, 2)
        eq(orderedFull[0].rank, 8, "orderedGroup 三带二三张组在前")
        eq(orderedFull[1].rank, 8, "orderedGroup 三带二三张组在前 2")
        eq(orderedFull[2].id, w.id, "orderedGroup 逢人配跟在三张组后")
        eq(orderedFull[3].rank, 4, "orderedGroup 三带二对子组在后")
        eq(orderedFull[4].rank, 4, "orderedGroup 三带二对子组在后 2")
        // 连对逢人配摆在缺口位置
        val w2 = wild(2)
        val pairSeq = listOf(c(3, 0), c(3, 2), c(4, 0), c(4, 2), c(5, 0), w2)
        val orderedSeq = AI.orderedGroup(pairSeq, 2)
        eq(
            orderedSeq.map { it.rank }, listOf(3, 3, 4, 4, 5, 2),
            "orderedGroup 连对逢人配在缺口位置"
        )
        eq(orderedSeq.last().id, w2.id, "orderedGroup 连对末张为逢人配")
        // 非法组合退回强度排序
        val invalid = listOf(c(3, 0), c(13, 0))
        eq(
            AI.orderedGroup(invalid, 2).map { it.rank }, listOf(13, 3),
            "orderedGroup 非法组合退回 sortedHand"
        )
    }

    private fun testGenCombos() {
        val level = 2
        // 某点有对子也不放弃含该点的顺子；同花时生成同花顺
        val hand1 = listOf(
            c(3, 0), c(4, 0), c(5, 0), c(5, 2), c(6, 0), c(7, 0)
        )
        val combos1 = AI.genCombos(hand1, level)
        check(
            combos1.any {
                val i = Rules.analyze(it, level)
                i != null && i.type == ComboType.sflush && i.main == 7
            },
            "genCombos 生成同花顺（手里有对 5 也不放弃）"
        )
        // 通用顺子：异花也能生成
        val hand2 = listOf(
            c(3, 2), c(4, 0), c(5, 0), c(5, 3), c(6, 0), c(7, 0)
        )
        check(
            AI.genCombos(hand2, level).any {
                val i = Rules.analyze(it, level)
                i != null && i.type == ComboType.straight && i.main == 7
            },
            "genCombos 生成通用顺子"
        )
        // 炸弹生成各种张数（自然牌 + 可选逢人配）
        val hand3 = listOf(c(8, 0), c(8, 1), c(8, 2), c(8, 3), wild(level), c(3, 0))
        val bombSizes = AI.genCombos(hand3, level)
            .mapNotNull { Rules.analyze(it, level) }
            .filter { it.type == ComboType.bomb }
            .map { it.length }.toSet()
        check(bombSizes.contains(4) && bombSizes.contains(5),
            "genCombos 炸弹生成 4/5 张各种张数")
        // 天王炸、逢人配补同花顺、三带二、连对、钢板都能生成
        val hand4 = listOf(joker(1), joker(2), joker(1), joker(2), c(3, 0))
        check(
            AI.genCombos(hand4, level).any {
                Rules.analyze(it, level)?.type == ComboType.jokerBomb
            },
            "genCombos 生成天王炸"
        )
        val hand5 = listOf(c(9, 0), c(10, 0), c(11, 0), c(12, 0), wild(level), c(3, 2))
        check(
            AI.genCombos(hand5, level).any {
                Rules.analyze(it, level)?.type == ComboType.sflush
            },
            "genCombos 逢人配补同花顺（异花色牌留在手里）"
        )
        val hand6 = listOf(
            c(3, 0), c(3, 2), c(3, 3), c(4, 0), c(4, 2), c(4, 3),
            c(5, 0), c(5, 2)
        )
        val types6 = AI.genCombos(hand6, level)
            .mapNotNull { Rules.analyze(it, level)?.type }.toSet()
        check(types6.contains(ComboType.full), "genCombos 生成三带二")
        check(types6.contains(ComboType.pairSeq), "genCombos 生成连对")
        check(types6.contains(ComboType.trioSeq), "genCombos 生成钢板")
        // 生成结果全部合法且按 id 去重
        val all = AI.genCombos(hand6, level)
        check(all.all { Rules.analyze(it, level) != null }, "genCombos 结果全部合法")
        eq(
            all.map { cs -> cs.map { it.id }.sorted() }.toSet().size, all.size,
            "genCombos 按牌 id 去重"
        )
        check(AI.genCombos(emptyList(), level).isEmpty(), "genCombos 空手牌为空")
    }

    private fun testGroupHand() {
        val level = 2
        check(AI.groupHand(emptyList(), level).isEmpty(), "groupHand 空手牌为空")

        // 理牌不丢牌不重牌
        val deck = Rules.makeDeck()
        val hand = deck.filter { it.id % 4 == 0 }
        val groups = AI.groupHand(hand, level)
        eq(groups.sumOf { it.size }, hand.size, "groupHand 总张数不变")
        eq(
            groups.flatten().map { it.id }.toSet(),
            hand.map { it.id }.toSet(),
            "groupHand 不丢牌不重牌"
        )
        check(
            groups.all { Rules.analyze(it, level) != null },
            "groupHand 每列都是合法牌型"
        )

        // 理牌组同花顺：4 张 9 的炸弹不抢同花顺的 ♠9（v2.0.21）
        val spades = listOf(c(9, 0), c(10, 0), c(11, 0), c(12, 0), c(13, 0))
        val hand2 = spades + listOf(c(9, 2), c(9, 3), c(9, 1), c(3, 2))
        val groups2 = AI.groupHand(hand2, level)
        val sflushGroup = groups2.firstOrNull {
            Rules.analyze(it, level)?.type == ComboType.sflush
        }
        check(sflushGroup != null, "groupHand 理出同花顺（不被 4 炸拆掉）")
        eq(
            sflushGroup!!.map { it.id }.toSet(),
            spades.map { it.id }.toSet(),
            "groupHand 同花顺列为整组黑桃"
        )

        // 逢人配优先补同花顺而非凑小炸弹（3 张 K + 逢人配本可凑 4 炸）
        val spades2 = listOf(c(9, 0), c(10, 0), c(11, 0), c(12, 0))
        val w = wild(level)
        val hand3 = spades2 + listOf(w, c(13, 2), c(13, 3), c(13, 1))
        val groups3 = AI.groupHand(hand3, level)
        val sflush3 = groups3.firstOrNull {
            Rules.analyze(it, level)?.type == ComboType.sflush
        }
        check(sflush3 != null, "groupHand 逢人配优先补同花顺")
        eq(
            sflush3!!.map { it.id }.toSet(),
            (spades2 + w).map { it.id }.toSet(),
            "groupHand 同花顺列含逢人配"
        )
        check(
            groups3.none { Rules.analyze(it, level)?.type == ComboType.bomb },
            "groupHand 不为凑小炸弹拆同花顺"
        )

        // 强组合在左：天王炸列排在单张列之前
        val hand4 = listOf(joker(1), joker(2), joker(1), joker(2), c(3, 0), c(4, 2))
        val groups4 = AI.groupHand(hand4, level)
        eq(
            Rules.analyze(groups4.first(), level)?.type, ComboType.jokerBomb,
            "groupHand 天王炸列在最左"
        )
    }

    private fun testHintDoesNotBreakSflush() {
        val level = 2
        // v2.0.32：上家出单 10，手里同花顺 7-8-9-10-J（黑桃）+ 散牌 K♣。
        // 提示应先用散牌 K 管，而不是拆同花顺里的 J。
        val sflushCards = listOf(c(7, 0), c(8, 0), c(9, 0), c(10, 0), c(11, 0))
        val scatterK = c(13, 2)
        val hand = sflushCards + listOf(scatterK, c(3, 3))
        val last = combo(listOf(c(10, 2)), level, "上家单 10")

        val hints = AI.hint(hand, last, level)
        check(hints.isNotEmpty(), "hint 跟牌有候选")
        eq(hints.first().size, 1, "hint 首选为单张")
        eq(hints.first()[0].id, scatterK.id, "hint 先用散牌 K 管，不拆同花顺")
        val kIndex = hints.indexOfFirst { it.size == 1 && it[0].id == scatterK.id }
        val jIndex = hints.indexOfFirst {
            it.size == 1 && it[0].id == sflushCards.last().id
        }
        check(jIndex == -1 || kIndex < jIndex, "hint 散牌 K 排在同花顺 J 之前")

        val advice = AI.hintAdvice(
            hand, last, level,
            partnerWinning = false, partnerRemaining = 10,
            opponentMinRemaining = 10
        )
        check(advice.combos.isNotEmpty(), "hintAdvice 跟牌有候选")
        eq(
            advice.combos.first()[0].id, scatterK.id,
            "hintAdvice 先用散牌 K 管，不拆同花顺"
        )
    }

    private fun testFindLeadAndFollow() {
        val level = 2
        // 领出能一手走完直接走完（包括炸弹）
        val bombHand = listOf(c(8, 0), c(8, 1), c(8, 2), c(8, 3))
        eq(AI.findLead(bombHand, level, 10).size, 4, "findLead 一手走完")
        // 队友剩 ≤2 张出最小单张送队友
        val sendHand = listOf(c(9, 0), c(13, 2), c(3, 3))
        val send = AI.findLead(sendHand, level, 2)
        eq(send.size, 1, "findLead 送队友出单张")
        eq(send[0].rank, 3, "findLead 送队友出最小单张")
        // 领出优先成型组合
        val leadHand = listOf(
            c(3, 0), c(3, 2), c(3, 3), c(4, 0), c(4, 2), c(9, 0)
        )
        val lead = AI.findLead(leadHand, level, 10)
        eq(
            Rules.analyze(lead, level)?.type, ComboType.full,
            "findLead 优先三带二成型组合"
        )
        check(AI.findLead(emptyList(), level, 10).isEmpty(), "findLead 空手牌")

        // 跟牌用最小的非炸弹压
        val last10 = combo(listOf(c(10, 2)), level, "上家单 10")
        val followHand = listOf(c(11, 0), c(12, 2), c(13, 3), c(3, 0))
        val follow = AI.findFollow(followHand, last10, level, false, 10, 10)
        check(follow != null, "findFollow 能管上")
        eq(follow!![0].rank, 11, "findFollow 用最小的 J 管 10")

        // 无牌可管返回 null
        check(
            AI.findFollow(listOf(c(3, 0), c(4, 2)), combo(listOf(c(14)), level, "单 A"),
                level, false, 10, 10) == null,
            "findFollow 无牌可管不出"
        )

        // 队友正赢且牌不多不压队友
        check(
            AI.findFollow(followHand, last10, level, true, 5, 10) == null,
            "findFollow 队友正赢不压"
        )
        // 队友正赢但牌很多、自己手牌已少时用便宜非炸弹接过来
        val takeBack = AI.findFollow(
            listOf(c(11, 0), c(3, 0), c(4, 2)), last10, level, true, 20, 10
        )
        check(takeBack != null && takeBack[0].rank == 11,
            "findFollow 队友牌多时接过来领出")

        // 只有炸弹能压：不值得时忍住，对手告急时才炸
        val pairA = combo(listOf(c(14, 0), c(14, 2)), level, "对 A")
        val bombOnlyHand = listOf(
            c(8, 0), c(8, 1), c(8, 2), c(8, 3),
            c(3, 0), c(4, 2), c(5, 3), c(6, 0), c(7, 2), c(9, 3), c(10, 0)
        )
        check(
            AI.findFollow(bombOnlyHand, pairA, level, false, 10, 10) == null,
            "findFollow 只有炸弹能压且不值得时忍住"
        )
        val bombed = AI.findFollow(bombOnlyHand, pairA, level, false, 10, 2)
        check(bombed != null && bombed.size == 4,
            "findFollow 对手剩 2 张时炸")

        // 桌面不大却只能甩级牌、自己手牌还多、对手不告急：忍住
        val levelCard = c(2, 0)
        val holdHand = listOf(
            levelCard,
            c(3, 0), c(3, 2), c(4, 0), c(4, 2), c(5, 0), c(5, 2),
            c(6, 0), c(6, 2), c(7, 0), c(7, 2)
        )
        check(
            AI.findFollow(holdHand, last10, level, false, 10, 10) == null,
            "findFollow 忍住不甩级牌管小牌"
        )
        val forced = AI.findFollow(holdHand, last10, level, false, 10, 3)
        check(forced != null && forced[0].id == levelCard.id,
            "findFollow 对手告急时甩级牌管")

        // 能一手走完直接走完（哪怕压的是队友）
        val pairKHand = listOf(c(13, 0), c(13, 2))
        val pairQ = combo(listOf(c(12, 0), c(12, 2)), level, "对 Q")
        val finish = AI.findFollow(pairKHand, pairQ, level, true, 5, 10)
        check(finish != null && finish.size == 2, "findFollow 一手走完优先")
    }

    private fun testHintAdvice() {
        val level = 2
        val last10 = combo(listOf(c(10, 2)), level, "上家单 10")

        // 没有能管住的牌
        var advice = AI.hintAdvice(
            listOf(c(3, 0), c(4, 2)), combo(listOf(c(14)), level, "单 A"),
            level, false, 10, 10
        )
        check(advice.combos.isEmpty(), "hintAdvice 无牌可管无组合")
        check(advice.passAdvice != null, "hintAdvice 无牌可管给不出建议")

        // 队友正赢建议不出
        advice = AI.hintAdvice(
            listOf(c(13, 2), c(3, 0)), last10, level, true, 5, 10
        )
        check(advice.combos.isEmpty(), "hintAdvice 队友正赢无组合")
        check(advice.passAdvice != null, "hintAdvice 队友正赢给不出建议")

        // 对手剩 2 张跟牌封堵提示
        advice = AI.hintAdvice(
            listOf(c(11, 0), c(3, 0), c(4, 2)), last10, level, false, 10, 2
        )
        check(advice.combos.isNotEmpty(), "hintAdvice 封堵有组合")
        check(advice.note != null, "hintAdvice 对手剩 2 张有封堵说明")

        // 领出能一手出完排第一
        advice = AI.hintAdvice(
            listOf(c(13, 0), c(13, 2)), null, level, false, 10, 10
        )
        eq(advice.combos.first().size, 2, "hintAdvice 领出一手出完排第一")
        check(advice.note != null, "hintAdvice 一手出完有说明")

        // 队友剩 ≤2 张领出小单张送队友
        advice = AI.hintAdvice(
            listOf(c(9, 0), c(13, 2), c(3, 3)), null, level, false, 2, 10
        )
        eq(advice.combos.first().size, 1, "hintAdvice 送队友首选单张")
        eq(advice.combos.first()[0].rank, 3, "hintAdvice 送队友出最小单张")
        check(advice.note != null, "hintAdvice 送队友有说明")

        // 对手剩 1 张领出不送单张：首选不是单张
        advice = AI.hintAdvice(
            listOf(c(3, 0), c(3, 2), c(4, 0), c(9, 2)), null, level, false, 10, 1
        )
        check(advice.combos.isNotEmpty(), "hintAdvice 对手剩 1 张有组合")
        check(advice.combos.first().size > 1, "hintAdvice 对手剩 1 张不领单张")
        check(advice.note != null, "hintAdvice 对手剩 1 张有封堵说明")

        // hint 领出建议非空且全部合法
        val hand = listOf(c(3, 0), c(3, 2), c(4, 0), c(9, 2), c(13, 3))
        val hints = AI.hint(hand, null, level)
        check(hints.isNotEmpty(), "hint 领出有建议")
        check(hints.all { Rules.analyze(it, level) != null }, "hint 建议全部合法")
        check(
            AI.hint(listOf(c(3, 0)), combo(listOf(c(14)), level, "单 A"), level)
                .isEmpty(),
            "hint 无牌可管为空"
        )
    }

    private fun testDecide() {
        val level = 2
        val past = 0L

        // 领出决策（deadline 已过：不做采样轮次，仍按前瞻定案）
        val leadHand = listOf(c(3, 0), c(4, 2), c(9, 3), c(13, 0), c(6, 2))
        var decision = AI.decide(leadHand, null, level, false, 10, 10, past)
        check(decision.cards != null && decision.cards!!.isNotEmpty(),
            "decide 领出有出牌")
        check(decision.evaluated > 0, "decide 评估了候选组合")
        eq(decision.passes, 0, "decide deadline 已过 passes=0")
        check(
            Rules.analyze(decision.cards!!, level) != null,
            "decide 领出为合法牌型"
        )

        // 跟牌决定不出（队友正赢）
        val last10 = combo(listOf(c(10, 2)), level, "上家单 10")
        decision = AI.decide(
            listOf(c(11, 0), c(3, 0), c(4, 2)), last10, level, true, 5, 10, past
        )
        check(decision.cards == null, "decide 队友正赢决定不出")
        check(decision.evaluated > 0, "decide 不出也评估了候选")

        // 一手走完
        val pairQ = combo(listOf(c(12, 0), c(12, 2)), level, "对 Q")
        decision = AI.decide(
            listOf(c(13, 0), c(13, 2)), pairQ, level, false, 10, 10, past
        )
        check(decision.cards != null && decision.cards!!.size == 2,
            "decide 一手走完")

        // 真实思考：给足 deadline 时做满采样轮次再定案
        val deadline = System.currentTimeMillis() + 300
        decision = AI.decide(leadHand, null, level, false, 10, 10, deadline)
        check(decision.cards != null, "decide 真实思考有出牌")
        check(decision.passes >= 1, "decide 真实思考做了采样轮次")
    }
}
