# 一起来掼蛋 · 全原生 iOS 版（v2.0.15）

「一起来掼蛋」的全原生 SwiftUI 版：游戏逻辑与界面全部用 Swift 重写，不再内嵌网页。

## 与旧壳版的区别

| | 旧壳版 `ios/` | 原生版 `ios-native/`（本目录） |
|---|---|---|
| 实现 | WKWebView 加载内嵌 `index.html` | SwiftUI 原生界面 + Swift 游戏引擎 |
| 版本 | v1.3.8 | v2.0.15 |
| Bundle ID | `com.qianboss1337.yiqilaiguandan` | `com.qianboss1337.yiqilaiguandan.native` |
| 桌面名称 | 一起来掼蛋 | 一起来掼蛋·原生 |
| 液态玻璃 | 设置页原生玻璃面板，其余为网页效果 | 系统原生 Liquid Glass（iOS 26 SDK 编译） |

两个版本 Bundle ID 不同，可以在同一台设备上并存安装，方便侧载对比测试，互不覆盖。

## 构建方式

工程由 XcodeGen 生成，未签名打包，流程与旧壳版一致：

1. GitHub Actions：推送 `ios-native/**` 或手动触发 `Build Native IPA` 工作流
   （`.github/workflows/build-native-ipa.yml`），在 macos-26 + Xcode 26 上
   `brew install xcodegen` → `xcodegen generate` → `xcodebuild` 未签名构建 →
   打包 `Payload/YiQiLaiGuanDanNative.app` 为 `YiQiLaiGuanDanNative.ipa`，
   工件名 `YiQiLaiGuanDan-Native-ipa`。打包步骤会校验 Payload 结构、
   `CFBundleExecutable`、`CFBundleShortVersionString`、可执行权限，
   以及三个资源文件确实进了 app bundle。
2. 本地（需 Mac）：在本目录执行 `xcodegen generate` 后用 Xcode 打开
   `YiQiLaiGuanDanNative.xcodeproj`。最低系统 iOS 17.0，iPhone / iPad 通用。

生成的 `.xcodeproj`、`build/`、`Payload/`、`.ipa` 都是构建产物，不进仓库。

## 资源说明

仓库推送只走 UTF-8 文本，因此二进制资源一律以 base64 文本形式存放、运行时解码：

- `YiQiLaiGuanDanNative/Resources/JokerBig.b64`：大王彩色小丑图（jpeg 的 base64，
  单行纯文本），从网页版 `index.html` 内嵌图提取，解码后 320×448。
- `YiQiLaiGuanDanNative/Resources/JokerSmall.b64`：小王黑白小丑图，同上。
- `YiQiLaiGuanDanNative/Resources/VoiceData.json`：四组人物语音（每组 106 键，
  结构 `[[String: [base64 mp3, 时长ms]]]`），从网页版 `VOICE_DATA` 原样提取。
- `YiQiLaiGuanDanNative/Resources/BGM.b64`：斗地主风格热闹版 BGM（v2.0.7 启用，
  144 BPM 唢呐锣鼓原创曲，约 53 秒 mp3 的 base64 单行文本），运行时后台解码
  无缝循环，音量克制不盖人物语音；资源缺失时回退程序合成旋律。
- `AppIcon-1024.png.b64`：鸡和蛋版图标（金色「掼蛋」大字+母鸡金蛋+红桃A，v2.0.3 启用），构建时由
  `project.yml` 的 preBuildScript 用 `base64 -D` 解码生成
  `Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`。
  注意：仓库里不依赖该 png 文件存在（本地若有同名 png 只是占位，推送时排除），
  每次构建都会重新解码生成。

`project.yml` 里主源码目录排除了 `Resources/**`，四个资源文件逐个显式声明
`buildPhase: resources`，确保拷贝进 app bundle 根目录
（`Bundle.main.url(forResource:withExtension:)` 可直接取到）。

重新提取资源：`python3 tools/extract_resources.py`（默认读仓库根 `index.html`，
大小王用色彩饱和度与 HTML 上下文 `bigj` 标记交叉验证，语音逐条校验 base64）。

## 发牌动画（v2.0.8 Core Animation 版）

每局开始中央牌堆逐轮顺时针连发（每轮每家 2 张、共 14 轮），牌背带弧线飞向
三家面前落摞，自己手牌正面逐张飞入底部后理牌滑入定位，随后中央级牌提示与
首出标记浮现，再衔接进贡/开打倒计时。总时长约 2.8 秒，**不可跳过**。
v2.0.5–v2.0.7 的 SwiftUI TimelineView 逐帧重建版实测非常掉帧，v2.0.8 改为
UIKit/Core Animation：每张飞牌一个 CALayer、牌面预渲染图片缓存，全部动画
一次性挂载由渲染服务器（GPU）驱动，主线程发牌全程零逐帧工作
（`DealAnimationView.swift`）。

