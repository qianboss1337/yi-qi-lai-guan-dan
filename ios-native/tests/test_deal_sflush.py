#!/usr/bin/env python3
"""发牌真随机排查自测（v2.0.15，Hayden 决定就用真随机洗牌）。

镜像实际发牌代码：两副牌 108 张（每花色每点数 2 张 + 大小王各
2 张）、均匀洗牌（Python shuffle 与 Swift deck.shuffle() 同为
Fisher-Yates）、轮流发给四家每人 27 张。模拟 1000 局统计：
玩家纯同花顺出现率（自然约 31%）、含逢人配出现率、花色分布
均匀性，并校验每局 108 张完整无重复丢失。无控牌、无好牌倾斜。
"""
import random

GAMES = 1000


def make_deck():
    deck = []
    seq = 0
    for _ in range(2):
        for suit in range(4):
            for rank in range(2, 15):
                deck.append((seq, rank, suit, 0))
                seq += 1
    for _ in range(2):
        deck.append((seq, 0, -1, 1)); seq += 1
        deck.append((seq, 0, -1, 2)); seq += 1
    return deck


def has_pure_sflush(hand):
    for suit in range(4):
        ranks = {c[1] for c in hand if c[2] == suit}
        for start in range(1, 11):
            window = ([14, 2, 3, 4, 5] if start == 1
                      else list(range(start, start + 5)))
            if all(r in ranks for r in window):
                return True
    return False


def has_sflush_with_wild(hand, level):
    wild = sum(1 for c in hand if c[2] == 1 and c[1] == level)
    for suit in range(4):
        ranks = {c[1] for c in hand
                 if c[2] == suit and not (c[2] == 1 and c[1] == level)}
        for start in range(1, 11):
            window = ([14, 2, 3, 4, 5] if start == 1
                      else list(range(start, start + 5)))
            if sum(1 for r in window if r not in ranks) <= wild:
                return True
    return False


def main():
    rng = random.Random(20261212)
    levels = [2, 3, 5, 7, 10, 12, 14]
    pure = 0
    with_wild = 0
    suit_counts = [0, 0, 0, 0]
    rank_counts = {}
    for game in range(GAMES):
        level = levels[game % len(levels)]
        deck = make_deck()
        rng.shuffle(deck)               # Fisher-Yates 均匀洗牌
        hands = [deck[i::4] for i in range(4)]   # 轮流发牌
        ids = [c[0] for h in hands for c in h]
        assert len(ids) == 108 and len(set(ids)) == 108
        assert all(len(h) == 27 for h in hands)
        if has_pure_sflush(hands[0]):
            pure += 1
        if has_sflush_with_wild(hands[0], level):
            with_wild += 1
        for c in hands[0]:
            if c[2] >= 0:
                suit_counts[c[2]] += 1
                rank_counts[c[1]] = rank_counts.get(c[1], 0) + 1
    print(f"模拟 {GAMES} 局真随机发牌（无控牌）")
    print(f"玩家纯同花顺出现率: {pure / GAMES:.1%}（自然期望约 31%）")
    print(f"玩家同花顺出现率含逢人配: {with_wild / GAMES:.1%}")
    print(f"玩家手牌花色分布（每局均值，期望各 6.5）: "
          f"{[round(c / GAMES, 2) for c in suit_counts]}")
    print(f"玩家手牌点数分布（每局均值，期望各 2.0）: "
          f"{[round(rank_counts.get(r, 0) / GAMES, 2) for r in range(2, 15)]}")
    print("完整性: 每局 108 张无重复丢失、每人 27 张，全部通过")
    assert 0.24 < pure / GAMES < 0.38, pure / GAMES
    assert all(abs(c / GAMES - 6.5) < 0.35 for c in suit_counts)
    assert all(abs(rank_counts.get(r, 0) / GAMES - 2.0) < 0.25
               for r in range(2, 15))
    print("断言全部通过：洗牌均匀、分布均匀、同花顺率符合自然概率")


if __name__ == "__main__":
    main()
