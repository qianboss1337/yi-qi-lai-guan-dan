#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""「一起来掼蛋」规则引擎 Python 镜像测试。

把 Engine.swift 中 Rules.analyze / canBeat / strength / rankStrength
用 Python 等价实现（与 Swift 同逻辑），在 Linux 上验证牌型判定
细节。v2.1.7：序列牌型 main 按自然点数、逢人配歧义取最大、
三带二可带王对。运行：python3 test_engine.py
"""

# ---- 镜像实现（与 Engine.swift Rules 一一对应） ----

def is_wild(c, level):
    return c[1] == 1 and c[0] == level  # c = (rank, suit, joker)


def strength(c, level):
    rank, suit, joker = c
    if joker == 2:
        return 100
    if joker == 1:
        return 99
    if rank == level:
        return 90
    return rank


def rank_strength(r, level):
    return 90 if r == level else r


def face_of_val(v):
    return 14 if v in (1, 14) else v


def fullhouse_main(counts, ranks, w, level, joker_pair=False):
    # v2.1.7：枚举全部解释取 main 最大（88+44+逢人配=88844）；
    # joker_pair 时对子组为王对，三张组由其余 3 张组成。
    cand = list(ranks)
    if w > 0 and level not in cand:
        cand.append(level)
    best = None
    for a in cand:
        ca = counts.get(a, 0)
        if ca > 3:
            continue
        need_a = max(0, 3 - ca)
        if joker_pair:
            if sum(counts.values()) + w != 3:
                continue
            if need_a == w:
                m = rank_strength(a, level)
                best = m if best is None else max(best, m)
            continue
        for b in cand:
            if a == b:
                continue
            cb = counts.get(b, 0)
            if cb > 2:
                continue
            need_b = max(0, 2 - cb)
            if ca + cb + w != 5:
                continue
            if need_a + need_b == w:
                m = rank_strength(a, level)
                best = m if best is None else max(best, m)
    return best


def straight_info(counts, ranks, w, cards, level):
    # v2.1.7：main 按自然点数不放大；逢人配歧义枚举全部窗口
    # 取最大（3456+逢人配=34567 main=7），同花顺优先。
    if any(c > 1 for c in counts.values()):
        return None
    suits = {c[1] for c in cards if not is_wild(c, level)}
    flush = len(suits) <= 1
    best = None
    for s in range(1, 11):
        faces = [face_of_val(s + i) for i in range(5)]
        present = 0
        ok = True
        for r in ranks:
            if r not in faces:
                ok = False
                break
            present += 1
        if not ok or present + w != 5:
            continue
        top = s + 4
        main = 14 if top == 14 else top
        cand = (main, flush)
        if best is None or (cand[1], cand[0]) > (best[1], best[0]):
            best = cand
    return best


def seq_info(counts, ranks, w, groups, each, level):
    # v2.1.7：main 按自然点数；多窗口取最大。
    best = None
    s = 1
    while s <= 15 - groups:
        faces = [face_of_val(s + i) for i in range(groups)]
        ok = all(r in faces for r in ranks)
        need = used = 0
        if ok:
            for f in faces:
                c = counts.get(f, 0)
                used += c
                if c > each:
                    ok = False
                    break
                need += max(0, each - c)
        if ok and used + w == groups * each and need == w:
            top_val = s + groups - 1
            mr = top_val if (s == 1 and top_val <= 5) else face_of_val(top_val)
            best = mr if best is None else max(best, mr)
        s += 1
    return best


def analyze(cards, level):
    """返回 (type, main, length, bomb_power) 或 None。"""
    if not cards:
        return None
    n = len(cards)
    wilds = [c for c in cards if is_wild(c, level)]
    w = len(wilds)
    norm = [c for c in cards if not is_wild(c, level)]
    jokers = [c for c in norm if c[2]]
    counts = {}
    for c in norm:
        if not c[2]:
            counts[c[0]] = counts.get(c[0], 0) + 1
    ranks = sorted(counts.keys())

    if n == 4 and len(jokers) == 4:
        return ("jokerBomb", 1000, 4, 100)
    if (not jokers or (n <= 3 and len(jokers) == n)
            or (n == 5 and len(jokers) == 2
                and jokers[0][2] == jokers[1][2])):
        if n >= 4 and not jokers:  # 888+双王是三带二非5炸
            if len(ranks) == 1:
                return ("bomb", rank_strength(ranks[0], level), n, n)
            if not ranks:
                return ("bomb", 90, n, n)
        if n == 1:
            return ("single", strength(cards[0], level), 1, 0)
        if n == 2 and not jokers:
            if len(ranks) == 1:
                return ("pair", rank_strength(ranks[0], level), 2, 0)
            if not ranks:
                return ("pair", 90, 2, 0)
            if len(ranks) == 2 and w == 1:
                return ("pair", rank_strength(ranks[0], level), 2, 0)
        if n == 2 and len(jokers) == 2 and cards[0][2] == cards[1][2]:
            return ("pair", 100 if cards[0][2] == 2 else 99, 2, 0)
        if n == 3 and not jokers:
            if len(ranks) == 1:
                return ("trio", rank_strength(ranks[0], level), 3, 0)
            if not ranks:
                return ("trio", 90, 3, 0)
            if len(ranks) == 2 and w >= 1:
                tr = [r for r in ranks if counts[r] == 2]
                if tr:
                    return ("trio", rank_strength(tr[0], level), 3, 0)
            if len(ranks) == 1 and w == 2:
                return ("trio", rank_strength(ranks[0], level), 3, 0)
        if n == 5:
            fh = fullhouse_main(counts, ranks, w, level,
                                joker_pair=len(jokers) == 2)
            if fh is not None:
                return ("full", fh, 5, 0)
            st = (straight_info(counts, ranks, w, cards, level)
                  if not jokers else None)
            if st:
                if st[1]:
                    return ("sflush", st[0], 5, 5.5)
                return ("straight", st[0], 5, 0)
        if n == 6 and not jokers:
            ps = seq_info(counts, ranks, w, 3, 2, level)
            if ps is not None:
                return ("pairSeq", ps, 6, 0)
            ts = seq_info(counts, ranks, w, 2, 3, level)
            if ts is not None:
                return ("trioSeq", ts, 6, 0)
    return None


BOMB_CLASS = {"bomb", "sflush", "jokerBomb"}


def can_beat(info, last):
    if info is None:
        return False
    if last is None:
        return True
    a_bomb = info[0] in BOMB_CLASS
    b_bomb = last[0] in BOMB_CLASS
    if a_bomb and not b_bomb:
        return True
    if not a_bomb and b_bomb:
        return False
    if a_bomb and b_bomb:
        if info[3] != last[3]:
            return info[3] > last[3]
        return info[1] > last[1]
    if info[0] != last[0] or info[2] != last[2]:
        return False
    return info[1] > last[1]


# ---- 构造牌的简写：C(rank, suit) suit 0♠1♥2♣3♦；XW 小王 DW 大王 ----

def C(rank, suit=0):
    return (rank, suit, 0)


XW = (0, -1, 1)
DW = (0, -1, 2)

passed = 0


def check(cond, msg):
    global passed
    assert cond, msg
    passed += 1


def eq(cards, level, expected, msg):
    got = analyze(cards, level)
    check(got == expected, "%s: 期望 %r 实际 %r" % (msg, expected, got))


L = 2  # 默认打 2，逢人配 = 红桃 2
W = C(2, 1)  # 逢人配（打 2 时）

# strength / 级牌大小
check(strength(DW, L) == 100, "大王 100")
check(strength(XW, L) == 99, "小王 99")
check(strength(C(2, 0), L) == 90, "级牌 90")
check(strength(C(14, 0), L) == 14, "A=14")
check(strength(C(3, 0), L) == 3, "3=3")
check(strength(C(2, 0), 5) == 2, "非级牌 2 最小")
check(rank_strength(5, 5) == 90 and rank_strength(14, 5) == 14, "rankStrength")
check(strength(DW, L) > strength(XW, L) > strength(C(2, 0), L) > strength(C(14, 0), L),
      "王 > 级牌 > A")

# 单张 / 对子 / 三张
eq([C(3)], L, ("single", 3, 1, 0), "单张 3")
eq([C(14)], L, ("single", 14, 1, 0), "单张 A")
eq([W], L, ("single", 90, 1, 0), "单张逢人配 main=90")
eq([XW], L, ("single", 99, 1, 0), "单张小王")
eq([DW], L, ("single", 100, 1, 0), "单张大王")
eq([C(5), C(5, 2)], L, ("pair", 5, 2, 0), "对 5")
eq([C(5), W], L, ("pair", 5, 2, 0), "逢人配补对子")
eq([W, C(2, 1)], L, ("pair", 90, 2, 0), "两张逢人配对子 main=90")
eq([C(2, 0), C(2, 2)], L, ("pair", 90, 2, 0), "对级牌 main=90")
eq([XW, XW], L, ("pair", 99, 2, 0), "对小王")
eq([DW, DW], L, ("pair", 100, 2, 0), "对大王")
eq([C(7), C(7, 2), C(7, 3)], L, ("trio", 7, 3, 0), "三张 7")
eq([C(7), C(7, 2), W], L, ("trio", 7, 3, 0), "逢人配补三张")
eq([C(7), W, C(2, 1)], L, ("trio", 7, 3, 0), "两逢人配补三张")
eq([C(2, 0), C(2, 2), C(2, 3)], L, ("trio", 90, 3, 0), "三张级牌")

# 三带二
eq([C(8), C(8, 2), C(8, 3), C(4), C(4, 2)], L, ("full", 8, 5, 0), "三带二 88844")
# 88+44+逢人配：v2.1.7 歧义取最大，作 88844，main=8
eq([C(8), C(8, 2), W, C(4), C(4, 2)], L, ("full", 8, 5, 0), "逢人配补三带二（main取大点）")
eq([C(8), C(8, 2), C(8, 3), C(4), W], L, ("full", 8, 5, 0), "逢人配补三带二的对子组")
eq([C(8), C(8, 2), C(8, 3), W, C(2, 1)], L, ("bomb", 8, 5, 5), "888+两逢人配是5张炸弹非三带二")
eq([C(2, 0), C(2, 2), C(2, 3), C(4), C(4, 2)], L, ("full", 90, 5, 0), "级牌三带二 main=90")
# 33+55+逢人配：v2.1.7 三张组取大点 5
eq([C(3), C(3, 2), C(5), C(5, 2), W], L, ("full", 5, 5, 0), "双对+逢人配三带二 main 取大点")
# 三带二带王对（v2.1.7）
eq([C(8), C(8, 2), C(8, 3), DW, DW], L, ("full", 8, 5, 0), "888+双大王三带二")
eq([C(8), C(8, 2), C(8, 3), XW, XW], L, ("full", 8, 5, 0), "888+双小王三带二")
eq([C(8), C(8, 2), W, DW, DW], L, ("full", 8, 5, 0), "88+逢人配+双大王三带二")
eq([C(8), C(8, 2), C(8, 3), DW, XW], L, None, "大小王不能作三带二对子组")
eq([C(8), C(8, 2), DW, DW, C(4)], L, None, "88+双王+单张不是三带二")

# 顺子 / 同花顺
eq([C(3), C(4, 2), C(5, 3), C(6), C(7, 2)], L, ("straight", 7, 5, 0), "顺子 34567")
eq([C(3), C(4), C(5), C(6), C(7)], L, ("sflush", 7, 5, 5.5), "同花顺 34567")
eq([C(14), C(2, 2), C(3, 3), C(4), C(5, 2)], 7, ("straight", 5, 5, 0), "A2345 顺子 main=5")
eq([C(10), C(11, 2), C(12, 3), C(13), C(14, 2)], L, ("straight", 14, 5, 0), "10JQKA main=14")
eq([C(3), C(4, 2), C(6, 3), C(7), W], L, ("straight", 7, 5, 0), "逢人配补顺子缺口")
eq([C(3), C(4), C(6), C(7), W], L, ("sflush", 7, 5, 5.5), "逢人配补齐的同花顺")
# 红桃3456+逢人配：v2.1.7 歧义取最大作 34567 同花顺 main=7
eq([C(3, 1), C(4, 1), C(5, 1), C(6, 1), W], L, ("sflush", 7, 5, 5.5), "红桃同花顺+逢人配取最大")
eq([C(3), C(4, 2), C(5, 3), C(6), W], L, ("straight", 7, 5, 0), "3456+逢人配=34567 main=7")
# 级牌参与顺子：打 5 时 678910 的 main=10 不受影响；34567 main=7
eq([C(6), C(7, 2), C(8, 3), C(9), C(10, 2)], 5, ("straight", 10, 5, 0), "顺子含非顶级牌")
# 打 7 时 34567 顶张为级牌点数，main 按自然点数=7（v2.1.7，
# 不再放大为 90），压不过 10JQKA
eq([C(3), C(4, 2), C(5, 3), C(6), C(7, 0)], 7, ("straight", 7, 5, 0), "顺子顶张为级牌 main=自然点数")
check(not can_beat(analyze([C(3), C(4, 2), C(5, 3), C(6), C(7, 0)], 7),
                   analyze([C(10), C(11, 2), C(12, 3), C(13), C(14, 2)], 7)),
      "打7时34567压不过10JQKA")
# 打 5 时 A2345 main=5 自然点数
eq([C(14), C(2, 2), C(3, 3), C(4), C(5, 0)], 5, ("straight", 5, 5, 0), "A2345 打5 main=5")
# 同花顺顶张为级牌同样自然点数；单/对/炸弹保留级牌强度
eq([C(3), C(4), C(5), C(6), C(7)], 7, ("sflush", 7, 5, 5.5), "同花顺顶张级牌 main=7")
eq([C(7, 0)], 7, ("single", 90, 1, 0), "单张级牌仍 main=90")
eq([C(7, 0), C(7, 2)], 7, ("pair", 90, 2, 0), "对级牌仍 main=90")

# 连对 / 钢板
eq([C(3), C(3, 2), C(4), C(4, 2), C(5), C(5, 2)], L, ("pairSeq", 5, 6, 0), "连对 334455")
eq([C(14), C(14, 2), C(2, 0), C(2, 2), C(3), C(3, 2)], 7, ("pairSeq", 3, 6, 0), "A23 连对 main=3")
eq([C(12), C(12, 2), C(13), C(13, 2), C(14), C(14, 2)], L, ("pairSeq", 14, 6, 0), "QKA 连对")
eq([C(3), C(3, 2), C(4), C(4, 2), C(5), W], L, ("pairSeq", 5, 6, 0), "逢人配补连对")
eq([C(3), C(3, 2), C(3, 3), C(4), C(4, 2), C(4, 3)], L, ("trioSeq", 4, 6, 0), "钢板 333444")
eq([C(14), C(14, 2), C(14, 3), C(2, 0), C(2, 2), C(2, 3)], 7, ("trioSeq", 2, 6, 0), "A2 钢板 main=2")
eq([C(13), C(13, 2), C(13, 3), C(14), C(14, 2), C(14, 3)], L, ("trioSeq", 14, 6, 0), "KA 钢板")
eq([C(3), C(3, 2), C(3, 3), C(4), C(4, 2), W], L, ("trioSeq", 4, 6, 0), "逢人配补钢板")
# 连对/钢板顶张为级牌：main 自然点数（v2.1.7）
eq([C(5), C(5, 2), C(6), C(6, 2), C(7, 0), C(7, 2)], 7, ("pairSeq", 7, 6, 0), "连对顶张级牌 main=7")
eq([C(6), C(6, 2), C(6, 3), C(7, 0), C(7, 2), C(7, 3)], 7, ("trioSeq", 7, 6, 0), "钢板顶张级牌 main=7")

# 炸弹 / 天王炸
eq([C(6), C(6, 1), C(6, 2), C(6, 3)], L, ("bomb", 6, 4, 4), "4 张炸弹")
eq([C(6), C(6, 1), C(6, 2), C(6, 3), C(6)], L, ("bomb", 6, 5, 5), "5 张炸弹")
eq([C(6)] * 6, L, ("bomb", 6, 6, 6), "6 张炸弹")
eq([C(6), C(6, 2), C(6, 3), W], L, ("bomb", 6, 4, 4), "逢人配补炸弹")
eq([C(6), C(6, 2), W, C(2, 1)], L, ("bomb", 6, 4, 4), "两逢人配补炸弹")
eq([C(2, 0), C(2, 2), C(2, 3), W], L, ("bomb", 90, 4, 4), "级牌炸弹 main=90")
eq([XW, DW, XW, DW], L, ("jokerBomb", 1000, 4, 100), "天王炸")

# 无效牌型
eq([], L, None, "空牌无效")
eq([W, DW], L, None, "逢人配+大王对子无效")
eq([W, XW], L, None, "逢人配+小王对子无效")
eq([XW, DW], L, None, "大小王对子无效")
eq([C(3), C(4), C(5)], L, None, "3 张顺子无效")
eq([C(3), C(4, 2), C(5, 3), C(6), C(7, 2), C(8, 3)], L, None, "6 张顺子无效")
eq([C(3), C(5)], L, None, "两张不同点无效")
eq([C(3), C(3, 2), C(5)], L, None, "对+单三张无效")
eq([C(3), C(3, 2), C(3, 3), C(5)], L, None, "三带一无效")
eq([C(3), C(4, 2), C(5, 3), C(6), C(8, 2)], L, None, "断顺无效")
eq([C(3), C(3, 2), C(4), C(4, 2), C(6), C(6, 2)], L, None, "断连对无效")
eq([XW, XW, XW], L, None, "三张小王无效")
eq([C(6), C(6, 2), C(6, 3), DW], L, None, "三张+王非炸弹")
eq([C(11), C(12, 2), C(13, 3), C(14), C(2, 0)], 7, None, "JQKA2 不是顺子")
eq([C(3), C(3, 2), C(3, 3), C(4), C(4, 2), C(5)], L, None, "333445 无效")

# canBeat：同型比较
check(can_beat(analyze([C(5)], L), analyze([C(3)], L)), "单 5 压单 3")
check(not can_beat(analyze([C(3)], L), analyze([C(5)], L)), "单 3 不压单 5")
check(not can_beat(analyze([C(5)], L), analyze([C(5, 2)], L)), "同点单张不压")
check(can_beat(analyze([C(2, 0)], L), analyze([C(14)], L)), "级牌单压 A")
check(can_beat(analyze([XW], L), analyze([C(2, 0)], L)), "小王压级牌")
check(can_beat(analyze([DW], L), analyze([XW], L)), "大王压小王")
check(can_beat(analyze([C(9), C(9, 2)], L), analyze([C(8), C(8, 2)], L)), "对 9 压对 8")
check(not can_beat(analyze([C(9), C(9, 2)], L), analyze([C(8)], L)), "对子不能压单张")
check(can_beat(analyze([C(9), C(9, 2), C(9, 3), C(3), C(3, 2)], L),
               analyze([C(8), C(8, 2), C(8, 3), C(14), C(14, 2)], L)),
      "三带二比三张组")
check(can_beat(analyze([C(4), C(5, 2), C(6, 3), C(7), C(8, 2)], L),
               analyze([C(14), C(2, 2), C(3, 3), C(4, 3), C(5, 3)], 7)),
      "45678 顺子压 A2345")
check(can_beat(analyze([C(4), C(4, 2), C(5), C(5, 2), C(6), C(6, 2)], L),
               analyze([C(3), C(3, 2), C(4, 3), C(4, 1), C(5, 3), C(5, 1)], L)),
      "连对大小")
check(can_beat(analyze([C(3)], L), None), "领出恒可")

# canBeat：炸弹类
bomb4 = analyze([C(3)] * 4, L)
bomb5 = analyze([C(3)] * 5, L)
bomb6 = analyze([C(3)] * 6, L)
sflush = analyze([C(3), C(4), C(5), C(6), C(7)], L)
joker_bomb = analyze([XW, DW, XW, DW], L)
check(can_beat(bomb4, analyze([DW], L)), "4 炸压大王单张")
check(not can_beat(analyze([DW], L), bomb4), "单张不压炸弹")
check(can_beat(sflush, bomb4), "同花顺压 4 炸")
check(not can_beat(bomb4, sflush), "4 炸不压同花顺")
# bombPower: 4炸=4 < 5炸=5 < 同花顺=5.5 < 6炸=6（网页版数值）
check(can_beat(sflush, bomb5), "同花顺压 5 炸")
check(not can_beat(bomb5, sflush), "5 炸不压同花顺")
check(can_beat(bomb6, sflush), "6 炸压同花顺")
check(can_beat(bomb6, bomb5), "6 炸压 5 炸")
check(can_beat(joker_bomb, bomb6), "天王炸最大")
check(not can_beat(bomb6, joker_bomb), "6 炸不压天王炸")
check(can_beat(analyze([C(9)] * 4, L), analyze([C(3)] * 4, L)), "同张数炸弹比点数")
check(not can_beat(analyze([C(3)] * 4, L), analyze([C(9)] * 4, L)), "同张数小炸不压大炸")
check(can_beat(analyze([C(4), C(5), C(6), C(7), C(8)], L), sflush), "同花顺比 main")
check(can_beat(analyze([C(2, 0)] * 4, L), analyze([C(14)] * 4, L)), "级牌 4 炸压 A 4 炸")

print("全部 %d 个断言通过" % passed)