## 首页漂浮牌（v2.0.5）

9 张漂浮牌无规则随意飘：每张独立随机轨迹/速度/方向/旋转，速度约比旧版快一倍，
边界柔和转向、中央标题按钮区柔和排斥；可拖动带金色粒子，松手从当前位置继续飘。

## 其他

- 方向：竖屏首次打开显示旋转提示，一旦转横屏即锁定左右横屏不再竖屏
  （v2.0.6 横屏锁定）；状态栏隐藏。
- BGM：斗地主风格热闹版（v2.0.7），设置里音乐开关控制，切后台暂停、
  回前台恢复。
- SwiftUI 生命周期，无 storyboard（`UILaunchStoryboardName` 为空字符串，
  沿用旧壳版已验证写法）。

## v2.0.15 优化

- 牌型特效：炸弹（火光+冲击波+火星+轻震屏，张数越大越强）、
  天王炸（全屏金光+放射光线）、同花顺（金色流光+花色粒子）、
  顺子（清风流线横扫）、钢板（金属板砸落+光泽扫过+火花）、
  三连对（三道光弧依次点亮）各有 distinct 的 Core Animation
  特效与音效，玩家和 AI 出这些牌型都触发，约 1.15 秒不挡节奏；
  单/对/三张/三带二不触发。
- 横屏闪白边修复：窗口/根视图/启动图底色统一游戏深蓝，
  根背景铺满物理屏幕，旋转过渡不再闪白边。
- 首出标记位置调整：锚定首出玩家面前空位，不再与花色按钮/
  消息气泡重叠；倒计时重设计为深蓝金边进度圆环，剩余 ≤5 秒
  变红脉冲。
- 发牌排查：确认洗牌为系统 Fisher-Yates 真随机均匀、花色点数
  分布均匀、同花顺识别/理牌分组/提示（含 A2345、10JQKA、
  逢人配补）均无 bug；模拟 1000 局玩家自然纯同花顺率约 30%
  （含逢人配约 57%）。按 Hayden 决定保持真随机，不做控牌倾斜。

## v2.0.9 优化

- 一键理牌：最优分组搜索（炸弹不乱拆、逢人配智能分配、钢板/连对/
  同花顺成型），分组横向错开铺满宽度，短按整组选、长按单张、滑动选组。
- 提示：最小管牌轮换、队友配合、残局封堵、能走完优先。
- 首页漂浮牌：陀螺仪重力感应，倾斜加速漂移、回正恢复随意飘。
- 剩余 10 张警报：头像旁红色警报灯固定节奏闪烁 + 三连提示音
  （每人每局一次）。

## v2.0.14 优化

- 发牌时帧率显示乱跳修复：计数器启用期间强制请求 120Hz 满刷，
  不让 ProMotion 自适应降到 80/90/100Hz 档位带着显示乱跳；
  统计窗口拉长到 1 秒、平滑加重、变化小于 2 不刷新显示，
  真卡顿时仍真实下降。
- 发牌期主线程周期性工作再减：落牌计数与发牌音效更新减半，
  手牌/操作区建好后不再每局拆掉重建。
- 旋转提示页手机图标改为往左旋转（逆时针）示意转横屏。

## v2.0.13 优化

- 帧率显示不稳定修复：计数器改全局单例朴素算法（0.5 秒帧数/实际流逝时间）+ 轻微平滑，数值稳定可信、真卡顿时仍真实下降。
- 发牌开始掉帧优化：牌面预热从约 530 张瘦身到约 106 张并提前到启动即开始；进桌、开局、飞牌层、手牌/操作区构建分帧错开，不再同帧叠加堵主线程。
- 对局波动优化：音效改播放器池（不再出牌瞬间主线程现合成 WAV 建播放器），人物语音 base64 解码改后台。

## v2.0.12 紧急修复

- 修复 v2.0.11 点快速一局/完整对局画面卡住：牌面图缓存 `store` 误写成递归调用自身，后台预热线程在 NSLock 内自我死锁占锁，主线程进对局查缓存等锁卡死。改为正确写入缓存字典。

## v2.0.11 优化

- 帧率显示口径重写：最近 0.5 秒滚动窗口计算，不再被单次卡顿整段拉到十几 FPS；上限钳制 120。
- 发牌真卡顿治理：启动后台预渲染全部牌面图、预加载语音数据；发牌计数独立观察不重建整桌；手牌/按钮预创建、发牌结束帧只改透明度；AI 决策移后台队列。
- 左右牌摞内移，不再盖住座位徽章剩余张数。

## v2.0.10 优化

- 首页漂浮牌图层最高：飘到标题/按钮/版本号上方完整盖在最上层
  （设置/规则弹窗仍在牌之上）；空白区域触摸穿透到按钮。
- 漂浮牌加牌间分离力：彼此保持距离均匀散布，不大量聚集堆叠，
  倾斜手机时也不全挤到一侧角落。
