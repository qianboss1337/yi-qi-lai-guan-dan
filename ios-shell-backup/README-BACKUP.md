# 旧壳版备份（v1.3.3）

这是改造 `ios/` 为原生版构建入口之前，旧壳版（原生壳 + 网页游戏）的完整备份。

## 回退方法
把本目录内容（除本文件外）复制回仓库 `ios/` 目录并推送，现有 Build IPA workflow 会重新打出旧壳版。

## 说明
- `AppIcon-1024.png` 是二进制文件，未直接入库；构建时由 `AppIcon-1024.png.b64` 在 preBuildScript 中解码生成，与旧版一致。
- `icon/*.webp` 原图以 `.webp.b64` 文本形式保存（base64 解码即原图），`icon/*.json` 为生成记录。
- 旧壳版：Bundle ID `com.qianboss1337.yiqilaiguandan`，版本 1.3.3。
