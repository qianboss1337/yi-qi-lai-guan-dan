# 一起来掼蛋 · 安卓版（v1.0.2）

Kotlin + Jetpack Compose 全原生，按 iOS 原生版 v2.1.6 一比一还原：横屏锁定、深蓝金边美术、启动动画、首页漂浮牌（拖动金粒子+陀螺仪）、快速一局/完整对局、逆时针出牌、真随机发牌、理牌列式标签、提示不拆同花顺、AI 真实思考、托管发暗、无牌可管金字、名次徽章、9 个牌桌背景、真人头像、状态栏、更新日志+公告、按住空白透明化、再来一局、设置（音乐/音效/震动/大小/帧率，液态玻璃为毛玻璃仿）。

局域网联机与 iOS 同房互通：NSD/Bonjour 服务 `_yiqilaiguandan._tcp`，TCP+JSON 行协议，主机权威。安卓建房 iPhone 可加入，iPhone 建房安卓可加入；同 WiFi 自动发现，也可输 IP:端口手动加入，AI 补位，掉线托管+token 重连。

- 包名：`com.qianboss1337.yiqilaiguandan`，版本 1.0.2（versionCode 3），minSdk 26，targetSdk 35
- 图标：鸡和蛋金色「掼蛋」定稿图
- 更新日志：安卓版 v1.0.2 - 👆 修复牌桌部分空白区域按住透明延迟；👆 按住空白时隐藏倒计时和操作按钮；🤖 修复首页漂浮牌聚集和标题底框；🤖 修复首页点击进不去对局
- 更新日志：安卓版 v1.0.0 - 🤖 一起来掼蛋安卓版首发，与 iPhone 版局域网同房联机

## 构建

素材二进制（大小王/头像/背景/BGM/图标）不进仓库，构建前先解码 iOS 资源：

```bash
python3 decode_assets.py   # 从 ../ios-native/.../Resources/*.b64 还原 assets，图标需另备
./gradlew assembleDebug    # 或 Android Studio 打开本目录
```

APK 为 debug 签名，可直接安装（允许未知来源）。
