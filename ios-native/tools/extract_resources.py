#!/usr/bin/env python3
"""从网页版 index.html 提取全原生 iOS 版资源。

产出（纯文本，可走 UTF-8 snapshot 推送，运行时再解码）：
  YiQiLaiGuanDanNative/Resources/JokerBig.b64    大王（彩色小丑图）jpeg 的 base64
  YiQiLaiGuanDanNative/Resources/JokerSmall.b64  小王（黑白小丑图）jpeg 的 base64
  YiQiLaiGuanDanNative/Resources/VoiceData.json  VOICE_DATA 原样 JSON
                                                 [[String: [base64, 时长ms]]]，4 组

大小王判定两法交叉验证，任一法结论不一致即报错退出：
  1. 色彩：解码 jpeg 后算平均饱和度 / RGB 通道差，彩色=大王，近灰度=小王。
  2. 上下文：出现处前文含 `bigj`（大王样式类）或 `bigJ?` 三元首项 => 大王；
     `card joker` 且无 `bigj` => 小王。

用法：python3 tools/extract_resources.py [index.html 路径]
默认 index.html 为仓库根目录（ios-native/../index.html）。
PIL 可用时用它校验 jpeg 尺寸与饱和度；不可用时退化为纯标准库的
JPEG SOF 尺寸解析 + 仅靠上下文判定（并打印警告）。
"""

import base64
import hashlib
import io
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent          # ios-native/tools
IOS_NATIVE = HERE.parent                        # ios-native
DEFAULT_HTML = IOS_NATIVE.parent / "index.html"  # 仓库根 index.html
RES_DIR = IOS_NATIVE / "YiQiLaiGuanDanNative" / "Resources"


def jpeg_size_fallback(raw: bytes):
    """无 PIL 时从 JPEG SOF0/SOF2 段读宽高。"""
    i = 2
    while i + 9 < len(raw):
        if raw[i] != 0xFF:
            i += 1
            continue
        marker = raw[i + 1]
        if marker in (0xC0, 0xC1, 0xC2):
            h = int.from_bytes(raw[i + 5:i + 7], "big")
            w = int.from_bytes(raw[i + 7:i + 9], "big")
            return w, h
        if marker in (0xD8, 0xD9) or 0xD0 <= marker <= 0xD7:
            i += 2
            continue
        seg_len = int.from_bytes(raw[i + 2:i + 4], "big")
        i += 2 + seg_len
    return None


def analyse_jpeg(raw: bytes):
    """返回 (尺寸, 平均饱和度或 None, RGB 通道平均差或 None)。"""
    assert raw[:2] == b"\xff\xd8", "jpeg 文件头不是 FF D8"
    try:
        from PIL import Image
    except ImportError:
        return jpeg_size_fallback(raw), None, None
    im = Image.open(io.BytesIO(raw))
    im.load()
    small = im.convert("RGB").resize((100, 150))
    px = list(small.getdata())
    spread = sum(max(p) - min(p) for p in px) / len(px)
    hsv = im.convert("HSV").resize((100, 150))
    mean_s = sum(p[1] for p in hsv.getdata()) / len(px)
    return im.size, mean_s, spread


