#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v2.1.7 流程规则 Python 镜像测试。

镜像 GameState.swift 的接风领出、双贡分配/抗贡合计/先出者、
还贡兜底与倒计时超时领出不拆炸弹的判定口径（座位逆时针：
下家 = -1 mod 4，对家 = +2 mod 4）。运行：python3 test_rules_flow.py
"""

passed = 0


def check(cond, msg):
    global passed
    assert cond, msg
    passed += 1


# ---- 接风：赢家已走完、其余全不出 ----
def next_alive(seat, finished):
    n = seat
    while True:
        n = (n + 3) % 4
        if n not in finished:
            return n


def round_leader(last_seat, finished):
    """返回 (leader, is_jiefeng)。镜像 GameState.advance。"""
    if last_seat not in finished:
        return last_seat, False
    partner = (last_seat + 2) % 4
    if partner not in finished:
        return partner, True
    return next_alive(last_seat, finished), False


# 头游 seat0 出完，其余全不出 -> 对家 seat2 接风（不是下家 seat3）
check(round_leader(0, [0]) == (2, True), "头游出完对家接风")
check(round_leader(1, [1]) == (3, True), "seat1出完对家seat3接风")
check(round_leader(3, [3]) == (1, True), "seat3出完对家seat1接风")
# 对家也出完 -> 取下家（逆时针 -1，跳过已出完）
check(round_leader(0, [0, 2]) == (3, False), "对家也出完取下家")
check(round_leader(0, [0, 2, 3]) == (1, False), "对家下家都出完再跳")
# 赢家没出完 -> 自己重新领出
check(round_leader(0, []) == (0, False), "赢家未出完自己领出")
check(round_leader(2, [0]) == (2, False), "非头游赢家自己领出")


# ---- 进贡：分配 / 抗贡 / 先出 / 还贡兜底 ----
def strength(rank, joker, level):
    if joker == 2:
        return 100
    if joker == 1:
        return 99
    return 90 if rank == level else rank


def is_wild(card, level):
    rank, suit, joker = card
    return suit == 1 and rank == level


def gift_of(hand, level):
    cands = [c for c in hand if not is_wild(c, level)]
    return max(cands, key=lambda c: strength(c[0], c[2], level))


def back_of(hand, level):
    """还贡选牌：≤10 最小（非王非逢人配），无则兜底最小非王非逢人配。"""
    pool = [c for c in hand
            if not c[2] and not is_wild(c, level) and c[0] <= 10]
    if not pool:
        pool = [c for c in hand if not c[2] and not is_wild(c, level)]
    return min(pool, key=lambda c: strength(c[0], c[2], level)) if pool else None


def tribute_plan(finish, hands, level):
    """返回 (leader, [(giver, recv, gift), ...])；抗贡时计划为空、
    头游先出。镜像 GameState.doTribute。"""
    double_down = finish[1] % 2 == finish[0] % 2
    givers = [finish[3], finish[2]] if double_down else [finish[3]]
    big = sum(1 for g in givers for c in hands[g] if c[2] == 2)
    if big >= 2:
        return finish[0], []
    planned = [(g, gift_of(hands[g], level)) for g in givers]
    if len(planned) == 2:
        s0 = strength(planned[0][1][0], planned[0][1][2], level)
        s1 = strength(planned[1][1][0], planned[1][1][2], level)
        if s1 > s0:
            planned.reverse()
    receivers = [finish[0], finish[1]] if double_down else [finish[0]]
    plan = [(g, receivers[i], gift) for i, (g, gift) in enumerate(planned)]
    return planned[0][0], plan


def C(rank, suit=0):
    return (rank, suit, 0)


DW = (0, -1, 2)
XW = (0, -1, 1)
L = 2

# 单贡：末游 seat3 -> 头游 seat0，末游先出
hands = {0: [C(3)], 1: [C(4)], 2: [C(5)], 3: [C(14), C(6)]}
leader, plan = tribute_plan([0, 1, 2, 3], hands, L)
check(leader == 3 and plan == [(3, 0, C(14))], "单贡末游进A给头游并先出")

# 双下：头游0二游2，末游1贡K、三游3贡A -> 大牌A给头游0、
# 小牌K给二游2，进大牌的三游3先出
hands = {0: [C(3)], 1: [C(13), C(6)], 2: [C(5)], 3: [C(14), C(6, 2)]}
leader, plan = tribute_plan([0, 2, 3, 1], hands, L)
check(plan == [(3, 0, C(14)), (1, 2, C(13))], "双贡大牌给头游小牌给二游: %r" % plan)
check(leader == 3, "双贡进大牌者先出")

# 双下贡牌同大：末游的给头游，末游先出
hands = {0: [C(3)], 1: [C(14), C(6)], 2: [C(5)], 3: [C(14, 2), C(6, 2)]}
leader, plan = tribute_plan([0, 2, 3, 1], hands, L)
check(plan[0][0] == 1 and plan[0][1] == 0 and leader == 1,
      "双贡同大末游给头游并先出")

# 双下抗贡合计：两家各一张大王 -> 抗贡无人进，头游先出
hands = {0: [C(3)], 1: [DW, C(13)], 2: [C(5)], 3: [DW, C(14)]}
leader, plan = tribute_plan([0, 2, 3, 1], hands, L)
check(plan == [] and leader == 0, "双下两家合计两大王抗贡头游先出")

# 双下合计只有一张大王 -> 正常双贡（大王本身是贡牌）
hands = {0: [C(3)], 1: [DW, C(13)], 2: [C(5)], 3: [C(14), C(6)]}
leader, plan = tribute_plan([0, 2, 3, 1], hands, L)
check(plan == [(1, 0, DW), (3, 2, C(14))] and leader == 1,
      "双下合计一张大王不抗贡")

# 单贡抗贡：一人两张大王
hands = {0: [C(3)], 1: [C(4)], 2: [C(5)], 3: [DW, DW, C(14)]}
leader, plan = tribute_plan([0, 1, 2, 3], hands, L)
check(plan == [] and leader == 0, "单贡两大王抗贡")

# 还贡：有 ≤10 还最小；无 ≤10 兜底还最小非王非逢人配
check(back_of([C(11), C(4), C(13)], L) == C(4), "还贡还≤10最小")
check(back_of([C(11), C(13), C(14)], L) == C(11), "无≤10兜底还最小J")
check(back_of([DW, C(12), C(2, 1)], L) == C(12),
      "兜底不还王不还逢人配")
check(back_of([C(2, 0), C(11), C(4)], L) == C(4),
      "≤10池内按强度取最小（级牌90不优先）")


# ---- 超时领出不拆炸弹 ----
def timeout_lead(hints, bomb_groups):
    """hints: [(main, ids, is_bomb_class)]；排除部分动了炸弹类
    组的候选，非炸弹类优先，再取 main 最小。
    镜像 GameState.onCountdownTimeout。"""
    safe = [h for h in hints
            if all(len(g & h[1]) in (0, len(g)) for g in bomb_groups)]
    non_bomb = [h for h in safe if not h[2]]
    pool = non_bomb or safe or hints
    return min(pool, key=lambda x: (x[0], len(x[1])))


# 手里 3333 炸弹 + 单张9：单3 main最小但拆炸，应出单9
bomb = {1, 2, 3, 4}
hints = [(3, {1}, False), (9, {9}, False), (3, bomb, True)]
check(timeout_lead(hints, [bomb]) == (9, {9}, False),
      "超时领出不拆不甩炸弹出单9")
# 只剩炸弹：整组出
check(timeout_lead([(3, {1}, False), (3, bomb, True)], [bomb])
      == (3, bomb, True), "只剩炸弹整组领出")
# 同花顺同理不拆不甩
sf = {10, 11, 12, 13, 14}
hints = [(5, {10}, False), (8, {8}, False), (7, sf, True)]
check(timeout_lead(hints, [sf]) == (8, {8}, False),
      "超时领出不拆同花顺")

print("流程规则全部 %d 个断言通过" % passed)
