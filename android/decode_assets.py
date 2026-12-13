#!/usr/bin/env python3
"""从 iOS 原生版 Resources/*.b64 还原安卓 assets（大小王/头像/背景/BGM/语音）。"""
import base64, os, shutil

here = os.path.dirname(os.path.abspath(__file__))
src = os.path.join(here, "..", "ios-native", "YiQiLaiGuanDanNative", "Resources")
dst = os.path.join(here, "app", "src", "main", "assets")
os.makedirs(dst, exist_ok=True)
for name in os.listdir(src):
    if name.endswith(".b64"):
        data = base64.b64decode(open(os.path.join(src, name), "rb").read())
        ext = ".mp3" if name.startswith("BGM") else ".jpg"
        out = os.path.join(dst, name[:-4] + ext)
        open(out, "wb").write(data)
        print("decoded", out)
    elif name == "VoiceData.json":
        shutil.copy(os.path.join(src, name), os.path.join(dst, name))
        print("copied VoiceData.json")
print("done. 图标 mipmap 需由鸡和蛋定稿图生成后放入 app/src/main/res/mipmap-*/")
