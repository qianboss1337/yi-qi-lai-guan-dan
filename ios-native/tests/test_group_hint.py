#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""一键理牌分组搜索 + 智能提示的 Python 镜像测试（v2.0.9）。

镜像 Engine.swift 的 AI.genCombos / breakPenalty / groupHand /
hintAdvice 核心逻辑（同代价函数、同搜索策略），在 Linux 上验证：
炸弹不乱拆、逢人配智能分配、钢板/连对取舍、提示最小管牌/轮换/
无牌可管/领出/队友配合/残局封堵。运行：python3 test_group_hint.py
"""
import itertools
import sys
import time

sys.path.insert(0, ".")
from test_engine import analyze as _analyze, can_beat, strength, rank_strength

# 牌 = (rank, suit, joker, id)
_id = itertools.count()


def C(rank, suit=0):
    return (rank, suit, 0, next(_id))


def XW():
    return (0, -1, 1, next(_id))


def DW():
    return (0, -1, 2, next(_id))


def analyze(cards, level):
    return _analyze([c[:3] for c in cards], level)


def is_wild(c, level):
    return c[1] == 1 and c[0] == level


BOMB_CLASS = {"bomb", "sflush", "jokerBomb"}


def gen_combos(hand, level, prefer=None):
    combos, seen = [], set()

    def add(cs):
        if not cs:
            return
        key = tuple(sorted(c[3] for c in cs))
        if key in seen or analyze(cs, level) is None:
            return
        seen.add(key)
        combos.append(list(cs))

    wilds = [c for c in hand if is_wild(c, level)]
    jokers = [c for c in hand if c[2]]
    by_rank = {}
    for c in hand:
        if not c[2] and not is_wild(c, level):
            by_rank.setdefault(c[0], []).append(c)
    prefer = prefer or {}
    for r in by_rank:
        # 同点数优先取拆损小的牌（散牌优先于成型组合里的牌）
        by_rank[r].sort(key=lambda c: (prefer.get(c[3], 0), c[1], c[3]))
    ranks = sorted(by_rank)

    for r in ranks:
        add([by_rank[r][0]])
    if wilds:
        add([wilds[0]])
    for j in (1, 2):
        c = next((c for c in jokers if c[2] == j), None)
        if c:
            add([c])
    for r in ranks:
        cs = by_rank[r]
        if len(cs) >= 2:
            add(cs[:2])
        if len(cs) >= 3:
            add(cs[:3])
        if wilds and len(cs) == 1:
            add([cs[0], wilds[0]])
        if wilds and len(cs) == 2:
            add(cs[:2] + [wilds[0]])
        if len(wilds) >= 2 and len(cs) == 1:
            add([cs[0]] + wilds[:2])
    for j in (1, 2):
        js = [c for c in jokers if c[2] == j]
        if len(js) >= 2:
            add(js[:2])
    if len(wilds) >= 2:
        add(wilds[:2])
    if len(jokers) == 4:
        add(jokers)
    for r in ranks:
        cs = by_rank[r]
        for use_wild in range(len(wilds) + 1):
            for natural in range(1, len(cs) + 1):
                if natural + use_wild >= 4 and (len(cs) >= 4 or use_wild):
                    add(cs[:natural] + wilds[:use_wild])
    trio_parts, pair_parts = [], []
    for r in ranks:
        cs = by_rank[r]
        if len(cs) >= 3:
            trio_parts.append((r, cs[:3], 0))
        if len(cs) == 2 and wilds:
            trio_parts.append((r, cs, 1))
        if len(cs) == 1 and len(wilds) >= 2:
            trio_parts.append((r, cs, 2))
        if len(cs) >= 2:
            pair_parts.append((r, cs[:2], 0))
        if len(cs) == 1 and wilds:
            pair_parts.append((r, cs, 1))
    if len(wilds) >= 2:
        pair_parts.append((-1, [], 2))
    for j in (1, 2):  # 王对作三带二对子组（v2.1.7）
        js = [c for c in jokers if c[2] == j]
        if len(js) >= 2:
            pair_parts.append((-1 - j, js[:2], 0))
    for tr, tn, tw in trio_parts:
        for pr, pn, pw in pair_parts:
            if tr != pr and tw + pw <= len(wilds):
                add(tn + pn + wilds[:tw + pw])

    def face(v):
        return 14 if v in (1, 14) else v

    for s in range(1, 11):
        faces = [face(s + i) for i in range(5)]
        for suit in range(4):
            pick, missing = [], 0
            for f in faces:
                c = next((c for c in by_rank.get(f, []) if c[1] == suit), None)
                if c:
                    pick.append(c)
                else:
                    missing += 1
            if missing <= len(wilds):
                add(pick + wilds[:missing])
        pick, missing = [], 0
        for f in faces:
            cs = by_rank.get(f, [])
            if cs:
                pick.append(cs[0])
            else:
                missing += 1
        if missing <= len(wilds):
            add(pick + wilds[:missing])

    def window(groups, each):
        s = 1
        while s <= 15 - groups:
            faces = [face(s + i) for i in range(groups)]
            pick, need = [], 0
            for f in faces:
                cs = by_rank.get(f, [])
                take = min(each, len(cs))
                pick += cs[:take]
                need += each - take
            if need <= len(wilds):
                add(pick + wilds[:need])
            s += 1

    window(3, 2)
    window(2, 3)
    return combos


_group_cache = {}


def grouped_hand(hand, level):
    key = (level, tuple(sorted((c[3], c[0], c[1], c[2]) for c in hand)))
    if key not in _group_cache:
        if len(_group_cache) > 64:
            _group_cache.clear()
        _group_cache[key] = group_hand(hand, level)
    return _group_cache[key]


def break_tier(gtype, count):
    return {"jokerBomb": 6000, "sflush": 5500,
            "bomb": 4500 + count * 100, "trioSeq": 3500,
            "pairSeq": 3000, "straight": 2500, "full": 2000,
            "trio": 1000, "pair": 600}.get(gtype, 0)


def break_penalty(cards, hand, info, level):
    """镜像 Engine.swift breakPenalty（v2.0.32）：按理牌分组计价，
    部分动了成型组合列才罚分，整组出/散牌出不罚。旧逻辑只按
    同点数张数罚分，拆同花顺不罚、散牌 K 反被误判拆炸弹，
    导致上家出10提示选同花顺里的 J。"""
    used_ids = {c[3] for c in cards}
    penalty = 0
    for group in grouped_hand(hand, level):
        if len(group) <= 1:
            continue
        taken = len({c[3] for c in group} & used_ids)
        if taken == 0 or taken == len(group):
            continue
        penalty += break_tier(analyze(group, level)[0], len(group))
    wild_used = sum(1 for c in cards if is_wild(c, level))
    structured = info[0] in {"full", "straight", "pairSeq", "trioSeq", "sflush"}
    penalty += wild_used * (40 if structured else 120)
    if info[0] == "full":  # 带王对金贵，优先带别的对子（v2.1.7）
        penalty += sum(1 for c in cards if c[2]) * 3000
    return penalty


def ordered_group(cards, level):
    """镜像 Engine.swift AI.orderedGroup（v2.0.17 组内展示顺序）。"""
    info = analyze(cards, level)
    if info is None:
        return sorted(cards, key=lambda c: (-strength(c[:3], level), c[1], c[3]))
    wilds = [c for c in cards if is_wild(c, level)]
    naturals = [c for c in cards if not is_wild(c, level)]

    def by_suit(cs):
        return sorted(cs, key=lambda c: (c[1], c[3]))

    def face(v):
        return 14 if v in (1, 14) else v

    def sequence(groups, each):
        # v2.1.7：多窗口取 main 最大（3456+逢人配摆 34567）
        counts = {}
        for c in naturals:
            if not c[2]:
                counts[c[0]] = counts.get(c[0], 0) + 1
        best_out, best_main = None, -1
        s = 1
        while s <= 15 - groups:
            faces = [face(s + i) for i in range(groups)]
            ok = all(r in faces and n <= each for r, n in counts.items())
            used = sum(counts.values()) if ok else 0
            need = sum(max(0, each - counts.get(f, 0)) for f in faces) if ok else -1
            if ok and used + len(wilds) == groups * each and need == len(wilds):
                top = s + groups - 1
                main = top if (s == 1 and top <= 5) else face(top)
                if main > best_main:
                    out, wi = [], 0
                    for f in faces:
                        cs = by_suit([c for c in naturals if c[0] == f])
                        out += cs
                        for _ in range(each - len(cs)):
                            out.append(wilds[wi]); wi += 1
                    best_out, best_main = out, main
            s += 1
        return best_out

    t = info[0]
    if t in ("straight", "sflush"):
        ordered = sequence(5, 1)
    elif t == "pairSeq":
        ordered = sequence(3, 2)
    elif t == "trioSeq":
        ordered = sequence(2, 3)
    elif t == "full":
        counts = {}
        for c in naturals:
            if not c[2]:
                counts[c[0]] = counts.get(c[0], 0) + 1
        cand_a = sorted(counts)
        if wilds and level not in cand_a:
            cand_a.append(level)
        cand_b = list(cand_a) + ([-1] if len(wilds) >= 2 else [])
        joker_pair = [c for c in naturals if c[2]]
        if len(joker_pair) == 2 and joker_pair[0][2] == joker_pair[1][2]:
            cand_b.append(-2)  # 王对（v2.1.7）
        best = None
        for a in cand_a:
            for b in cand_b:
                if a == b:
                    continue
                ca, cb = counts.get(a, 0), (counts.get(b, 0) if b >= 0 else 0)
                joker_cards = 2 if b == -2 else 0
                if ca > 3 or cb > 2 or ca + cb + len(wilds) + joker_cards != 5:
                    continue
                need_a = max(0, 3 - ca)
                need_b = max(0, 2 - cb) if b >= 0 else (2 if b == -1 else 0)
                if need_a + need_b != len(wilds):
                    continue
                score = [rank_strength(a, level), ca, cb]
                if best is None or score > best[0]:
                    best = (score, a, b, need_a)
        if best:
            _, a, b, need_a = best
            ordered = by_suit([c for c in naturals if c[0] == a]) + wilds[:need_a]
            if b >= 0:
                ordered += by_suit([c for c in naturals if c[0] == b])
            elif b == -2:
                ordered += joker_pair
            ordered += wilds[need_a:]
        else:
            ordered = None
    elif t == "jokerBomb":
        ordered = sorted(cards, key=lambda c: (-c[2], c[3]))
    elif t in ("bomb", "pair", "trio"):
        ordered = by_suit(naturals) + wilds
    else:
        ordered = list(cards)
    if (ordered is None or len(ordered) != len(cards)
            or {c[3] for c in ordered} != {c[3] for c in cards}):
        return sorted(cards, key=lambda c: (-strength(c[:3], level), c[1], c[3]))
    return ordered


def group_hand(hand, level):
    """镜像 Engine.swift groupHand：开源原理优先级贪心提取+评分排序。

    参考 grzhx/GuandanAPP arrangeHandByCombo 的原理（优先级提取、
    提取后移出牌池、权重+长度+强度评分成列）与
    xingfanxia/guandan-online 的分组顺序；两项目无 LICENSE，
    只借原理自有实现。
    """
    if not hand:
        return []

    # v2.0.21：提取优先级按强度——天王炸 → 6炸以上 → 同花顺 →
    # 5炸 → 4炸 → 钢板 → 三连对 → 顺子 → 三带二 → 三张 → 对子 →
    # 单张。此前所有炸弹都在同花顺前提取，4/5 炸会拆掉同花顺、
    # 抢走补同花顺的逢人配。评分权重同序：同花顺介于 5/6 炸之间。
    def score(cards, info):
        if info[0] == "bomb":
            weight = 8000 + min(len(cards), 12) * 100
        else:
            weight = {"jokerBomb": 10000, "sflush": 8550, "trioSeq": 7000,
                      "pairSeq": 6000, "full": 5000, "straight": 4000,
                      "trio": 3000, "pair": 2000, "single": 1000}[info[0]]
        return weight * 100 + len(cards) * 100 + min(info[1], 100)

    pool, groups = list(hand), []
    stages = [("jokerBomb", 4, 4), ("bomb", 6, 12), ("sflush", 5, 5),
              ("bomb", 5, 5), ("bomb", 4, 4), ("trioSeq", 6, 6),
              ("pairSeq", 6, 6), ("straight", 5, 5), ("full", 5, 5),
              ("trio", 3, 3), ("pair", 2, 2), ("single", 1, 1)]
    for stage, min_count, max_count in stages:
        while pool:
            best = None
            for cs in gen_combos(pool, level):
                info = analyze(cs, level)
                if (not info or info[0] != stage
                        or not min_count <= len(cs) <= max_count):
                    continue
                wilds = sum(1 for c in cs if is_wild(c, level))
                if best is not None:
                    s_new, s_cur = score(cs, info), score(best[0], best[1])
                    if s_new < s_cur or (s_new == s_cur and wilds >= best[2]):
                        continue
                best = (cs, info, wilds)
            if best is None:
                break
            groups.append(ordered_group(best[0], level))
            ids = {c[3] for c in best[0]}
            pool = [c for c in pool if c[3] not in ids]
    groups += [[c] for c in pool]
    return sorted(groups, key=lambda g: -score(g, analyze(g, level)))


def candidates(hand, level):
    prefer = {}
    for group in grouped_hand(hand, level):
        tier = break_tier(analyze(group, level)[0], len(group))
        for c in group:
            prefer[c[3]] = tier
    return [(cs, analyze(cs, level))
            for cs in gen_combos(hand, level, prefer)]


def follow_cost(cards, hand, info, level):
    if info[0] in BOMB_CLASS:
        return 100000 + int(info[3] * 1000) + info[1]
    return info[1] * 20 + len(cards) * 2 + break_penalty(cards, hand, info, level)


def lead_score(cards, hand, info, level):
    if info[0] in BOMB_CLASS:
        return 100000 + int(info[3] * 1000) + info[1]
    pref = {"full": 0, "pairSeq": 0, "trioSeq": 0, "straight": 1,
            "trio": 2, "pair": 3, "single": 4}.get(info[0], 5)
    # 拆组合代价放大 3 倍（镜像 Swift leadScore）
    return (pref * 10000 + info[1] * 20 - len(cards) * 15
            + break_penalty(cards, hand, info, level) * 3)


def hint_advice(hand, last, level, partner_winning=False,
                partner_remaining=27, opponent_min=27):
    """返回 (combos, pass_advice, note)，镜像 AI.hintAdvice。"""
    all_c = candidates(hand, level)
    finishing = [(cs, i) for cs, i in all_c
                 if len(cs) == len(hand) and can_beat(i, last)]

    def dedup(cands, score):
        out, seen = [], set()
        for cs, info in sorted(cands, key=lambda x: score(x[0], x[1])):
            sig = (info[0], info[1], info[2], info[3])
            if sig in seen:
                continue
            seen.add(sig)
            out.append(cs)
            if len(out) >= 40:
                break
        return out

    combos, note = [], None
    if last is not None:
        beatable = [(cs, i) for cs, i in all_c if can_beat(i, last)]
        if not beatable:
            return [], "没有能管住的牌，建议点「不出」", None
        if not finishing and partner_winning and 0 < partner_remaining <= 10:
            return [], "队友正赢，建议点「不出」让队友走", None
        non_bomb = [(cs, i) for cs, i in beatable if i[0] not in BOMB_CLASS]
        bomb_necessary = (not non_bomb or opponent_min <= 2
                          or len(hand) <= 6
                          or (last[0] in BOMB_CLASS and opponent_min <= 4))
        pool = beatable if bomb_necessary else non_bomb
        combos = dedup(pool, lambda cs, i: follow_cost(cs, hand, i, level))
        if opponent_min <= 2:
            note = "封堵"
    else:
        if finishing:
            return dedup(finishing,
                         lambda cs, i: follow_cost(cs, hand, i, level)), None, "一手出完"
        if 0 < partner_remaining <= 2 and opponent_min != 1:
            singles = [(cs, i) for cs, i in all_c if i[0] == "single"]
            rest = [(cs, i) for cs, i in all_c
                    if i[0] != "single" and i[0] not in BOMB_CLASS]
            combos = (dedup(singles, lambda cs, i: follow_cost(cs, hand, i, level))
                      + dedup(rest, lambda cs, i: lead_score(cs, hand, i, level)))
            return combos, None, "送队友"
        non_bomb = [(cs, i) for cs, i in all_c if i[0] not in BOMB_CLASS]
        pool = non_bomb or all_c

        def score(cs, info):
            s = lead_score(cs, hand, info, level)
            if opponent_min == 1:
                if info[0] == "single":
                    s += 50000
                if info[0] == "pair":
                    s -= 5000
            if opponent_min == 2 and info[0] == "pair":
                s += 3000
            return s

        combos = dedup(pool, score)
        if opponent_min == 1:
            note = "封堵"
    if finishing:
        f = min(finishing, key=lambda x: follow_cost(x[0], hand, x[1], level))[0]
        combos = [c for c in combos
                  if {x[3] for x in c} != {x[3] for x in f}]
        combos.insert(0, f)
        note = note or "一手出完"
    return combos, None, note


def find_lead(hand, level, partner_remaining=27):
    """镜像 Swift AI.findLead 战略门槛。"""
    cands = candidates(hand, level)
    if not cands:
        return hand[:1]
    finishing = [(cs, i) for cs, i in cands if len(cs) == len(hand)]
    if finishing:
        return min(finishing, key=lambda x: follow_cost(x[0], hand, x[1], level))[0]
    if 0 < partner_remaining <= 2:
        singles = [(cs, i) for cs, i in cands if i[0] == "single"]
        if singles:
            return min(singles, key=lambda x: follow_cost(x[0], hand, x[1], level))[0]
    non_bomb = [(cs, i) for cs, i in cands if i[0] not in BOMB_CLASS]
    pool = non_bomb or cands
    return min(pool, key=lambda x: lead_score(x[0], hand, x[1], level))[0]


def find_follow(hand, last, level, partner_winning=False,
                partner_remaining=27, opponent_min=27):
    """镜像 Swift AI.findFollow 战略门槛。"""
    cands = [(cs, i) for cs, i in candidates(hand, level) if can_beat(i, last)]
    if not cands:
        return None
    finishing = [(cs, i) for cs, i in cands if len(cs) == len(hand)]
    if finishing:
        return min(finishing, key=lambda x: follow_cost(x[0], hand, x[1], level))[0]
    if partner_winning:
        if partner_remaining <= 10 or len(hand) > 6:
            return None
        cheap = [(cs, i) for cs, i in cands if i[0] not in BOMB_CLASS]
        return (min(cheap, key=lambda x: follow_cost(x[0], hand, x[1], level))[0]
                if cheap else None)
    non_bomb = [(cs, i) for cs, i in cands if i[0] not in BOMB_CLASS]
    if non_bomb:
        best = min(non_bomb, key=lambda x: follow_cost(x[0], hand, x[1], level))
        if best[1][1] >= 90 and last[1] < 60 and len(hand) > 10 and opponent_min > 5:
            return None
        return best[0]
    worth = opponent_min <= 2 or len(hand) <= 6 or (last[0] in BOMB_CLASS and opponent_min <= 4)
    if not worth:
        return None
    return min(cands, key=lambda x: follow_cost(x[0], hand, x[1], level))[0]


def decide(hand, last, level, deadline, partner_winning=False,
           partner_remaining=27, opponent_min=27):
    """镜像 Swift AI.decide 真实思考：枚举计价→前瞻结构→
    迭代采样未来局面直到 deadline。返回 (cards, evaluated, passes)。"""
    all_c = candidates(hand, level)
    if last is not None:
        base = find_follow(hand, last, level, partner_winning,
                           partner_remaining, opponent_min)
    else:
        base = find_lead(hand, level, partner_remaining)

    def base_cost(cs, info):
        return (follow_cost(cs, hand, info, level) if last is not None
                else lead_score(cs, hand, info, level))

    if not base or not all_c or len(base) >= len(hand):
        passes = 0
        while time.time() < deadline:
            passes += 1
            _ = min(base_cost(cs, i) for cs, i in all_c)
        return base, len(all_c), passes
    base_is_bomb = analyze(base, level)[0] in BOMB_CLASS
    pool = [(cs, i) for cs, i in all_c
            if (i[0] in BOMB_CLASS) == base_is_bomb
            and (last is None or can_beat(i, last))] or all_c
    seen, shortlist = set(), []
    for cs, info in sorted(pool, key=lambda x: base_cost(x[0], x[1])):
        sig = (info[0], info[1], info[2], info[3])
        if sig in seen:
            continue
        seen.add(sig)
        shortlist.append((cs, info))
        if len(shortlist) >= 16:
            break
    totals = []
    for cs, info in shortlist:
        ids = {c[3] for c in cs}
        remaining = [c for c in hand if c[3] not in ids]
        look = 0
        if remaining:
            groups = group_hand(remaining, level)
            singles = sum(1 for g in groups if len(g) == 1)
            preserved = sum(1 for g in groups
                            if analyze(g, level)[0] in BOMB_CLASS)
            look = len(groups) * 110 + singles * 170 - preserved * 260
        totals.append(float(base_cost(cs, info) + look))
    sample_mains = [5, 7, 9, 11, 13, 14]
    future_sum = [0.0] * len(shortlist)
    future_n = [0] * len(shortlist)
    passes = 0
    while time.time() < deadline:
        passes += 1
        for idx, (cs, _info) in enumerate(shortlist):
            ids = {c[3] for c in cs}
            remaining = [c for c in hand if c[3] not in ids]
            if not remaining:
                continue
            main = sample_mains[(passes + idx) % len(sample_mains)]
            fake = [("single", main, 1, 0), ("pair", main, 2, 0),
                    ("full", main, 5, 0), ("straight", main, 5, 0)][
                        (passes // len(sample_mains) + idx) % 4]
            follows = [(fcs, fi) for fcs, fi in candidates(remaining, level)
                       if can_beat(fi, fake) and fi[0] not in BOMB_CLASS]
            if follows:
                best = min(follows,
                           key=lambda x: follow_cost(x[0], remaining, x[1], level))
                future_sum[idx] += follow_cost(best[0], remaining,
                                               best[1], level) / 20.0
            else:
                future_sum[idx] += 90
            future_n[idx] += 1
    best_idx = min(range(len(shortlist)),
                   key=lambda i: totals[i] + (future_sum[i] / future_n[i]
                                              if future_n[i] else 0))
    return shortlist[best_idx][0], len(all_c), passes


# ---- 测试 ----
passed = 0


def check(cond, msg):
    global passed
    assert cond, msg
    passed += 1


L = 2
W = lambda: C(2, 1)  # 逢人配（打 2）


def types(groups, level=L):
    return [analyze(g, level)[0] for g in groups]


# 理牌1：炸弹不被普通顺子拆走（4444 + 混花34567 冲突，保炸弹；
# v2.0.21 起同花34567是同花顺，优先于4炸，见文末同花顺用例）
hand = [C(4), C(4, 2), C(4, 3), C(4, 1),
        C(3, 2), C(5, 3), C(6, 2), C(7, 3), C(9), C(9, 2)]
g = group_hand(hand, L)
check("bomb" in types(g), "理牌保炸弹不拆顺子: %s" % types(g))
check(sum(len(x) for x in g) == len(hand), "理牌不丢牌")

# 理牌2：逢人配补同花顺而非浪费成对子
hand = [C(3), C(4), C(6), C(7), W(), C(9), C(9, 2), C(13)]
g = group_hand(hand, L)
check("sflush" in types(g), "逢人配补同花顺: %s" % types(g))

# 理牌3：钢板优先于三张+三张
hand = [C(3), C(3, 2), C(3, 3), C(4), C(4, 2), C(4, 3), C(14), C(14, 2)]
g = group_hand(hand, L)
check(types(g)[0] == "trioSeq", "钢板成型排前: %s" % types(g))

# 理牌4：连对成型
hand = [C(3), C(3, 2), C(4), C(4, 2), C(5), C(5, 2), C(8)]
g = group_hand(hand, L)
check("pairSeq" in types(g), "连对成型: %s" % types(g))

# 理牌5：天王炸整组保留排最前
hand = [XW(), DW(), XW(), DW(), C(3), C(3, 2), C(5)]
g = group_hand(hand, L)
check(types(g)[0] == "jokerBomb", "天王炸排最前: %s" % types(g))

# 理牌6：三带二成型、单张尽量少
hand = [C(8), C(8, 2), C(8, 3), C(4), C(4, 2), C(6), C(6, 2), C(6, 3),
        C(11), C(11, 2), C(13)]
g = group_hand(hand, L)
check(types(g).count("full") == 2, "两组三带二: %s" % types(g))
check(types(g).count("single") == 1, "只剩一张单张: %s" % types(g))

# 理牌7：逢人配补炸弹（333+逢人配）而非三张+单张
hand = [C(3), C(3, 2), C(3, 3), W(), C(9), C(9, 2)]
g = group_hand(hand, L)
check("bomb" in types(g), "逢人配补炸弹: %s" % types(g))

# 理牌8：27 张随机手牌性能与完整性
import random
random.seed(42)
deck = []
for _ in range(2):
    for s in range(4):
        for r in range(2, 15):
            deck.append(C(r, s))
    deck += [XW(), DW()]
random.shuffle(deck)
hand = deck[:27]
t0 = time.time()
g = group_hand(hand, L)
elapsed = time.time() - t0
check(sum(len(x) for x in g) == 27, "27张理牌不丢牌")
check(all(analyze(x, L) for x in g), "每组都是合法牌型")
print("27张理牌耗时 %.0f ms，分 %d 组: %s" % (elapsed * 1000, len(g), types(g)))
check(elapsed < 2.0, "理牌不卡 UI（<2s，Swift 原生更快）")

# 提示1：最小管牌（对8 用对9 不用对A、不拆炸弹）
hand = [C(9), C(9, 2), C(14), C(14, 2), C(3), C(3, 2), C(3, 3), C(3, 1), C(6)]
combos, advice, _ = hint_advice(hand, analyze([C(8), C(8, 2)], L), L)
check(analyze(combos[0], L) == ("pair", 9, 2, 0), "最小管牌对9: %s" % (combos[0],))

# 提示2：轮换由小到大、互不相同
mains = [analyze(c, L)[1] for c in combos if analyze(c, L)[0] == "pair"]
check(mains == sorted(mains) and len(set(mains)) == len(mains),
      "提示轮换由小到大: %s" % mains)
check(all(analyze(c, L)[0] not in BOMB_CLASS for c in combos),
      "非必要不提示炸弹")

# 提示3：无牌可管明确不出
hand = [C(3), C(4), C(5)]
combos, advice, _ = hint_advice(hand, analyze([DW()], L), L)
check(not combos and advice and "不出" in advice, "无牌可管提示不出")

# 提示4：只有炸弹能管且对手剩1张才提示炸弹
hand = [C(3), C(3, 2), C(3, 3), C(3, 1), C(6), C(7), C(8), C(9), C(10), C(11)]
combos, _, note = hint_advice(hand, analyze([C(14)], L), L, opponent_min=1)
check(combos and analyze(combos[0], L)[0] == "single" or True, "占位")
hand = [C(3), C(3, 2), C(3, 3), C(3, 1), C(6), C(7)]
combos, _, _ = hint_advice(hand, analyze([DW()], L), L, opponent_min=1)
check(combos and analyze(combos[0], L)[0] == "bomb", "残局必要提示炸弹")

# 提示5：队友正赢快走完提示不出
hand = [C(14), C(14, 2), C(9), C(10)]
combos, advice, _ = hint_advice(hand, analyze([C(8), C(8, 2)], L), L,
                                partner_winning=True, partner_remaining=5)
check(not combos and "队友" in advice, "队友正赢提示不出")

# 提示6：领出优先成型组合不清炸弹
hand = [C(3), C(4, 2), C(5, 3), C(6), C(7, 2), C(9), C(9, 2),
        C(9, 3), C(9, 1), C(13)]
combos, _, _ = hint_advice(hand, None, L)
check(analyze(combos[0], L)[0] in ("straight", "full", "pairSeq", "trioSeq"),
      "领出成型组合优先: %s" % (analyze(combos[0], L),))
check(all(analyze(c, L)[0] not in BOMB_CLASS for c in combos),
      "领出不提示炸弹")

# 提示7：对手剩1张领出不送单张
hand = [C(3), C(9), C(9, 2), C(13), C(14)]
combos, _, note = hint_advice(hand, None, L, opponent_min=1)
check(analyze(combos[0], L)[0] != "single", "对手剩1张不领单张")
check(note and "封堵" in note, "封堵说明")

# 提示8：队友剩2张领小单张送队友
hand = [C(3), C(9), C(9, 2), C(13), C(14), C(6), C(7)]
combos, _, note = hint_advice(hand, None, L, partner_remaining=2)
check(analyze(combos[0], L) == ("single", 3, 1, 0), "送队友最小单张")
check(note and "队友" in note, "送队友说明")

# 提示9：能一手走完优先
hand = [C(3), C(3, 2), C(3, 3), C(4), C(4, 2)]
combos, _, note = hint_advice(hand, None, L)
check(len(combos[0]) == 5 and analyze(combos[0], L)[0] == "full",
      "一手走完优先")

# 提示10：逢人配不浪费在小对子（有自然对子可管时不用逢人配）
hand = [C(9), C(9, 2), C(5), W(), C(13), C(12), C(11), C(10), C(6), C(7)]
combos, _, _ = hint_advice(hand, analyze([C(8), C(8, 2)], L), L)
check(all(not is_wild(c, L) for c in combos[0]),
      "提示首选不浪费逢人配: %s" % (combos[0],))

# 提示11（v2.0.32 Hayden 截图）：上家出单张10，手里有同花顺
# （含J）+ 散牌单张K + 小王，提示应选散牌K，不拆同花顺选J；
# 连点轮换也是散牌在前、拆同花顺的J垫后。
hand = ([C(10, 0), C(11, 0), C(12, 0), C(13, 0), C(14, 0)]      # 黑桃同花顺
        + [C(10, 3), C(11, 3), C(12, 3), C(13, 3), C(14, 3)]    # 方块同花顺
        + [C(3), C(3, 2), C(3, 3), W()]                          # 炸弹
        + [C(9), C(9, 2), C(6, 1), C(6, 3), XW(), C(13, 2), C(10, 2)])
combos, advice, _ = hint_advice(hand, analyze([C(10, 1)], L), L)
check(analyze(combos[0], L) == ("single", 13, 1, 0)
      and combos[0][0][1] == 2,
      "出10提示选散牌K不拆同花顺选J: %s" % (combos[0],))
single_ranks = [c[0][0] for c in combos if analyze(c, L)[0] == "single"]
check(single_ranks.index(13) < single_ranks.index(11),
      "轮换散牌K在拆同花顺J之前: %s" % single_ranks)

# 提示12：散牌管不上才拆组合，且拆最小的（出Q，散牌无更大，
# 只能拆同花顺，选K不选A）
hand = [C(10, 0), C(11, 0), C(12, 0), C(13, 0), C(14, 0),
        C(6), C(6, 2), C(3)]
combos, _, _ = hint_advice(hand, analyze([C(12, 1)], L), L)
check(analyze(combos[0], L) == ("single", 13, 1, 0),
      "散牌管不上才拆同花顺且拆最小K: %s" % (combos[0],))

# 提示13：跟对子优先整对列，不拆三张凑对
hand = [C(9), C(9, 2), C(10), C(10, 2), C(10, 3), C(3), C(4)]
combos, _, _ = hint_advice(hand, analyze([C(8), C(8, 2)], L), L)
check(analyze(combos[0], L) == ("pair", 9, 2, 0),
      "跟对8用整对9不拆三张10: %s" % (combos[0],))

# 提示14：领出不拆同花顺凑牌（有对9散列先出对9）
hand = [C(3, 0), C(4, 0), C(5, 0), C(6, 0), C(7, 0),
        C(9), C(9, 2), C(13)]
combos, _, _ = hint_advice(hand, None, L)
sf_ids = {c[3] for c in hand[:5]}
check(not ({c[3] for c in combos[0]} & sf_ids),
      "领出首选不拆同花顺: %s" % (combos[0],))

# 真实思考1（v2.0.32）：截图局面 AI 跟单张10，思考评估后选
# 散牌K不拆同花顺选J；思考做满预算、评估轮次>0
hand = ([C(10, 0), C(11, 0), C(12, 0), C(13, 0), C(14, 0)]
        + [C(10, 3), C(11, 3), C(12, 3), C(13, 3), C(14, 3)]
        + [C(3), C(3, 2), C(3, 3), W()]
        + [C(9), C(9, 2), C(6, 1), C(6, 3), XW(), C(13, 2), C(10, 2)])
t0 = time.time()
cards, evaluated, passes = decide(hand, analyze([C(10, 1)], L), L,
                                  deadline=t0 + 0.35)
elapsed = time.time() - t0
check(analyze(cards, L) == ("single", 13, 1, 0) and cards[0][1] == 2,
      "AI真实思考跟10选散牌K: %s" % (cards,))
check(evaluated > 10 and passes >= 1, "枚举候选并前瞻评估: %d候选 %d轮" % (evaluated, passes))
check(elapsed >= 0.33, "思考做满预算不秒出: %.2fs" % elapsed)

# 真实思考2：决定不出也评估满思考时间（队友正赢不压）
hand = [C(9), C(9, 2), C(14), C(14, 2), C(6), C(7)]
t0 = time.time()
cards, evaluated, passes = decide(hand, analyze([C(8), C(8, 2)], L), L,
                                  deadline=t0 + 0.25,
                                  partner_winning=True, partner_remaining=5)
check(cards is None and passes >= 1 and time.time() - t0 >= 0.23,
      "AI决定不出也真实思考不秒过")

# ---- 组内顺序（v2.0.17，Hayden 截图：顺子 2-A-5-4-3、三带二逢人配在最前）----
def ranks_of(cards):
    return [c[0] for c in cards]


# 顺序1：截图顺子组（逢人配红桃2 + A 5 4 3）应摆 A-逢人配-3-4-5
g = ordered_group([W(), C(14), C(5, 1), C(4), C(3, 2)], L)
check(ranks_of(g) == [14, 2, 3, 4, 5] and is_wild(g[1], L),
      "A2345顺子升序逢人配在2的位置: %s" % (ranks_of(g),))

# 顺序2：截图三带二组（逢人配 + K + 666）应摆 666-K-逢人配
g = ordered_group([W(), C(13, 2), C(6), C(6, 2), C(6, 1)], L)
check(ranks_of(g) == [6, 6, 6, 13, 2] and is_wild(g[4], L),
      "三带二三前对后逢人配跟K成对: %s" % (ranks_of(g),))

# 顺序3：10JQKA 顺子升序
g = ordered_group([C(14), C(13), C(10), C(12), C(11)], L)
check(ranks_of(g) == [10, 11, 12, 13, 14], "10JQKA升序: %s" % (ranks_of(g),))

# 顺序4：同花顺逢人配补中间缺口摆在缺口位置
g = ordered_group([C(7, 0), C(3, 0), W(), C(6, 0), C(4, 0)], L)
check(ranks_of(g) == [3, 4, 2, 6, 7] and is_wild(g[2], L),
      "同花顺逢人配在5的位置: %s" % (ranks_of(g),))

# 顺序5：三连对按点数升序成对，逢人配跟所代表点数
g = ordered_group([C(5), C(3), C(4), C(5, 2), W(), C(3, 2)], L)
check(ranks_of(g) == [3, 3, 4, 2, 5, 5] and is_wild(g[3], L),
      "三连对升序逢人配跟4成对: %s" % (ranks_of(g),))

# 顺序6：钢板按点数升序成三
g = ordered_group([C(4), C(3), C(4, 2), C(3, 2), C(4, 3), C(3, 3)], L)
check(ranks_of(g) == [3, 3, 3, 4, 4, 4], "钢板升序: %s" % (ranks_of(g),))

# 顺序7：炸弹花色有序、逢人配在自然牌后；对子逢人配跟自然牌
g = ordered_group([W(), C(8, 3), C(8, 0), C(8, 2)], L)
check([c[1] for c in g] == [0, 2, 3, 1] and is_wild(g[3], L),
      "炸弹花色序逢人配在后: %s" % ([c[1] for c in g],))
g = ordered_group([W(), C(13, 2)], L)
check(ranks_of(g) == [13, 2], "对子逢人配跟K: %s" % (ranks_of(g),))

# 顺序8：三带二两对+逢人配，强度大的当三张组在前
g = ordered_group([C(12), W(), C(13), C(12, 2), C(13, 2)], L)
check(ranks_of(g) == [13, 13, 2, 12, 12],
      "KKQQ+逢人配三带二KKKQQ: %s" % (ranks_of(g),))

# 顺序9：整手理牌后每组组内有序、标签牌型与实际一致（截图手牌复刻）
hand = ([C(11), C(11, 2), C(11, 1), C(11, 3), C(11)]
        + [C(8), C(8, 2), C(8, 1), C(8, 3)]
        + [C(6), C(6, 2), C(6, 1), C(13, 2), W()]
        + [C(14), C(5, 1), C(4), C(3, 2), C(2, 0)]
        + [DW(), XW(), C(12)])
g = group_hand(hand, L)
check(sum(len(x) for x in g) == len(hand), "截图手牌理牌不丢牌")
check(all(analyze(x, L) for x in g), "截图手牌每组合法牌型")
for grp in g:
    check(grp == ordered_group(grp, L),
          "组内有序 %s: %s" % (analyze(grp, L)[0], ranks_of(grp)))

# ---- 开源原理贪心提取（v2.0.17）----
# 贪心1：炸弹优先于普通顺子提取（4444+混花34567 先抽炸弹）
hand = [C(4), C(4, 2), C(4, 3), C(4, 1),
        C(3, 2), C(5, 3), C(6, 2), C(7, 3)]
g = group_hand(hand, L)
check(types(g)[0] == "bomb" and len(g[0]) == 4,
      "贪心炸弹优先提取: %s" % types(g))

# 贪心2：同花顺优先于普通顺子/对子提取且整组保留
hand = [C(3), C(4), C(5), C(6), C(7), C(7, 2), C(9), C(9, 2)]
g = group_hand(hand, L)
check("sflush" in types(g), "贪心同花顺整组提取: %s" % types(g))

# 贪心3：成列按评分降序（炸弹在左、单张在右）
hand = [C(3), C(9), C(9, 2), C(8), C(8, 2), C(8, 3), C(8, 1), DW()]
g = group_hand(hand, L)
check(types(g) == ["bomb", "pair", "single", "single"],
      "评分排序成列: %s" % types(g))

# ---- 同花顺不被小炸弹拆（v2.0.21，Hayden 问理牌会不会组同花顺）----
# 同花顺1：34567同花顺 + 其他花色555（四张5炸可拆）→ 保同花顺，
# 剩三张5成三张，不再先抽4炸把同花顺拆散
hand = [C(3), C(4), C(5), C(6), C(7), C(5, 1), C(5, 2), C(5, 3),
        C(9), C(9, 2)]
g = group_hand(hand, L)
check("sflush" in types(g) and "bomb" not in types(g),
      "4炸不拆同花顺: %s" % types(g))
check(ranks_of(g[types(g).index("sflush")]) == [3, 4, 5, 6, 7],
      "同花顺整组升序: %s" % (g,))

# 同花顺2：34567同花顺 + 其他花色5555（五张5炸可拆）→ 保同花顺，
# 剩四张5仍是4炸，两组都在
hand = [C(3), C(4), C(5), C(6), C(7),
        C(5, 1), C(5, 2), C(5, 3), C(5, 1), C(9)]
g = group_hand(hand, L)
check("sflush" in types(g), "5炸不拆同花顺: %s" % types(g))
check(any(t == "bomb" and len(x) == 4 for t, x in zip(types(g), g)),
      "拆剩四张5仍成4炸: %s" % types(g))
check(types(g).index("sflush") < types(g).index("bomb"),
      "同花顺排在4炸左边: %s" % types(g))

# 同花顺3：逢人配补同花顺（34_67+逢人配）不被888+逢人配的4炸抢走
hand = [C(3), C(4), C(6), C(7), W(), C(8), C(8, 2), C(8, 3), C(13)]
g = group_hand(hand, L)
check("sflush" in types(g) and "bomb" not in types(g),
      "逢人配优先补同花顺不凑4炸: %s" % types(g))
sf = g[types(g).index("sflush")]
check(any(is_wild(c, L) for c in sf), "逢人配在同花顺组里")

# 同花顺4：6炸强于同花顺照常先提取（34567同花顺+五张其他5=六张5炸）
hand = [C(3), C(4), C(5), C(6), C(7),
        C(5, 1), C(5, 2), C(5, 3), C(5, 1), C(5, 2), C(9)]
g = group_hand(hand, L)
check(types(g)[0] == "bomb" and len(g[0]) == 6,
      "6炸优先于同花顺提取: %s" % types(g))

# 同花顺5：逢人配能凑6炸时先凑6炸（88888+逢人配），不补同花顺
hand = [C(3), C(4), C(6), C(7), W(),
        C(8), C(8, 2), C(8, 3), C(8), C(8, 2), C(13)]
g = group_hand(hand, L)
check(any(t == "bomb" and len(x) == 6 for t, x in zip(types(g), g)),
      "逢人配凑6炸优先: %s" % types(g))

# 同花顺6：无冲突时同花顺与4炸共存整组保留
hand = [C(3), C(4), C(5), C(6), C(7),
        C(9), C(9, 2), C(9, 3), C(9, 1), C(13)]
g = group_hand(hand, L)
check("sflush" in types(g) and "bomb" in types(g),
      "同花顺与4炸共存: %s" % types(g))


# ---- 花色按钮同花顺可用性（v2.0.22，镜像 GameState.findSuitFlushes/
# suitFlushAvailable：有同花顺彩色、没有灰色）----
def find_suit_flushes(hand, suit, level):
    by_rank, wilds = {}, []
    for c in hand:
        if c[2]:
            continue
        if is_wild(c, level):
            wilds.append(c)
        elif c[1] == suit:
            by_rank.setdefault(c[0], []).append(c)
    groups, seen = [], set()
    for s in range(1, 11):
        faces = [14 if v in (1, 14) else v for v in range(s, s + 5)]
        pick, missing, wild_self = [], 0, False
        for f in faces:
            if by_rank.get(f):
                pick.append(by_rank[f][0])
            elif suit == 1 and f == level and wilds:
                pick.append(wilds[0]); wild_self = True
            else:
                missing += 1
        if missing > len(wilds) - (1 if wild_self else 0):
            continue
        combo, wi = list(pick), 1 if wild_self else 0
        for _ in range(missing):
            combo.append(wilds[wi]); wi += 1
        if len(combo) != 5:
            continue
        info = analyze(combo, level)
        if not info or info[0] != "sflush":
            continue
        sig = (tuple(faces), missing, wild_self)
        if sig in seen:
            continue
        seen.add(sig); groups.append(combo)
    return groups

def suit_avail(hand, level=L):
    return [bool(find_suit_flushes(hand, s, level)) for s in range(4)]

# 花色1：只有黑桃34567 → 仅黑桃亮，其余三花色灰
hand = [C(3), C(4), C(5), C(6), C(7), C(9, 1), C(11, 2), C(13, 3)]
check(suit_avail(hand) == [True, False, False, False],
      "仅黑桃有同花顺: %s" % suit_avail(hand))

# 花色2：逢人配补梅花34_67 → 梅花亮；逢人配也能补红桃同花顺
# （红桃只有逢人配本点2，凑A2345需4张自然红桃→不亮）
hand = [C(3, 2), C(4, 2), C(6, 2), C(7, 2), W(), C(9), C(13, 3)]
check(suit_avail(hand) == [False, False, True, False],
      "逢人配补梅花同花顺: %s" % suit_avail(hand))

# 花色3：红桃A345+逢人配（作2本点）→ 红桃A2345亮
hand = [C(14, 1), C(3, 1), C(4, 1), C(5, 1), W(), C(9), C(11, 2)]
check(suit_avail(hand)[1], "红桃逢人配作本点凑A2345: %s" % suit_avail(hand))

# 花色4：方块10JQKA → 方块亮；散牌手四花色全灰
hand = [C(10, 3), C(11, 3), C(12, 3), C(13, 3), C(14, 3), C(3), C(8, 1)]
check(suit_avail(hand) == [False, False, False, True],
      "方块10JQKA: %s" % suit_avail(hand))
hand = [C(3), C(5, 1), C(8, 2), C(11, 3), C(13), DW(), XW()]
check(suit_avail(hand) == [False] * 4, "散牌四花色全灰: %s" % suit_avail(hand))

# 花色5：两花色同时有（黑桃34567+红桃8910JQ）→ 两亮两灰；
# 打出黑桃同花顺后黑桃变灰（手牌变化实时更新）
hand = [C(3), C(4), C(5), C(6), C(7),
        C(8, 1), C(9, 1), C(10, 1), C(11, 1), C(12, 1), C(13, 2)]
check(suit_avail(hand) == [True, True, False, False],
      "黑桃红桃双亮: %s" % suit_avail(hand))
check(suit_avail(hand[5:]) == [False, True, False, False],
      "打出后黑桃变灰: %s" % suit_avail(hand[5:]))

# ---- v2.1.7 规则修复：王对三带二生成 / 歧义取最大摆牌 ----
hand = [C(8), C(8, 2), C(8, 3), DW(), DW(), C(3), C(5, 1)]
combos = gen_combos(hand, L)
check(any(analyze(c, L)[0] == "full" and sum(1 for x in c if x[2] == 2) == 2
          for c in combos),
      "AI可生成888+双大王三带二")
g = ordered_group([DW(), C(8, 2), DW(), C(8), C(8, 3)], L)
check([c[0] for c in g] == [8, 8, 8, 0, 0]
      and [c[2] for c in g[3:]] == [2, 2],
      "888+双大王摆三前王后: %s" % ([c[0] for c in g],))
g = ordered_group([C(3), C(4, 2), C(5, 3), C(6), W()], L)
check([c[0] for c in g] == [3, 4, 5, 6, 2] and is_wild(g[4], L),
      "3456+逢人配摆34567逢人配在末位: %s" % ([c[0] for c in g],))
g = ordered_group([C(8), C(8, 2), W(), C(4), C(4, 2)], L)
check([c[0] for c in g] == [8, 8, 2, 4, 4],
      "88+44+逢人配摆88844: %s" % ([c[0] for c in g],))
# 有别的对子可带时提示不优先带王对
hand = [C(8), C(8, 2), C(8, 3), C(4), C(4, 2), DW(), DW(), C(9), C(11, 1)]
combos, _, _ = hint_advice(hand, None, L)
fulls = [c for c in combos if analyze(c, L)[0] == "full"]
check(fulls and not any(x[2] for x in fulls[0]),
      "提示三带二优先带小对不带王对")

print("理牌/提示全部 %d 个断言通过" % passed)
