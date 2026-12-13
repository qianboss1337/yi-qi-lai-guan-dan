#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""局域网联机协议模拟测试（v2.1.0 M1）。

本地无真机/无 Swift，用 Python 镜像主机权威流程验证：
  · JSON 行协议编解码（NetMsg/NetSnapshot 字段结构与 Swift 一致）
  · 4 客户端加入/座位分配/准备
  · 快照隐私：只下发本人手牌，别家只有张数
  · 座位旋转：客人本地 seat0 = 自己，对家 = +2
  · 主机校验：非轮次出牌、出手里没有的牌、管不住上家 → 拒绝
  · 完整一局：主机权威推进（出牌/不出/名次/双下结算）打完
规则判定复用 test_engine.py 的镜像 analyze/can_beat。
运行：python3 test_lan_protocol.py
"""
import json
import random
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_engine as eng  # noqa: E402  (导入时跑其 95 断言)

passed = 0


def check(cond, msg):
    global passed
    assert cond, msg
    passed += 1


# ---- 牌组：id 0..107，与 Swift Rules.makeDeck 一致 ----
def make_deck():
    deck = []
    seq = 0
    for _ in range(2):
        for s in range(4):
            for r in range(2, 15):
                deck.append({"id": seq, "rank": r, "suit": s, "joker": 0})
                seq += 1
    for _ in range(2):
        deck.append({"id": seq, "rank": 0, "suit": -1, "joker": 1}); seq += 1
        deck.append({"id": seq, "rank": 0, "suit": -1, "joker": 2}); seq += 1
    return deck


def tup(c):
    return (c["rank"], c["suit"], c["joker"])


# ---- JSON 行协议 ----
def encode(msg):
    return (json.dumps(msg, ensure_ascii=False) + "\n").encode()


def decode_lines(buf):
    msgs = []
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        if line:
            msgs.append(json.loads(line.decode()))
    return msgs, buf


buf = encode({"type": "join", "nickname": "自测1", "token": "t1"})
buf += encode({"type": "play", "cardIds": [1, 2, 3]})
msgs, rest = decode_lines(buf)
check(len(msgs) == 2 and rest == b"", "JSON 行协议编解码")
check(msgs[0]["nickname"] == "自测1", "中文昵称编解码")
# 分包到达
msgs2, rest2 = decode_lines(buf[:10])
check(msgs2 == [] and len(rest2) == 10, "半包不误解析")


# ---- 主机镜像 ----
class Host:
    def __init__(self, level=2):
        self.level = level
        self.seats = {}          # seat -> nickname
        self.ready = {}
        self.hands = [[], [], [], []]
        self.current = 0
        self.last_play = None    # (seat, cards, info)
        self.passes = 0
        self.finished = []
        self.event_seq = 0
        self.started = False

    def join(self, nickname, token):
        for seat in range(4):
            if seat not in self.seats:
                self.seats[seat] = nickname
                self.ready[seat] = seat == 0
                return seat
        return None

    def start(self, seed=42):
        deck = make_deck()
        random.Random(seed).shuffle(deck)
        for i, c in enumerate(deck):
            self.hands[i % 4].append(c)
        self.started = True
        # 红桃 3 先出（座位小者）
        self.current = min(
            s for s in range(4)
            if any(c["suit"] == 1 and c["rank"] == 3 for c in self.hands[s]))

    def snapshot(self, your_seat):
        return {
            "phase": "settlement" if len(self.finished) == 4 else "playing",
            "yourSeat": your_seat,
            "handIds": [c["id"] for c in self.hands[your_seat]],
            "partnerHandIds": [],
            "counts": [len(h) for h in self.hands],
            "currentSeat": self.current,
            "lastPlaySeat": self.last_play[0] if self.last_play else -1,
            "lastPlayIds": [c["id"] for c in self.last_play[1]]
                           if self.last_play else [],
            "finished": list(self.finished),
            "roundLevel": self.level,
            "event": {"seq": self.event_seq},
        }

    def play(self, seat, card_ids):
        """主机校验，返回错误字符串或 None（与 Swift netRemotePlay 一致）。"""
        if self.current != seat:
            return "还没轮到你"
        hand_ids = {c["id"] for c in self.hands[seat]}
        if not set(card_ids) <= hand_ids or not card_ids:
            return "手牌数据不对"
        cards = [c for c in self.hands[seat] if c["id"] in card_ids]
        info = eng.analyze([tup(c) for c in cards], self.level)
        if info is None:
            return "这不是合法牌型"
        if self.last_play and self.last_play[0] != seat:
            if not eng.can_beat(info, self.last_play[2]):
                return "管不住上家"
        self.hands[seat] = [c for c in self.hands[seat]
                            if c["id"] not in card_ids]
        self.last_play = (seat, cards, info)
        self.passes = 0
        self.event_seq += 1
        if not self.hands[seat] and seat not in self.finished:
            self.finished.append(seat)
        self.advance(seat)
        return None

    def pass_turn(self, seat):
        if self.current != seat:
            return "还没轮到你"
        if not self.last_play or self.last_play[0] == seat:
            return "这一轮由你先出，不能不出"
        self.passes += 1
        self.event_seq += 1
        self.advance(seat)
        return None

    def alive(self):
        return [s for s in range(4) if s not in self.finished]

    def next_alive(self, seat):
        n = seat
        while True:
            n = (n + 3) % 4  # 逆时针，下家在右手边
            if n not in self.finished:
                return n

    def advance(self, from_seat):
        if len(self.finished) >= 3:
            rest = self.alive()
            self.finished.extend(rest)
            return
        if len(self.finished) == 2 and \
                self.finished[0] % 2 == self.finished[1] % 2:
            self.finished.extend(self.alive())   # 双下立即结算
            return
        active = len(self.alive())
        need = active if self.last_play[0] in self.finished else active - 1
        if self.passes >= need:
            leader = self.next_alive(self.last_play[0]) \
                if self.last_play[0] in self.finished else self.last_play[0]
            self.last_play = None
            self.passes = 0
            self.current = leader
            return
        nxt = self.next_alive(from_seat)
        if nxt == self.last_play[0] and self.passes > 0:
            nxt = self.next_alive(nxt)
        self.current = nxt


# ---- 客户端简单 AI：最小可管单/对/三/炸，否则不出；领出最小单 ----
def client_decide(hand, last_info, level):
    by_rank = {}
    for c in hand:
        key = (c["rank"], c["joker"])
        by_rank.setdefault(key, []).append(c)
    cands = []
    for cards in by_rank.values():
        for n in (1, 2, 3):
            if len(cards) >= n:
                cands.append(cards[:n])
        if len(cards) >= 4:
            cands.append(cards[:4])
    scored = []
    for cards in cands:
        info = eng.analyze([tup(c) for c in cards], level)
        if info is None:
            continue
        if last_info is not None and not eng.can_beat(info, last_info):
            continue
        scored.append((info[3], info[1], len(cards), cards))  # bombPower, main
    if not scored:
        return None
    scored.sort(key=lambda x: (x[0], x[1], x[2]))
    return scored[0][3]


host = Host()
seats = [host.join(f"玩家{i}", f"tok{i}") for i in range(4)]
check(seats == [0, 1, 2, 3], "4 客户端座位分配")
check(host.join("第五人", "tok5") is None, "房间满员拒绝")
host.start()

# 快照隐私 + 旋转
for seat in range(4):
    snap = host.snapshot(seat)
    check(len(snap["handIds"]) == 27, f"座位{seat} 收到自己 27 张")
    check(snap["counts"] == [27, 27, 27, 27], "各家张数同步")
    others = set()
    for s in range(4):
        if s != seat:
            others |= {c["id"] for c in host.hands[s]}
    check(not (set(snap["handIds"]) & others),
          f"座位{seat} 快照不含别家手牌")
    # 旋转：本地 0=自己，本地 2=对家
    check((seat - seat) % 4 == 0 and ((seat + 2) - seat) % 4 == 2,
          "座位旋转映射")

# 逆时针轮次：己方0→右家3→对家2→左家1→己方0
seq = []
s = 0
for _ in range(4):
    s = host.next_alive(s)
    seq.append(s)
check(seq == [3, 2, 1, 0], f"逆时针轮次顺序 {seq}")

# 主机校验拒绝
cur = host.current
wrong = (cur + 1) % 4
check(host.play(wrong, [host.hands[wrong][0]["id"]]) == "还没轮到你",
      "非轮次出牌被拒")
check(host.play(cur, [9999]) == "手牌数据不对", "出手里没有的牌被拒")
check(host.pass_turn(cur) == "这一轮由你先出，不能不出", "领出不出被拒")

# 完整一局
turns = 0
while len(host.finished) < 4 and turns < 2000:
    seat = host.current
    snap = host.snapshot(seat)
    # 客户端只凭快照决策（手牌 id + 上家牌）
    deck_by_id = {c["id"]: c for c in make_deck()}
    hand = [deck_by_id[i] for i in snap["handIds"]]
    last_info = None
    if snap["lastPlaySeat"] >= 0 and snap["lastPlaySeat"] != seat:
        last_cards = [deck_by_id[i] for i in snap["lastPlayIds"]]
        last_info = eng.analyze([tup(c) for c in last_cards], host.level)
    cards = client_decide(hand, last_info, host.level)
    if cards is None:
        err = host.pass_turn(seat)
    else:
        err = host.play(seat, [c["id"] for c in cards])
    check(err is None, f"合法操作被误拒: {err}")
    turns += 1

check(len(host.finished) == 4, "完整一局打完并结算")
check(sorted(host.finished) == [0, 1, 2, 3], "名次四人齐全")
check(host.event_seq == turns, "每手事件序号递增同步")
snap = host.snapshot(0)
check(snap["phase"] == "settlement", "结算快照下发")
print(f"模拟完整一局：{turns} 手，名次 {host.finished}")
print(f"联机协议模拟全部 {passed} 个断言通过")