def extract_jokers(html: str):
    matches = list(re.finditer(r"data:image/jpeg;base64,([A-Za-z0-9+/=]+)", html))
    print(f"jpeg data URI 共 {len(matches)} 处")
    uniq = {}  # b64 -> {raw, votes_big, votes_small}
    for m in matches:
        b64 = m.group(1)
        entry = uniq.setdefault(b64, {"raw": base64.b64decode(b64),
                                      "big": 0, "small": 0})
        before = html[max(0, m.start() - 200):m.start()]
        if "bigJ?" in before[-80:]:
            entry["big"] += 1  # JS: bigJ ? <大王图> : <小王图>
        elif "card joker" in before:
            # 只看最近一个 card 标签段，避免上一张牌的角标 bigj 串扰
            seg = before[before.rfind("card joker"):]
            entry["big" if "bigj" in seg else "small"] += 1
        # 其余出现处（如 JS 数组字面量）不投票
    assert len(uniq) == 2, f"去重后应为 2 张图，实际 {len(uniq)} 张"

    results = {}
    for b64, e in uniq.items():
        size, mean_s, spread = analyse_jpeg(e["raw"])
        sha = hashlib.sha256(e["raw"]).hexdigest()[:12]
        print(f"  b64 {len(b64)} 字符 / jpeg {len(e['raw'])} 字节 / sha256:{sha} "
              f"/ 尺寸 {size} / 平均饱和度 {mean_s if mean_s is None else round(mean_s, 2)} "
              f"/ RGB通道差 {spread if spread is None else round(spread, 2)} "
              f"/ 上下文投票 大王x{e['big']} 小王x{e['small']}")
        e.update(size=size, mean_s=mean_s, spread=spread)
        results[b64] = e

    items = list(results.items())
    # 法一：色彩（彩色饱和度远高于近灰度）
    colour_verdict = None
    if all(e["mean_s"] is not None for _, e in items):
        colour_verdict = max(items, key=lambda kv: kv[1]["mean_s"])[0]
        other = min(items, key=lambda kv: kv[1]["mean_s"])[1]
        assert colour_verdict and dict(items)[colour_verdict]["mean_s"] > other["mean_s"] * 3, \
            "两图饱和度差距不明显，色彩判定不可靠"
    else:
        print("  警告：PIL 不可用，跳过色彩判定，仅靠上下文")
    # 法二：上下文投票
    ctx_big = [b for b, e in items if e["big"] > 0 and e["small"] == 0]
    ctx_small = [b for b, e in items if e["small"] > 0 and e["big"] == 0]
    assert len(ctx_big) == 1 and len(ctx_small) == 1, "上下文投票无法唯一判定大小王"
    if colour_verdict is not None:
        assert colour_verdict == ctx_big[0], "色彩判定与上下文判定不一致！"
        print("  交叉验证通过：彩色图 == 上下文标 bigj/大王 的图")
    return ctx_big[0], ctx_small[0], dict(items)


def extract_voice(html: str) -> str:
    """截取 `var VOICE_DATA=[...];` 的 JSON 数组原文（括号配平，跳过字符串内字符）。"""
    m = re.search(r"var VOICE_DATA=", html)
    assert m, "未找到 var VOICE_DATA="
    start = m.end()
    assert html[start] == "[", "VOICE_DATA 不是数组开头"
    depth, in_str, esc = 0, False, False
    for i in range(start, len(html)):
        ch = html[i]
        if in_str:
            if esc:
                esc = False
            elif ch == "\\":
                esc = True
            elif ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
        elif ch in "[{":
            depth += 1
        elif ch in "]}":
            depth -= 1
            if depth == 0:
                return html[start:i + 1]
    raise AssertionError("VOICE_DATA 数组未闭合")


def main() -> int:
    html_path = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else DEFAULT_HTML
    html = html_path.read_text(encoding="utf-8")
    print(f"源文件 {html_path}（{len(html.encode('utf-8'))} 字节）")
    RES_DIR.mkdir(parents=True, exist_ok=True)

    big_b64, small_b64, info = extract_jokers(html)
    for name, b64 in (("JokerBig.b64", big_b64), ("JokerSmall.b64", small_b64)):
        # 单行纯 base64 + 结尾换行：Data(base64Encoded:) 去空白后可直接解码
        (RES_DIR / name).write_text(b64 + "\n", encoding="ascii")
        e = info[b64]
        print(f"写出 {name}: b64 {len(b64)} 字符, jpeg {len(e['raw'])} 字节, 尺寸 {e['size']}")

    voice_text = extract_voice(html)
    data = json.loads(voice_text)
    assert isinstance(data, list) and len(data) == 4, f"VOICE_DATA 应为 4 组，实际 {len(data)}"
    for gi, group in enumerate(data):
        assert isinstance(group, dict), f"第 {gi} 组不是对象"
        for key, val in group.items():
            assert (isinstance(val, list) and len(val) == 2
                    and isinstance(val[0], str) and isinstance(val[1], (int, float))), \
                f"第 {gi} 组 {key} 结构异常: {type(val)}"
            base64.b64decode(val[0], validate=True)  # 校验每条语音 base64 合法
        print(f"  VOICE_DATA 第 {gi} 组: {len(group)} 键")
    (RES_DIR / "VoiceData.json").write_text(voice_text + "\n", encoding="utf-8")
    print(f"写出 VoiceData.json: {len(voice_text.encode('utf-8'))} 字节, "
          f"共 {sum(len(g) for g in data)} 条语音, JSON 可解析")
    print("提取完成。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
