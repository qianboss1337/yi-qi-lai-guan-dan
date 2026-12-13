import UIKit
import SwiftUI

/// 牌桌：四家布局、出牌区、手牌（滑动选牌）、固定居中操作组、
/// 倒计时闹钟、气泡、炸弹特效、发牌/进贡/结算面板。
/// 右上角按钮排为深蓝金边普通按钮（不用液态玻璃）。
struct TableView: View {
    @ObservedObject var vm: GameViewModel
    @ObservedObject var settings: AppSettings
    var onRules: () -> Void
    var onSettings: () -> Void

    // 滑动选牌手势状态放在无 @Published 的引用对象里（v2.0.18）：
    // 以前是 @State，每划过一张牌就触发整桌重建，是滑动选牌
    // 卡顿闪烁的来源之一；现在改它不触发任何视图更新，
    // 只有选牌结果（vm.selected）变化才更新，且牌面已 equatable。
    @StateObject private var handDrag = HandDragTracker()

    // 手牌/操作区延后构建（v2.0.13）：发牌开始帧只建牌桌壳子+
    // 发牌层，27 张带阴影手牌和整组按钮在发牌中段（0.7 秒后，
    // 飞牌进行中）再建，避免与进桌同帧叠加堵主线程；发牌结束
    // 前早已就绪，结束帧仍只是改透明度无缝切换。
    @State private var extrasReady = false

    // 炸弹震屏偏移（v2.0.15 牌型特效，Core Animation 层在 ComboFxView）
    @State private var shakeOffset: CGFloat = 0

    // 按住空白透明化（v2.1.4；v2.1.7 去延迟；v2.1.8
    // Hayden 反馈部分空白仍延迟且要求隐藏操作组）：
    // 对局中手指一按下牌桌任意空白处，己方手牌立即变
    // 半透明，倒计时与不出/提示/出牌按钮全部隐藏，
    // 透看牌桌与打出的牌；松开立即恢复。短点仍是取消
    // 选中/无牌可管过牌，按住看牌后松开不触发。
    @State private var peekTransparent = false

    private var scaleFactor: CGFloat { CGFloat(settings.scale) / 100.0 }

    var body: some View {
        // GeometryReader 不忽略安全区：geo.size 即安全区尺寸（已扣除
        // 横屏灵动岛与 Home 指示条，岛在左或右都对称处理），
        // 所有内容坐标都在安全区内；只有背景层铺满全屏。
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let landscape = w > h
            let margin: CGFloat = 12
            let cardW: CGFloat = landscape ? min(58, max(46, w / 14.3))
                                           : min(50, max(38, w / 11.5))
            // 手牌区高度含分组堆叠空间与底部标签，不溢出、不贴边
            let handH: CGFloat = cardW * 1.42 + 60
            // 底部栏（v2.0.28，参考天天爱掼蛋）：托管/理牌/
            // 四花色按钮做到底部半透明深色栏，手牌区整体
            // 上移让出底栏高度，底栏在手牌下方净空不挡牌；
            // 自己头像/倒计时/出牌区/按钮排都以 handTop 为
            // 锚随之上移，相对位置不变。手牌大小不缩小。
            let bottomBarH: CGFloat = 46
            let handTop = h - 4 - bottomBarH - handH

            // 操作组固定居中（v2.0.32 Hayden 最新决定：不再
            // 拖动、去掉小手与位置记忆），不出-倒计时-提示-
            // 出牌居中一行；只在己方回合显示。
            let actionDefault = CGPoint(
                x: w / 2,
                y: landscape ? handTop - (vm.grouped ? 84 : 52)
                             : handTop - 152)

            ZStack {
                background
                    .gesture(blankPressGesture {
                        if vm.noBeat { vm.noBeatPassNow() }
                        else { vm.clearSelection() }
                    })

                // 顶部：比分框在 FPS 下方，右上角按钮排贴安全区右缘。
                // v2.0.33 Hayden 再次强调继续往左移：级牌框与
                // 播报栏左缘贴安全区最左（2pt，坐标已在安全区
                // 内，灵动岛在左或右都不遮挡），两框间距收紧
                // 到 4pt；边框效果同步成同一套精美样式。
                levelPanel
                    .frame(width: 160, alignment: .leading)
                    .position(x: 2 + 80, y: 64)
                    .allowsHitTesting(false)
                    .zIndex(30)
                topRightButtons
                    .position(x: w - margin - 156,
                              y: landscape ? 30 : 92)
                    .zIndex(70)

                // 四家座位（左右徽章离开岛与边缘）
                // 图层秩序（v2.0.27）：头像/倒计时/按钮/气泡永远
                // 在手牌列之上，理牌列再高也不盖住它们
                // 头像位置按参考图（v2.0.31）：对家顶中、
                // 左家左中、右家右中；己方头像进左下角底部栏
                // （见 bottomControls），不再悬在手牌左上方。
                // 徽章/级牌框等纯展示层不拦截触摸（v2.1.8）：
                // 以前按在这些区域上背景手势收不到、透明化
                // 没反应或像延迟；现在穿透到背景空白手势，
                // 任意空白按下即时透明。
                seatBadge(seat: 2).position(x: w / 2, y: finishLabel(2) != nil ? 44 : 34)
                    .allowsHitTesting(false).zIndex(40)
                seatBadge(seat: 1).position(x: margin + 56, y: h * 0.34)
                    .allowsHitTesting(false).zIndex(40)
                seatBadge(seat: 3).position(x: w - margin - 56, y: h * 0.34)
                    .allowsHitTesting(false).zIndex(40)

                // 气泡与各座位最近出牌：发牌期间整组不进视图树，
                // 徽章计数低频更新触发重排时牌桌足够轻（v2.0.8 防掉帧）
                if vm.phase != .dealing {
                    // 气泡锚点（v2.0.18 避让）：对家气泡移到徽章右下
                    // 空位，不再压右上角按钮排；自己气泡右移给倒计时
                    // 圆环让位；左右家气泡在徽章上方、倒计时上方。
                    bubbleView(seat: 2).position(x: w / 2 + 122, y: 84).allowsHitTesting(false).zIndex(45)
                    bubbleView(seat: 1).position(x: margin + 140, y: h * 0.34 - 44).allowsHitTesting(false).zIndex(45)
                    bubbleView(seat: 3).position(x: w - margin - 140, y: h * 0.34 - 44).allowsHitTesting(false).zIndex(45)
                    bubbleView(seat: 0).position(x: margin + 118, y: handTop - 22).allowsHitTesting(false).zIndex(45)

                    playedZone(seat: 2).position(x: w / 2, y: h * 0.31).allowsHitTesting(false).zIndex(10)
                    playedZone(seat: 1).position(x: w * 0.29, y: h * 0.38).allowsHitTesting(false).zIndex(10)
                    playedZone(seat: 3).position(x: w * 0.71, y: h * 0.38).allowsHitTesting(false).zIndex(10)
                    // 自己出牌区下移（v2.0.18）：与中央消息气泡拉开，
                    // 不再被提示气泡压住牌面/「不出」胶囊
                    playedZone(seat: 0).position(x: w / 2 + 16, y: handTop - 50).allowsHitTesting(false).zIndex(10)
                }

                if !vm.message.isEmpty && vm.phase != .dealing {
                    // 播报栏（v2.0.33 继续往左移到极限）：横屏
                    // 紧贴级牌框右侧（级牌框左缘 2 + 宽 160 +
                    // 间隔 4，宽 176，左家头像上方顶部空白带），
                    // 不重叠级牌框/帧率/左家头像/对家徽章；
                    // 竖屏放级牌框下方、左缘同样贴安全区 2pt。
                    // 边框与级牌框同步同一套样式。
                    messagePill(width: landscape ? 176 : 224)
                        .position(x: landscape ? 2 + 160 + 4 + 88
                                               : 2 + 112,
                                  y: landscape ? 62 : 124)
                        .allowsHitTesting(false)
                        .zIndex(80)
                }

                // AI 回合倒计时贴 AI 头像旁（v2.0.30）；己方
                // 倒计时在固定居中的操作组内，己方回合才显示。
                if vm.phase == .playing && vm.currentSeat != 0 {
                    clockView
                        .opacity(peekTransparent ? 0 : 1)
                        .allowsHitTesting(false)
                        .position(clockPosition(w: w, h: h, handTop: handTop))
                        .zIndex(65)
                }

                // 操作区与真实手牌始终在视图树里，发牌期间仅透明+
                // 不可点（v2.0.11）：以前发牌结束那一帧才创建 27 张
                // 带阴影牌面+整组按钮，是结束切换 hitch 的来源；
                // 现在创建成本在进桌时付清，结束帧只是改透明度。
                // opacity 0 的图层不参与 GPU 合成，不增加发牌负担。
                if extrasReady {
                    // 理牌列高封顶（v2.0.27 重新设计）：手牌区只
                    // 向上延伸 54，列顶最高到 handTop-50，位于
                    // 自己头像/倒计时行下沿之下（托管/理牌/花色
                    // 已移到底栏，v2.0.28），绝不顶到头像/倒计时；列内步距
                    // 在 groupedHand 里按此高度自适应压缩。
                    // 手牌图层 zIndex 20，低于全部 UI 元素。
                    let groupedExtra: CGFloat = vm.grouped ? 54 : 0
                    handArea(width: w, cardW: cardW,
                             handH: handH + groupedExtra)
                        .frame(width: w, height: handH + groupedExtra)
                        .position(x: w / 2,
                                  y: handTop - groupedExtra
                                      + (handH + groupedExtra) / 2)
                        .opacity(vm.phase == .dealing ? 0 : 1)
                        .allowsHitTesting(vm.phase != .dealing)
                        .zIndex(20)

                    // 底部栏背景（v2.0.28）：全宽半透明深色栏+
                    // 顶部金色细线，铺在安全区底部（横屏灵动岛
                    // 左右由安全区处理）；图层在手牌之上、按钮
                    // 之下，点击底栏空白不穿透选牌。
                    bottomBarBackground
                        .frame(width: w, height: bottomBarH + 4)
                        .position(x: w / 2, y: h - (bottomBarH + 4) / 2 + 2)
                        .opacity(vm.phase == .dealing ? 0 : 1)
                        .zIndex(55)

                    bottomControls(width: w)
                        .frame(width: w, height: bottomBarH)
                        .position(x: w / 2, y: h - bottomBarH / 2)
                        .opacity(vm.phase == .dealing ? 0 : 1)
                        .allowsHitTesting(vm.phase != .dealing)
                        .zIndex(60)

                    // 操作组固定居中、只在己方回合显示
                    // （v2.0.32）：别人回合整组淡出隐藏，AI
                    // 倒计时贴 AI 头像旁；托管时整组隐藏，
                    // 底部栏「恢复」按钮保留。常驻视图树只改
                    // 透明度，显隐不重建、不跳动。
                    let showAction = vm.isPlayerTurn && !vm.trustee
                        && !peekTransparent
                    ActionClusterView(
                        pos: actionDefault,
                        scaleFactor: scaleFactor,
                        countdown: vm.countdown,
                        hintEnabled: showAction,
                        passEnabled: canPass,
                        playEnabled: showAction && vm.canPlaySelected,
                        noBeatOnly: vm.noBeat,
                        clockOpacity: 1,
                        onHint: { vm.hint() },
                        onPass: { vm.pass() },
                        onPlay: { vm.playSelected() })
                        .equatable()
                        .opacity(showAction ? 1 : 0)
                        .allowsHitTesting(showAction)
                        .zIndex(70)

                    // 无牌可管提示（v2.0.35 Hayden 纠正：金字叠在
                    // 手牌牌面中央，见 handArea 内 noBeat 分支）；
                    // 无弹窗卡片，透明金色描边大字；
                    // 点击空白处立即过牌（透明层在底栏/操作组/
                    // 顶部按钮之下，不挡托管、设置与「不出」按钮），
                    // 不点则 15 秒回合倒计时走完自动不出。
                    if vm.noBeat && showAction {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: w, height: h)
                            .position(x: w / 2, y: h / 2)
                            .gesture(blankPressGesture {
                                vm.noBeatPassNow()
                            })
                            .zIndex(58)
                    }
                }

                if let fx = vm.comboFx {
                    ComboFxView(event: fx, w: w, h: h,
                                origin: fxOrigin(seat: fx.seat, w: w, h: h,
                                                 handTop: handTop))
                        .frame(width: w, height: h)
                        .position(x: w / 2, y: h / 2)
                        .allowsHitTesting(false)
                }

                // 首出标记（v2.0.25）：牌桌右边精美动画徽章。
                // 发牌期就进视图树、延迟到首出时刻（2.48 秒）弹跳
                // 入场，与级牌提示时序一致；发牌结束切换到开打时
                // 同一视图延续呼吸光晕，不重播、不跳变。首手
                // 出/不出后 firstMarkSeat 清空，淡出消失。
                Group {
                    if vm.firstMarkSeat >= 0
                        && vm.phase != .settlement {
                        FirstMarkView(
                            name: seatName(vm.firstMarkSeat),
                            seat: vm.firstMarkSeat,
                            appearDelay: vm.phase == .dealing
                                ? max(0, DealTiming.firstMarkStart
                                      - Date().timeIntervalSince(
                                            vm.dealStartedAt))
                                : 0)
                        .id(vm.dealStartedAt)
                        .position(firstMarkPosition(w: w, h: h))
                        .allowsHitTesting(false)
                        .transition(.opacity
                            .combined(with: .scale(scale: 0.8))
                            .combined(with: .offset(x: 24)))
                    }
                }
                .animation(.easeOut(duration: 0.35),
                           value: vm.firstMarkSeat)
                if vm.phase == .dealing {
                    // Core Animation 硬件加速发牌层（DealAnimationView）：
                    // 动画由渲染服务器驱动，SwiftUI 不再逐帧重建牌视图
                    DealAnimationView(
                        hand: myHand, levelRank: vm.roundLevel,
                        levelRankText: vm.levelRankText,
                        firstMarkSeat: vm.firstMarkSeat,
                        dealID: vm.dealStartedAt.timeIntervalSince1970,
                        startedAt: vm.dealStartedAt,
                        w: w, h: h, cardW: cardW,
                        handTop: handTop, handH: handH)
                        .frame(width: w, height: h)
                        .position(x: w / 2, y: h / 2)
                }
                if vm.phase == .tribute && !vm.tributeNote.isEmpty {
                    tributePanel
                        .frame(maxWidth: min(520, w - 48))
                        .position(x: w / 2, y: h * 0.44)
                        .zIndex(150)
                }
                if vm.phase == .settlement {
                    // 结算面板图层最高（v2.0.36 Hayden 反馈）：
                    // 以前面板没设 zIndex，出牌区（10）/底栏
                    // （55/60）/操作组与右上按钮（70）/播报栏
                    // （80）都浮在面板与半透明遮罩上面，最后一
                    // 手牌还压在面板文字上。给面板 zIndex 200
                    // 盖住牌桌全部元素，遮罩压暗整个牌桌。
                    settlementOverlay(w: w, h: h)
                        .zIndex(200)
                }
                // 全屏触摸监听（UIKit，minimumPressDuration=0、
                // 不取消下层触摸、与所有手势同时识别）：任意
                // 空白按下瞬间透明化，绕开 SwiftUI DragGesture
                // 与按钮/手牌手势的竞技延迟；按钮/操作组/手牌
                // 牌面/底栏区域除外，短点动作仍走原空白手势。
                PeekTouchOverlay(
                    excluded: [
                        // 排除区只贴按钮本身（右侧空白延迟修复）：
                        // 此前右上 340×64、手牌全宽排除，右侧按钮
                        // 下方/手牌两端空白按下不走 UIKit 即时
                        // 监听、回落 SwiftUI 手势竞技，明显延迟
                        CGRect(x: w - 330, y: 0, width: 330, height: 50),
                        CGRect(x: 0, y: h - bottomBarH - 6,
                               width: w, height: bottomBarH + 6),
                        CGRect(x: actionDefault.x - 210,
                               y: actionDefault.y - 32,
                               width: 420, height: 64),
                        CGRect(x: w * 0.05, y: handTop + 40,
                               width: w * 0.90, height: handH + 40)
                    ],
                    onPress: { peekVisual(true) },
                    onRelease: { peekVisual(false) })
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
            .offset(x: shakeOffset)
            // 不给 phase 切换加整桌隐式动画（v2.0.11）：以前 0.35 秒
            // 动画会让结束帧整桌参与动画插值，加重切换 hitch；
            // 发牌层本身已是完整过渡，手牌/按钮直接显形即可。
        }
        .onChange(of: vm.comboFx) { _, newValue in
            // 炸弹/天王炸轻震屏，张数越大震幅越大；其余牌型不震
            guard let fx = newValue,
                  fx.kind == .bomb || fx.kind == .jokerBomb else { return }
            let amp: CGFloat = fx.kind == .jokerBomb
                ? 9 : min(8, 3 + CGFloat(fx.count) * 0.7)
            shakeOffset = amp
            withAnimation(.easeInOut(duration: 0.045)
                            .repeatCount(7, autoreverses: true)) {
                shakeOffset = -amp
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
                withAnimation(.easeOut(duration: 0.08)) { shakeOffset = 0 }
            }
        }
        .onAppear { scheduleExtras() }
        .onDisappear { endPeekPress() }
        .onChange(of: vm.phase) { _, newPhase in
            // 离开对局（结算/发牌/回首页）透明化不残留（v2.1.4）
            if newPhase != .playing { endPeekPress() }
            if newPhase == .dealing {
                // 已建好的手牌/操作区不要每局拆掉重建（v2.0.14）：
                // 重建 27 张带阴影牌面压在发牌中段，是帧率低点
                // 之一；保留视图树、发牌期仅透明即可。只有首局
                // 还没建过时才延后到发牌中段建。
                if !extrasReady { scheduleExtras() }
            } else {
                extrasReady = true
            }
        }
    }

    /// 发牌中段再建手牌/操作区（见 extrasReady 注释）。
    private func scheduleExtras() {
        if vm.phase != .dealing {
            extrasReady = true
            return
        }
        let dealID = vm.dealStartedAt
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            // 仍是同一局发牌才建；已结束/已重开则由 phase 变化处理
            if vm.phase == .dealing && vm.dealStartedAt == dealID {
                extrasReady = true
            }
        }
    }

    // MARK: - 按住空白透明化（v2.1.4，v2.1.7 去延迟）

    /// 空白区域按压手势：手指按下立即透明化（无长按等待，
    /// v2.1.7 Hayden 要求），松开立即恢复。短点（按下不足
    /// 约 0.25 秒且基本没移动）松开时执行 onTap（取消选中/
    /// 无牌可管过牌/取消托管，与原来一致）；按住看牌达到
    /// 约 0.25 秒后松开只恢复不透明、不执行 onTap，免得
    /// 看完牌松手误取消选中或误过牌。0.25 秒现在只用于
    /// 区分短点与按住，不再延迟透明化。明显移动（>10pt）
    /// 松开不算点按；滑动选牌起点在牌面，不走这里，不受
    /// 影响。
    private func blankPressGesture(
        onTap: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                beginPeekPress()
            }
            .onEnded { value in
                let heldLong = endPeekPress()
                guard !heldLong,
                      abs(value.translation.width) < 10,
                      abs(value.translation.height) < 10 else { return }
                onTap()
            }
    }

    /// 按压开始：对局中（playing，含托管/联机）手指按下
    /// 即透明化，不等长按阈值；同时记下按下时刻供松开时
    /// 区分短点/按住。重复调用不重置时刻、不重复触发。
    private func beginPeekPress() {
        guard vm.phase == .playing else { return }
        if handDrag.peekPressStart == nil {
            handDrag.peekPressStart = Date()
        }
        if !peekTransparent {
            peekTransparent = true
        }
    }

    /// 松开：立即恢复不透明；返回本次是否按住达到约
    /// 0.25 秒（达到则松开不触发取消选中/过牌/取消托管，
    /// 不足则按短点处理、照常执行点按动作）。
    @discardableResult
    private func endPeekPress() -> Bool {
        let heldLong = handDrag.peekPressStart.map {
            Date().timeIntervalSince($0) >= 0.25
        } ?? false
        handDrag.peekPressStart = nil
        if peekTransparent {
            peekTransparent = false
        }
        return heldLong
    }

    /// UIKit 触摸层专用：只切透明化视觉，不动按下时刻，
    /// 短点/按住判定仍归 blankPressGesture，避免长按松开
    /// 被误判短点触发取消选中/过牌。
    private func peekVisual(_ on: Bool) {
        guard vm.phase == .playing else { return }
        if peekTransparent != on { peekTransparent = on }
    }

    // MARK: - 背景与顶部

    private var background: some View {
        // 牌桌背景（v2.0.26）：设置中可切换 8 张生成图 + 经典深蓝，
        // 默认方桌1深蓝金边；图片铺满全屏并叠轻微暗角保对比度。
        TableBackgroundView(optionID: settings.tableBg)
    }

    /// 无牌可管金字提示（透明无卡片背景，文字投影描边）。
    private var noBeatHintText: some View {
        VStack(spacing: 2) {
            Text("当前没有大过上家的牌")
                .font(.system(size: 25, weight: .heavy,
                              design: .rounded))
                .foregroundStyle(Theme.goldGradient)
            Text("（点击空白处过牌）")
                .font(.system(size: 16, weight: .bold,
                              design: .rounded))
                .foregroundStyle(Theme.goldLight)
        }
        .shadow(color: Color(red: 0.45, green: 0.22, blue: 0.0),
                radius: 0, x: 1.6, y: 1.6)
        .shadow(color: Color(red: 0.45, green: 0.22, blue: 0.0),
                radius: 0, x: -1.6, y: 1.6)
        .shadow(color: Color(red: 0.45, green: 0.22, blue: 0.0),
                radius: 0, x: 1.6, y: -1.6)
        .shadow(color: Color(red: 0.45, green: 0.22, blue: 0.0),
                radius: 0, x: -1.6, y: -1.6)
        .shadow(color: .black.opacity(0.65), radius: 6, y: 3)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.25), value: vm.noBeat)
    }

    private func levelText(idx: Int) -> String {
        // teamLevelIdx 为级别下标（0=2 … 12=A）；若已是点数亦可兼容
        let rank = idx <= 12 ? idx + 2 : idx
        switch rank {
        case 11: return "J"
        case 12: return "Q"
        case 13: return "K"
        case 14: return "A"
        default: return "\(rank)"
        }
    }

    private var levelPanel: some View {
        let ours = vm.teamLevelIdx.count > 0 ? levelText(idx: vm.teamLevelIdx[0]) : "2"
        let theirs = vm.teamLevelIdx.count > 1 ? levelText(idx: vm.teamLevelIdx[1]) : "2"
        return VStack(alignment: .leading, spacing: 2) {
            Text("我方 \(ours) · 对方 \(theirs)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.goldLight)
            Text("本局打 \(vm.levelRankText) · 逢人配 ♥\(vm.levelRankText)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.cream.opacity(0.85))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .modifier(InfoPanelStyle())
    }

    private var topRightButtons: some View {
        HStack(spacing: 8) {
            topButton("规则", icon: "book.fill") { onRules() }
            topButton("设置", icon: "gearshape.fill") { onSettings() }
            topButton("首页", icon: "house.fill") { vm.goHome() }
            topButton("重开", icon: "arrow.counterclockwise") { vm.restartRound() }
        }
        // 按钮间隙空白也进透明化（v2.1.8），按钮本身优先
        .background(Color.clear.contentShape(Rectangle())
            .gesture(blankPressGesture {
                if vm.noBeat { vm.noBeatPassNow() }
                else { vm.clearSelection() }
            }))
    }

    private func topButton(_ title: String, icon: String,
                           action: @escaping () -> Void) -> some View {
        Button {
            SoundManager.shared.click()
            SoundManager.shared.haptic()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 13.5, weight: .bold))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
        }
        .buttonStyle(NavyGoldButtonStyle())
    }

    /// 播报栏（v2.0.31 左侧顶部留白 + 精美边框）：深蓝
    /// 渐变底、双层金边（外粗内细）、圆角、微光阴影，
    /// 左侧小喇叭金标；固定宽 224 左对齐排版，长句整齐
    /// 折两行不难看。位置在级牌框下方左上空区。
    private func messagePill(width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "megaphone.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.gold)
                .padding(.top, 1.5)
            Text(vm.message)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(Theme.cream)
                .lineSpacing(2.5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: width, alignment: .leading)
        .modifier(InfoPanelStyle())
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .offset(y: -6)))
    }

    // MARK: - 座位 / 气泡 / 闹钟

    private func handCount(_ seat: Int) -> Int {
        guard seat >= 0, seat < vm.hands.count else { return 0 }
        return vm.hands[seat].count
    }

    private func seatName(_ seat: Int) -> String {
        guard seat >= 0, seat < vm.names.count, !vm.names[seat].isEmpty else {
            return seat == 0 ? "我" : "玩家\(seat)"
        }
        return vm.names[seat]
    }

    private func finishLabel(_ seat: Int) -> String? {
        guard let i = vm.finished.firstIndex(of: seat) else { return nil }
        let labels = ["头游", "二游", "三游", "末游"]
        return i < labels.count ? labels[i] : nil
    }

    /// 名次徽章配色：头游红金、二游橙、三游蓝、末游灰。
    private func rankBadgeColors(_ label: String) -> [Color] {
        switch label {
        case "头游":
            return [Color(red: 0.92, green: 0.30, blue: 0.18),
                    Color(red: 0.72, green: 0.12, blue: 0.10)]
        case "二游":
            return [Color(red: 0.95, green: 0.55, blue: 0.16),
                    Color(red: 0.80, green: 0.36, blue: 0.08)]
        case "三游":
            return [Color(red: 0.25, green: 0.48, blue: 0.85),
                    Color(red: 0.14, green: 0.30, blue: 0.66)]
        default:
            return [Color(red: 0.45, green: 0.48, blue: 0.54),
                    Color(red: 0.30, green: 0.33, blue: 0.38)]
        }
    }

    private func seatBadge(seat: Int, compact: Bool = false) -> some View {
        let isCurrent = vm.phase == .playing && vm.currentSeat == seat
        let isOurs = seat == 0 || seat == 2
        let name = seatName(seat)
        return HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: isOurs ? [Theme.goldLight, Theme.goldDark]
                                       : [Theme.navyLight, Theme.navy],
                        startPoint: .top, endPoint: .bottom))
                // 真人头像（AI v2.0.29 / 己方 v2.0.30）：圆形
                // 裁切显示，资源缺失回退首字徽章；己方徽章
                // 显示真人头像+「你」+剩张数，当前回合金边
                // 高亮保持（下方 overlay）。
                if let img = AvatarImage.image(
                       vm.avatarResources.indices.contains(seat)
                           ? vm.avatarResources[seat] : "") {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: compact ? 34 : 42,
                               height: compact ? 34 : 42)
                        .clipShape(Circle())
                } else {
                    Text(String(name.prefix(1)))
                        .font(.system(size: 19, weight: .black))
                        .foregroundStyle(isOurs ? Color(red: 0.28, green: 0.17, blue: 0.0)
                                                : Theme.cream)
                }
            }
            .frame(width: compact ? 34 : 42, height: compact ? 34 : 42)
            .overlay(Circle().strokeBorder(
                isCurrent ? Theme.goldLight : Theme.gold.opacity(0.6),
                lineWidth: isCurrent ? 3 : 1.4))
            .overlay(alignment: .top) {
                // 名次徽章（v2.0.34 Hayden 追加）：出完牌后
                // 头像头顶正上方红金徽章（头游/二游/三游/末游），
                // 四人都加。v2.0.36 修己方压脸：己方紧凑头像
                // 只有 34pt 宽，徽章文字被挤成竖排两行
                // （头/游）变高后压住脸；fixedSize 强制单行
                // 不折行，offset 抬高到徽章底边在头像顶边
                // 之上，四人都不压脸。
                if let label = finishLabel(seat) {
                    Text(label)
                        .font(.system(size: 11, weight: .heavy,
                                      design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(LinearGradient(
                                colors: rankBadgeColors(label),
                                startPoint: .top, endPoint: .bottom)))
                        .overlay(Capsule().strokeBorder(
                            Theme.goldLight, lineWidth: 1.2))
                        .shadow(color: .black.opacity(0.5),
                                radius: 3, y: 1)
                        .offset(y: -20)
                        .transition(.scale(scale: 0.6)
                            .combined(with: .opacity))
                }
            }
            .overlay(alignment: .topTrailing) {
                // 剩余 ≤10 张警报灯：贴头像右上角闪烁（固定节奏，
                // 不随牌数变少加速），出完/新一局自动消失
                if handCount(seat) <= 10 && handCount(seat) > 0
                    && vm.phase != .dealing
                    && finishLabel(seat) == nil {
                    AlarmLightView()
                        .offset(x: 7, y: -7)
                }
            }
            .shadow(color: isCurrent ? Theme.gold.opacity(0.8) : .black.opacity(0.4),
                    radius: isCurrent ? 10 : 3)

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isCurrent ? Theme.goldLight : Theme.cream)
                    .lineLimit(1)
                if finishLabel(seat) != nil {
                    Text("已出完")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.cream.opacity(0.75))
                } else {
                    // 发牌中计数由独立小标签观察 DealCounter 更新，
                    // 不触发整桌重建（v2.0.11 防掉帧）
                    DealtCountLabel(counter: vm.dealCounter, seat: seat,
                                    dealing: vm.phase == .dealing,
                                    fallback: handCount(seat))
                }
            }
            // AI 真实思考指示：思考座位头像旁小点动画
            if vm.aiThinkingSeat == seat {
                ThinkingDotsView()
            }
        }
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 4 : 6)
        .background(Color.black.opacity(isCurrent ? 0.42 : 0.30),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(isCurrent ? Theme.gold : Color.clear, lineWidth: 1.4))
        .scaleEffect(isCurrent ? 1.06 : 1.0)
        .animation(.easeInOut(duration: 0.25), value: isCurrent)
        .animation(.spring(response: 0.4, dampingFraction: 0.65),
                   value: vm.finished.count)
    }

    @ViewBuilder
    private func bubbleView(seat: Int) -> some View {
        if let text = vm.bubble[seat], !text.isEmpty {
            Text(text)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(Color(red: 0.12, green: 0.14, blue: 0.20))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.gold, lineWidth: 1.6))
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                .lineLimit(1)
                .allowsHitTesting(false)
                .transition(.scale(scale: 0.7).combined(with: .opacity))
        }
    }

    /// AI 倒计时圆环锚点（己方已并入操作组，v2.0.30）：
    /// 视频里自己回合闹钟在面前居中、操作按钮排一线（不出与
    /// 提示之间，约屏宽 42% 处），不在左下头像旁。照此：
    /// 自己回合圆环移到面前居中（手牌上方中央区域、
    /// x=w/2-96 避开中央出牌区、y=handTop-62），在理牌列之上、不挡头像/手牌，按钮排
    /// 默认在右侧不重叠（用户拖按钮排过来时圆环图层在按钮
    /// 之下不抢触摸）；三位 AI 回合贴各自头像徽章内侧同一行
    /// （对家徽章左侧、左右家徽章内侧，气泡在上方、出牌区
    /// 再往内），不压头像/打出的牌/气泡/首出标记。四人统一
    /// 大小，样式深蓝金边圆环、最后 5 秒变红不变。
    private func clockPosition(w: CGFloat, h: CGFloat, handTop: CGFloat) -> CGPoint {
        switch vm.currentSeat {
        // v2.0.35 校准：思考小点会把徽章撑宽约 32pt，
        // 旧锚点（左右家徽章内侧同行 x=154）圆环压住头像
        // 徽章。左右家改到徽章正下方（徽章半高约 29 +
        // 圆环半径最大 34，中心距 68 留间隙），与名次徽章
        // （头像上方）、气泡（徽章上方）、出牌区（内侧）
        // 都不重叠；对家左移至徽章左侧留足间隙。
        case 1: return CGPoint(x: 68, y: h * 0.34 + 68)
        case 2: return CGPoint(x: w / 2 - 136, y: 34)
        case 3: return CGPoint(x: w - 68, y: h * 0.34 + 68)
        default: return CGPoint(x: w / 2 - 96, y: handTop - 62)
        }
    }

    /// 倒计时（v2.0.15 重设计）：深蓝底金边圆环，圆环进度随
    /// 15 秒缩短，中央数字 + 小闹钟图标；剩余 ≤5 秒圆环变红
    /// 并随秒数轻微脉冲。四人统一大小，位置在当前玩家面前居中。
    /// 圆环用 trim + 线性动画，数字每秒更新一次，不逐帧重建整桌。
    private var clockView: some View {
        ClockRingView(countdown: vm.countdown, scaleFactor: scaleFactor)
    }

    // MARK: - 出牌区

    @ViewBuilder
    private func playedZone(seat: Int) -> some View {
        if let record = vm.tablePlays[seat] {
            let isLast = vm.lastPlay?.seat == seat && record.combo != nil
            if record.combo == nil {
                Text("不出")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(Theme.cream.opacity(0.9))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.42), in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        Theme.cream.opacity(0.35), lineWidth: 1))
                    .allowsHitTesting(false)
            } else {
                VStack(spacing: 3) {
                    miniCards(record.cards, highlight: isLast)
                    if let combo = record.combo, !combo.name.isEmpty {
                        Text(combo.name)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(isLast ? Theme.goldLight
                                                    : Theme.cream.opacity(0.8))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.4), in: Capsule())
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func miniCards(_ cards: [Card], highlight: Bool) -> some View {
        let cardW: CGFloat = 36
        let step: CGFloat = cards.count > 6 ? 15 : 19
        let totalW = cardW + CGFloat(max(0, cards.count - 1)) * step
        return ZStack {
            ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                CardView(card: card, width: cardW,
                         selected: highlight, levelRank: vm.roundLevel)
                    .equatable()
                    .offset(x: CGFloat(index) * step - (totalW - cardW) / 2)
            }
        }
        .frame(width: totalW, height: cardW * 1.42)
    }

    /// 特效粒子原点：出牌座位的出牌区中心。
    private func fxOrigin(seat: Int, w: CGFloat, h: CGFloat,
                          handTop: CGFloat) -> CGPoint {
        switch seat {
        case 1: return CGPoint(x: w * 0.29, y: h * 0.38)
        case 2: return CGPoint(x: w / 2, y: h * 0.31)
        case 3: return CGPoint(x: w * 0.71, y: h * 0.38)
        default: return CGPoint(x: w / 2 + 16, y: handTop - 50)
        }
    }

    // MARK: - 操作按钮

    private var canPass: Bool {
        guard vm.isPlayerTurn, !vm.trustee else { return false }
        guard let last = vm.lastPlay else { return false }
        return last.seat != 0
    }

    /// 底部栏背景（v2.0.28，参考天天爱掼蛋底部栏）：
    /// 半透明深色全宽栏，顶部一条金色细线。
    private var bottomBarBackground: some View {
        ZStack(alignment: .top) {
            Color(red: 0.03, green: 0.05, blue: 0.10).opacity(0.72)
            Rectangle()
                .fill(Theme.gold.opacity(0.45))
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        // 底栏空白点击取消选中（v2.0.36 Hayden 反馈点空白
        // 只有上半部分有效）：以前空手势吞掉点击，底栏
        // 空白点按什么都不发生；按钮本身在上层不受影响。
        // 按住底栏空白同样进透明化（v2.1.4），松开不取消。
        .gesture(blankPressGesture {
            if vm.noBeat { vm.noBeatPassNow() }
            else { vm.clearSelection() }
        })
    }

    /// 底部栏（v2.0.31 按参考图）：左下己方头像，花色图标
    /// 底部中央一排，托管+理牌/还原在底部右侧。底栏在手牌
    /// 下方净空不挡牌；己方头像紧凑徽章进底栏（真人头像+
    /// 「你」+剩张数，当前回合金边/警报灯保持）。
    private func bottomControls(width: CGFloat) -> some View {
        ZStack {
            // 花色按钮底部中央（真居中，不受左右宽度影响）
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { suit in
                    suitButton(suit: suit)
                }
            }
            HStack(spacing: 8) {
                seatBadge(seat: 0, compact: true)
                Spacer()
                // 托管按钮（v2.0.33 Hayden 追加）：开启托管后
                // 显示「托管中」并高亮呼吸，与手牌发暗同步；
                // 再点或点中央「取消托管」大字恢复「托管」。
                Button {
                    SoundManager.shared.click()
                    vm.setTrustee(!vm.trustee)
                } label: {
                    Text(vm.trustee ? "托管中" : "托管")
                        .font(.system(size: 14.5, weight: .bold))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                }
                .buttonStyle(NavyGoldButtonStyle(prominent: vm.trustee))
                .modifier(TrusteePulseModifier(active: vm.trustee))

                Button {
                    SoundManager.shared.click()
                    vm.sortToggle()
                } label: {
                    Text(vm.grouped ? "还原" : "理牌")
                        .font(.system(size: 14.5, weight: .bold))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                }
                .buttonStyle(NavyGoldButtonStyle())
            }
            .padding(.horizontal, 12)
        }
        .frame(width: width)
        // 底栏空白（头像/按钮之间）进透明化（v2.1.8）：
        // 以前 bottomControls 整幅盖住底栏背景手势，
        // 按底栏空白没反应；按钮在上层优先不受影响。
        .background(Color.clear.contentShape(Rectangle())
            .gesture(blankPressGesture {
                if vm.noBeat { vm.noBeatPassNow() }
                else { vm.clearSelection() }
            }))
    }

    private func suitButton(suit: Int) -> some View {
        let symbols = ["♠", "♥", "♣", "♦"]
        let red = suit == 1 || suit == 3
        // 有该花色同花顺（含逢人配）才彩色+金边微光，没有灰色
        let has = vm.suitFlushAvailable(suit: suit)
        let active = vm.isPlayerTurn && !vm.trustee
        return Button {
            SoundManager.shared.click()
            vm.selectSuitFlush(suit: suit)
        } label: {
            Text(symbols[suit])
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(has
                    ? (red ? Color(red: 1.0, green: 0.36, blue: 0.42) : Theme.cream)
                    : Color(red: 0.42, green: 0.45, blue: 0.50))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(NavyGoldButtonStyle(glow: has, dimmed: !has))
        .disabled(!active)
        .opacity(active ? 1.0 : 0.75)
        .animation(.easeInOut(duration: 0.2), value: has)
    }

    // MARK: - 玩家手牌

    private var myHand: [Card] {
        vm.hands.count > 0 ? vm.hands[0] : []
    }

    /// 手牌区（v2.0.33 托管效果，参考斗地主托管图）：
    /// 开启托管后己方手牌整体发暗变灰（降饱和+压暗，横排与
    /// 理牌列式都生效，点数仍可辨认），手牌中央显示金色
    /// 大字「取消托管」（无底框，与无牌可管金字同样式），
    /// 点击大字或手牌区域任意处
    /// 取消托管恢复正常亮度；底部栏按钮同步显示「托管中」。
    /// 己方出完后观看对家剩余手牌（v2.0.34 Hayden 澄清）：
    /// 己方已出完、对家还没出完且对局进行中时，底部改显
    /// 对家手牌发暗+金色大字「对家的牌」；对家先出完、
    /// 己方继续打时不显示。
    private var viewingPartnerHand: Bool {
        vm.phase == .playing && vm.finished.contains(0)
            && !vm.finished.contains(2)
            && vm.hands.count > 2 && !vm.hands[2].isEmpty
    }

    private func handArea(width: CGFloat, cardW: CGFloat, handH: CGFloat) -> some View {
        ZStack {
            Group {
                if viewingPartnerHand {
                    partnerHand(width: width, cardW: cardW, handH: handH)
                } else if vm.grouped {
                    groupedHand(width: width, cardW: cardW, handH: handH)
                } else {
                    normalHand(width: width, cardW: cardW, handH: handH)
                }
            }
            // 托管或无牌可管阶段手牌发暗变灰（v2.0.34 Hayden
            // 追加：显示「当前没有大过上家的牌」期间同托管效果，
            // 过牌后 noBeat 清除自动恢复正常）
            // 发暗改到每张牌自身（CardView.dimmed），不再对
            // 整个手牌容器套滤镜/覆盖带，避免矩形直边
            .animation(.easeInOut(duration: 0.3), value: vm.trustee)
            .animation(.easeInOut(duration: 0.3), value: vm.noBeat)
            // 按住空白透明化（v2.1.4，v2.1.7 去延迟）：按下
            // 即只手牌牌面变半透明（含理牌标签），金字/取消
            // 托管大字在 Group 外保持醒目；松开立即恢复。
            .opacity(peekTransparent ? 0.4 : 1)

            if viewingPartnerHand {
                // 对家牌金色大字（透明无卡片，投影描边醒目）
                Text("对家的牌")
                    .font(.system(size: 34, weight: .heavy,
                                  design: .rounded))
                    .foregroundStyle(Theme.goldGradient)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: 1.8, y: 1.8)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: -1.8, y: 1.8)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: 1.8, y: -1.8)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: -1.8, y: -1.8)
                    .shadow(color: .black.opacity(0.65),
                            radius: 6, y: 3)
                    .allowsHitTesting(false)
                    .position(x: width / 2,
                              y: handH - 6 - cardW * 0.71)
                    .transition(.opacity
                        .combined(with: .scale(scale: 0.92)))
            } else if vm.noBeat && !vm.trustee {
                // 无牌可管金字叠在手牌牌面中央（v2.0.35）：
                // 横排/理牌列式底牌中心同为 handH-6-cardW*0.71，
                // 字居中压在发暗的牌面上，醒目可读；不拦截点击，
                // 点击空白过牌由外层透明层处理。
                noBeatHintText
                    .position(x: width / 2,
                              y: handH - 6 - cardW * 0.71)
                    .transition(.opacity
                        .combined(with: .scale(scale: 0.92)))
            } else if vm.trustee {
                // 透明点击层取消托管：覆盖整个手牌区（不画任何压暗带），托管时
                // 手牌手势本就禁用，点任意处取消托管
                Color.clear
                    .contentShape(Rectangle())
                    // 短点取消托管；按住透明化松开不取消（v2.1.4）
                    .gesture(blankPressGesture {
                        SoundManager.shared.click()
                        vm.setTrustee(false)
                    })
                // 金色大字直接叠牌面（v2.1.7 Hayden 要求去掉
                // 深色圆角底框+橙边，即截图里的「黑边」），
                // 样式与无牌可管金字一致；padding 只扩大
                // 点按区域，不画任何底框。
                Text("取消托管")
                    .font(.system(size: 36, weight: .heavy,
                                  design: .rounded))
                    .foregroundStyle(Theme.goldGradient)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: 1.8, y: 1.8)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: -1.8, y: 1.8)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: 1.8, y: -1.8)
                    .shadow(color: Color(red: 0.45, green: 0.22,
                                         blue: 0.0), radius: 0,
                            x: -1.8, y: -1.8)
                    .shadow(color: .black.opacity(0.65),
                            radius: 6, y: 3)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        SoundManager.shared.click()
                        vm.setTrustee(false)
                    }
                    .position(x: width / 2,
                              y: handH - 6 - cardW * 0.71)
                    .transition(.opacity
                        .combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: vm.trustee)
    }

    /// 对家剩余手牌（只读观看，实时随对家出牌减少）。
    private func partnerHand(width: CGFloat, cardW: CGFloat,
                             handH: CGFloat) -> some View {
        let hand = vm.hands[2]  // hands 始终保持 sortedHand 顺序（发牌/进贡时排序、出牌只过滤），不再每帧重排
        let n = hand.count
        let avail = width - 24
        let step: CGFloat = n > 1
            ? min(cardW * 0.64, (avail - cardW) / CGFloat(n - 1))
            : 0
        let totalW = cardW + CGFloat(max(0, n - 1)) * step
        let startX = (width - totalW) / 2
        return ZStack {
            ForEach(Array(hand.enumerated()), id: \.offset) { index, card in
                CardView(card: card, width: cardW, selected: false,
                         levelRank: vm.roundLevel, dimmed: true)
                    .equatable()
                    .position(x: startX + CGFloat(index) * step + cardW / 2,
                              y: handH - 6 - cardW * 0.71)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.3), value: n)
    }

    private func normalHand(width: CGFloat, cardW: CGFloat, handH: CGFloat) -> some View {
        let hand = myHand
        let n = hand.count
        let avail = width - 24
        let step: CGFloat = n > 1
            ? min(cardW * 0.64, (avail - cardW) / CGFloat(n - 1))
            : 0
        let totalW = cardW + CGFloat(max(0, n - 1)) * step
        let startX = (width - totalW) / 2
        return ZStack {
            Color.clear
                .contentShape(Rectangle())
            ForEach(Array(hand.enumerated()), id: \.offset) { index, card in
                let isSel = vm.selected.contains(card.id)
                CardView(card: card, width: cardW, selected: isSel,
                         levelRank: vm.roundLevel, dimmed: vm.trustee || vm.noBeat)
                    .equatable()
                    .position(x: startX + CGFloat(index) * step + cardW / 2,
                              y: handH - 6 - cardW * 0.71 - (isSel ? 12 : 0))
                    .animation(.easeOut(duration: 0.14), value: isSel)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if vm.trustee {
                        if handDrag.slideSelecting == nil {
                            handDrag.slideInvalid = true
                            beginPeekPress()
                        }
                        return
                    }
                    guard n > 0,
                          !handDrag.slideInvalid else { return }
                    // v2.0.24 命中收紧 + v2.0.25 滑动选牌：
                    // 起点必须落在牌面上（纵向容差 3pt，选中
                    // 上移的牌按上移后位置判），点/滑起点在
                    // 牌上方空白整段无效，不误选。
                    let x = value.location.x
                    guard x >= startX - 2,
                          x <= startX + CGFloat(n - 1) * step + cardW + 2 else {
                        if handDrag.slideSelecting == nil {
                            handDrag.slideInvalid = true
                            beginPeekPress()
                        }
                        return
                    }
                    let raw = step > 0 ? Int((x - startX) / step) : 0
                    let index = min(max(raw, 0), n - 1)
                    let cardTop = handH - 6 - cardW * 1.42
                        - (vm.selected.contains(hand[index].id) ? 12 : 0)
                    guard value.location.y >= cardTop - 3,
                          value.location.y <= handH - 3 else {
                        if handDrag.slideSelecting == nil {
                            handDrag.slideInvalid = true
                            beginPeekPress()
                        }
                        return
                    }
                    // 起点决定模式：未选→划过选中，已选→划过取消
                    if handDrag.slideSelecting == nil {
                        handDrag.slideSelecting =
                            !vm.selected.contains(hand[index].id)
                        handDrag.slideLastIndex = index
                    }
                    // 快滑补齐：两采样点之间的牌全部算划过，
                    // 方向任意（左右滑都行），不跳牌
                    let from = handDrag.slideLastIndex
                    handDrag.slideLastIndex = index
                    let lo = min(from, index), hi = max(from, index)
                    var batch: [Card] = []
                    for i in lo...hi
                    where !handDrag.visited.contains(hand[i].id) {
                        handDrag.visited.insert(hand[i].id)
                        batch.append(hand[i])
                    }
                    if !batch.isEmpty {
                        vm.slideSelect(batch,
                                       select: handDrag.slideSelecting ?? true)
                    }
                }
                .onEnded { value in
                    // 点手牌区空白取消选中（v2.0.36）：手牌区
                    // 全幅手势以前把下半部分空白点按吞掉
                    // （起点不在牌面整段无效、什么都不发生），
                    // 只有上半部分背景空白能取消。起点在空白
                    // 且基本没移动的点按＝取消选中；从空白
                    // 滑进牌面仍整段无效不补选、不取消。
                    let heldLong = endPeekPress()
                    let blankTap = !heldLong && handDrag.slideInvalid
                        && abs(value.translation.width) < 10
                        && abs(value.translation.height) < 10
                    handDrag.visited.removeAll()
                    handDrag.slideSelecting = nil
                    handDrag.slideLastIndex = -1
                    handDrag.slideInvalid = false
                    if blankTap && !vm.trustee {
                        if vm.noBeat { vm.noBeatPassNow() }
                        else { vm.clearSelection() }
                    }
                })
    }

    /// 一键理分组显示（v2.0.9）：按 AI.groupHand 的牌型组合分列，
    /// 组内横向错开叠放（每张露出点数+花色角标，炸弹能数清张数），
    /// 整排铺满安全区可用宽度，列间距/错开步距随组数自适应；
    /// 牌面大小不变。短按整组选、长按选单张、滑动逐组选。
    /// 理牌后列式叠放布局（v2.0.22，参考天天爱掼蛋一键理牌）：
    /// 每组合一列，列内牌上下叠放——底牌完整露出，上面的牌只露
    /// 顶部点数花色（顺子底牌最小、往上渐大）；列与列左右排开
    /// 铺满手牌区；竖排小标签贴底牌左下角（炸弹红、顺子绿，
    /// 单张/对子无标签）；选中整列上移。手牌大小不缩小，列高
    /// 不够时收叠放步距。短按整组/长按单张/滑动选列不变。
    private func groupedHand(width: CGFloat, cardW: CGFloat, handH: CGFloat) -> some View {
        let groups = vm.groupedGroups.isEmpty
            ? myHand.map { [$0] } : vm.groupedGroups
        let cols = max(groups.count, 1)
        let cardH = cardW * 1.42
        // v2.0.31：己方头像已进左下底部栏、己方倒计时在
        // 操作组内，牌列区不再需要左侧净空，整排靠拢居中
        // 于全宽；列高封顶与图层秩序不变，不挡头像/倒计时。
        let leftReserve: CGFloat = 12
        let avail = width - 12 - leftReserve
        // 列间距（v2.0.23，Hayden 要求理牌后牌都靠一起）：
        // 列与列紧贴（固定小间距 3）整排居中，不再分散铺满
        // 留大空隙；列太多放不下时才收间距甚至轻微叠列，
        // 手牌大小不缩小
        var gap: CGFloat = 3
        if cols > 1 {
            gap = min(3, max(-cardW * 0.38,
                             (avail - CGFloat(cols) * cardW)
                                 / CGFloat(cols - 1)))
        }
        let totalW = CGFloat(cols) * cardW + CGFloat(max(0, cols - 1)) * gap
        var groupX: [CGFloat] = []
        var cursor = leftReserve + (avail - totalW) / 2
        for _ in groups {
            groupX.append(cursor)
            cursor += cardW + gap
        }
        let groupWidths = groups.map { _ in cardW }
        // 纵向叠放步距自适应压缩（v2.0.27 列高封顶）：
        // 理想步距约 0.40 倍牌宽（参考视频列内紧凑只露点数）；
        // 最高列（含选中上移 8）顶部封顶在手牌区顶下 4
        // （即 handTop-50，自己头像/倒计时行下沿之下），张数越多
        // 步距越小（5 张约 24、6 张约 19、7 张约 16，
        // 至少露点数），手牌大小不缩小、无下限突破封顶。
        let maxCount = groups.map { $0.count }.max() ?? 1
        let bottomY = handH - 6
        let raise: CGFloat = 8
        var stepY: CGFloat = cardW * 0.40
        if maxCount > 1 {
            let capH = handH - 10 - raise
            stepY = min(stepY, (capH - cardH) / CGFloat(maxCount - 1))
            stepY = max(6, stepY)
        }
        let baseY = bottomY - cardH / 2   // 底牌中心 y
        return ZStack {
            Color.clear
                .contentShape(Rectangle())
            ForEach(Array(groups.enumerated()), id: \.offset) { colIndex, group in
                let gx = groupX[colIndex]
                ForEach(Array(group.enumerated()), id: \.offset) { row, card in
                    let isSel = vm.selected.contains(card.id)
                    CardView(card: card, width: cardW, selected: isSel,
                             levelRank: vm.roundLevel,
                             dimmed: vm.trustee || vm.noBeat)
                        .equatable()
                        .position(x: gx + cardW / 2,
                                  y: baseY - CGFloat(row) * stepY
                                      - (isSel ? raise : 0))
                        // 下面的牌压住上面的牌（底牌在最上层）
                        .zIndex(Double(colIndex * 16 + (group.count - row)))
                        .animation(.easeOut(duration: 0.14), value: isSel)
                }
                if let tag = groupTag(group) {
                    let bottomSel = group.first.map {
                        vm.selected.contains($0.id)
                    } ?? false
                    let tagH = CGFloat(tag.text.count) * 11 + 7
                    // 竖排小标签贴底牌左下角（参考视频样式：
                    // 白底、彩色边框+竖排字），选中跟随底牌上移
                    Text(tag.text.map { String($0) }.joined(separator: "\n"))
                        .font(.system(size: 10, weight: .bold))
                        .lineSpacing(1)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(tag.color)
                        .frame(width: 15, height: tagH)
                        .background(Color.white.opacity(0.95),
                                    in: RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(tag.color, lineWidth: 1.2))
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .position(x: gx + 9.5,
                                  y: bottomY - tagH / 2 - 3
                                      - (bottomSel ? raise : 0))
                        .zIndex(500 + Double(colIndex))
                        .animation(.easeOut(duration: 0.14), value: bottomSel)
                        .allowsHitTesting(false)
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if vm.trustee {
                        if handDrag.groupedStart == nil {
                            handDrag.groupedStart = Date()
                            handDrag.groupedInvalid = true
                            beginPeekPress()
                        }
                        return
                    }
                    guard !handDrag.groupedInvalid else { return }
                    let col = columnIndex(at: value.location.x,
                                          groupX: groupX,
                                          groupWidths: groupWidths)
                    let isFirstEvent = handDrag.groupedStart == nil
                    if isFirstEvent {
                        handDrag.groupedStart = Date()
                        handDrag.groupedStartCol = col
                        handDrag.groupedMoved = false
                        handDrag.groupedVisited = []
                        handDrag.groupedLastCol = col
                        handDrag.groupedSelecting = nil
                    }
                    // 起点不在任何列牌面上：整段手势无效
                    // （v2.0.24 命中收紧，点列上方空白不选，
                    // 滑进列里也不补选）
                    guard col >= 0 else {
                        if isFirstEvent {
                            handDrag.groupedInvalid = true
                            beginPeekPress()
                        }
                        return
                    }
                    let colTop = bottomY - cardH
                        - CGFloat(max(groups[col].count - 1, 0)) * stepY
                        - (groups[col].allSatisfy {
                            vm.selected.contains($0.id) } ? raise : 0)
                    guard value.location.y >= colTop - 3,
                          value.location.y <= bottomY + 3 else {
                        if isFirstEvent {
                            handDrag.groupedInvalid = true
                            beginPeekPress()
                        }
                        return
                    }
                    if col != handDrag.groupedStartCol {
                        handDrag.groupedMoved = true
                    }
                    // 滑动选列（v2.0.25）：模式由起点列决定
                    // （整列已选→划过取消，否则划过整列选中），
                    // 快滑补齐中间列；第一列等确认滑动后才
                    // 应用，避免与短按整组/长按单张冲突。
                    if handDrag.groupedMoved {
                        if handDrag.groupedSelecting == nil,
                           handDrag.groupedStartCol >= 0 {
                            let startGroup = groups[handDrag.groupedStartCol]
                            handDrag.groupedSelecting = !startGroup.allSatisfy {
                                vm.selected.contains($0.id) }
                        }
                        let from = handDrag.groupedLastCol >= 0
                            ? handDrag.groupedLastCol : col
                        let lo = min(from, col), hi = max(from, col)
                        var batch: [Card] = []
                        for c in lo...hi
                        where c >= 0 && c < groups.count
                            && !handDrag.groupedVisited.contains(c) {
                            handDrag.groupedVisited.insert(c)
                            batch.append(contentsOf: groups[c])
                        }
                        if !batch.isEmpty {
                            vm.slideSelect(
                                batch,
                                select: handDrag.groupedSelecting ?? true)
                        }
                    }
                    handDrag.groupedLastCol = col
                }
                .onEnded { value in
                    defer {
                        handDrag.groupedStart = nil
                        handDrag.groupedStartCol = -1
                        handDrag.groupedMoved = false
                        handDrag.groupedVisited = []
                        handDrag.groupedSelecting = nil
                        handDrag.groupedLastCol = -1
                        handDrag.groupedInvalid = false
                    }
                    // 点理牌区空白取消选中（v2.0.36）：列间
                    // 空隙/列上方/两侧空白基本没移动的点按
                    // 取消选中；从空白滑进列里仍整段无效。
                    // 按住透明化松开不取消（v2.1.4）。
                    let heldLong = endPeekPress()
                    if !heldLong && handDrag.groupedInvalid
                        && abs(value.translation.width) < 10
                        && abs(value.translation.height) < 10
                        && !vm.trustee {
                        if vm.noBeat { vm.noBeatPassNow() }
                        else { vm.clearSelection() }
                        return
                    }
                    guard !vm.trustee, !handDrag.groupedMoved,
                          !handDrag.groupedInvalid,
                          handDrag.groupedStartCol >= 0,
                          handDrag.groupedStartCol < groups.count else { return }
                    let duration = handDrag.groupedStart
                        .map { Date().timeIntervalSince($0) } ?? 0
                    let group = groups[handDrag.groupedStartCol]
                    // 按落点纵向位置定位点中的那张（底牌完整区
                    // 归底牌，往上每步距一列露头）
                    let y = value.location.y
                    var row = 0
                    if stepY > 0 && group.count > 1 {
                        row = Int(floor((bottomY - cardH - y) / stepY)) + 1
                        row = min(max(row, 0), group.count - 1)
                    }
                    if duration >= 0.4 {
                        // 长按：选/取消单张
                        vm.toggleSelect(group[row])
                    } else if group.count > 1
                        && group.allSatisfy({
                            vm.selected.contains($0.id) }) {
                        // 整组已选中时单点某张（v2.0.25）：只留
                        // 该张选中，组合内其他牌取消，其他组合
                        // 选中状态保持
                        vm.selectOnlyInGroup(group, card: group[row])
                    } else {
                        // 短按未选/半选组合：整组选中
                        vm.toggleSelectGroup(group)
                    }
                })
    }

    private func columnIndex(at x: CGFloat, groupX: [CGFloat],
                             groupWidths: [CGFloat]) -> Int {
        for i in groupX.indices {
            if x >= groupX[i] - 1 && x <= groupX[i] + groupWidths[i] + 1 {
                return i
            }
        }
        return -1
    }

    /// 组合竖标签（v2.0.22 参考视频）：炸弹红（4 张写「炸弹」、
    /// 5 张起写「五炸」等）、顺子绿、同花顺金、钢板/三连对蓝紫、
    /// 三带二橙、三张青；单张/对子无标签。
    private func groupTag(_ group: [Card]) -> (text: String, color: Color)? {
        guard let info = Rules.analyze(group, level: vm.roundLevel) else {
            return nil
        }
        let cn = ["", "", "", "", "四", "五", "六", "七", "八", "九", "十"]
        switch info.type {
        case .jokerBomb:
            return ("天王炸", Color(red: 0.85, green: 0.10, blue: 0.16))
        case .bomb:
            let text = group.count >= 5 && group.count < cn.count
                ? "\(cn[group.count])炸" : "炸弹"
            return (text, Color(red: 0.85, green: 0.10, blue: 0.16))
        case .sflush:
            return ("同花顺", Color(red: 0.72, green: 0.48, blue: 0.05))
        case .straight:
            return ("顺子", Color(red: 0.10, green: 0.55, blue: 0.25))
        case .trioSeq:
            return ("钢板", Color(red: 0.35, green: 0.25, blue: 0.75))
        case .pairSeq:
            let pairs = group.count / 2
            let text = pairs >= 3 && pairs < cn.count
                ? "\(cn[pairs])连对" : "连对"
            return (text, Color(red: 0.20, green: 0.35, blue: 0.80))
        case .full:
            return ("三带二", Color(red: 0.85, green: 0.45, blue: 0.08))
        case .trio:
            return ("三张", Color(red: 0.05, green: 0.50, blue: 0.55))
        case .pair, .single:
            return nil
        }
    }

    // MARK: - 阶段面板

    // MARK: - 发牌动画（不可跳过，约 2.8 秒）
    //
    // 实现在 DealAnimationView.swift：Core Animation 硬件加速，
    // 中央牌堆逐轮逆时针连发四家、自己手牌逐张飞入后理牌定位、
    // 级牌提示与首出标记后状态机才衔接进贡/开打并启动倒计时。
    // 点按只防误触、不结束动画（Hayden 明确要求不可跳过）。

    /// 首出标记位置（v2.0.25，Hayden 要求放到右边）：牌桌右边
    /// 空位——右上角按钮排下方、右家徽章上方。徽章宽约 98，
    /// 中心 x = w-64 时右缘留 15、安全区内；纵向中心 78，
    /// 上不压按钮排（底约 48）、下不压右家徽章（顶约 107），
    /// 左不压右家气泡（中心 w-152）、不挡出牌区/倒计时/按钮排。
    /// 四座位首出都在这里显示，徽章内带首出玩家名与指向箭头。
    private func firstMarkPosition(w: CGFloat, h: CGFloat) -> CGPoint {
        CGPoint(x: w - 64, y: w > h ? 78 : 150)
    }

    private var tributePanel: some View {
        VStack(spacing: 8) {
            Text("进贡")
                .font(.system(size: 22, weight: .black, design: .rounded))
                .foregroundStyle(Theme.goldGradient)
            Text(vm.tributeNote)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(Theme.cream)
                .multilineTextAlignment(.center)
                .lineLimit(5)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .frame(maxWidth: 520)
        .background(Theme.navy.opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18)
            .strokeBorder(Theme.goldBorder, lineWidth: 1.6))
        .shadow(color: .black.opacity(0.55), radius: 16, y: 8)
        .allowsHitTesting(false)
    }

    private func settlementOverlay(w: CGFloat, h: CGFloat) -> some View {
        let buttonTitle: String
        if vm.mode == .quick {
            buttonTitle = "回到首页"
        } else if vm.matchOver {
            buttonTitle = "重新开赛"
        } else {
            buttonTitle = "下一局"
        }
        return ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(vm.settlementTitle.isEmpty ? "本局结束" : vm.settlementTitle)
                    .font(.system(size: 32, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.goldGradient)
                    .shadow(color: Theme.gold.opacity(0.4), radius: 10)
                if !vm.settlementText.isEmpty {
                    ScrollView(showsIndicators: false) {
                        Text(vm.settlementText)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.cream)
                            .multilineTextAlignment(.center)
                            .lineSpacing(5)
                    }
                    .frame(maxHeight: h * 0.42)
                }
                // 单机快速一局结算：再来一局 + 回到首页并排
                // （v2.1.3 Hayden 要求）；完整对局/联机结算保持
                // 原样单按钮。
                if vm.mode == .quick && vm.netRole == .none {
                    HStack(spacing: 16) {
                        Button {
                            SoundManager.shared.click()
                            SoundManager.shared.haptic()
                            vm.playAgainQuick()
                        } label: {
                            Text("再来一局")
                                .font(.system(size: 20, weight: .black, design: .rounded))
                                .padding(.horizontal, 40)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(NavyGoldButtonStyle(prominent: true))
                        Button {
                            SoundManager.shared.click()
                            SoundManager.shared.haptic()
                            vm.nextRound()
                        } label: {
                            Text("回到首页")
                                .font(.system(size: 20, weight: .black, design: .rounded))
                                .padding(.horizontal, 40)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(NavyGoldButtonStyle())
                    }
                } else {
                    Button {
                        SoundManager.shared.click()
                        SoundManager.shared.haptic()
                        vm.nextRound()
                    } label: {
                        Text(buttonTitle)
                            .font(.system(size: 20, weight: .black, design: .rounded))
                            .padding(.horizontal, 52)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(NavyGoldButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .frame(maxWidth: min(560, w - 48))
            .background(
                LinearGradient(colors: [Theme.navyLight, Theme.navyDeep],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Theme.goldBorder, lineWidth: 1.8))
            .shadow(color: .black.opacity(0.6), radius: 22, y: 10)
            .position(x: w / 2, y: h / 2)
        }
    }
}

/// 左上角信息框统一边框样式（v2.0.33 Hayden 要求同步）：
/// 级牌信息框与播报栏共用同一套——深蓝渐变底、双层金边
/// （外粗内细）、圆角 14、微光阴影，像一套组件。
private struct InfoPanelStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                LinearGradient(colors: [Theme.navyLight.opacity(0.92),
                                        Theme.navyDeep.opacity(0.94)],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Theme.goldGradient, lineWidth: 1.8))
            .overlay(RoundedRectangle(cornerRadius: 10.5)
                .strokeBorder(Theme.gold.opacity(0.38), lineWidth: 0.8)
                .padding(3.5))
            .shadow(color: Theme.gold.opacity(0.35), radius: 9, y: 2)
            .shadow(color: .black.opacity(0.45), radius: 6, y: 3)
    }
}

/// 托管中按钮呼吸高亮（v2.0.33）：托管开启时金色光晕
/// 脉冲呼吸，一眼看出托管中；关闭立即停。
private struct TrusteePulseModifier: ViewModifier {
    let active: Bool
    @State private var pulse = false

    func body(content: Content) -> some View {
        content
            .shadow(color: Theme.gold.opacity(active
                        ? (pulse ? 0.85 : 0.25) : 0),
                    radius: active ? (pulse ? 12 : 5) : 0)
            .scaleEffect(active && pulse ? 1.05 : 1.0)
            .animation(active
                ? .easeInOut(duration: 0.8).repeatForever(
                    autoreverses: true)
                : .easeInOut(duration: 0.2),
                value: pulse)
            .onChange(of: active) { _, on in
                pulse = on
            }
            .onAppear { pulse = active }
    }
}

/// 剩余 10 张警报灯：红色圆灯固定节奏呼吸闪烁（独立视图，
/// 系统动画驱动不逐帧重排，不增加掉帧）。
struct AlarmLightView: View {
    @State private var lit = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.red.opacity(0.35))
                .frame(width: 26, height: 26)
                .scaleEffect(lit ? 1.25 : 0.85)
            Circle()
                .fill(LinearGradient(
                    colors: [Color(red: 1.0, green: 0.45, blue: 0.40),
                             Color(red: 0.85, green: 0.08, blue: 0.10)],
                    startPoint: .top, endPoint: .bottom))
                .frame(width: 17, height: 17)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.6))
            Image(systemName: "exclamationmark")
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(.white)
        }
        .opacity(lit ? 1.0 : 0.35)
        .shadow(color: Color.red.opacity(lit ? 0.85 : 0.25), radius: 7)
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.55)
                .repeatForever(autoreverses: true)) {
                lit = true
            }
        }
    }
}

/// AI 思考指示（v2.0.32）：头像旁三个小点依次呼吸，
/// 轻微不吵，思考结束自动消失（父视图按 aiThinkingSeat 显示）。
struct ThinkingDotsView: View {
    @State private var phase = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Theme.goldLight)
                    .frame(width: 5, height: 5)
                    .opacity(phase ? 1.0 : 0.25)
                    .scaleEffect(phase ? 1.15 : 0.8)
                    .animation(.easeInOut(duration: 0.45)
                        .repeatForever(autoreverses: true)
                        .delay(Double(i) * 0.15), value: phase)
            }
        }
        .allowsHitTesting(false)
        .onAppear { phase = true }
    }
}

/// 首出标记（v2.0.25 精美动画版，Hayden 要求）：牌桌右边
/// 深蓝金边徽章，带首出玩家名与指向其座位的箭头。
/// 入场从右侧滑入弹跳缩放 + 金光扫过 + 金色粒子微光，
/// 之后持续呼吸光晕脉冲；首手出/不出后由父视图淡出。
/// 全部 SwiftUI 系统动画（GPU 合成），小视图不掉帧。
struct FirstMarkView: View {
    var name: String
    var seat: Int
    var appearDelay: Double = 0

    @State private var entered = false
    @State private var glow = false
    @State private var shine = false

    /// 箭头指向首出座位：右家在标记正下方，对家左上，
    /// 左家正左，自己左下。
    private var arrowIcon: String {
        switch seat {
        case 1: return "arrow.left"
        case 2: return "arrow.up.left"
        case 3: return "arrow.down"
        default: return "arrow.down.left"
        }
    }

    var body: some View {
        badge
            // 呼吸光晕（外层，与入场缩放互不打架）
            .scaleEffect(glow ? 1.04 : 1.0)
            .shadow(color: Theme.gold.opacity(glow ? 0.95 : 0.55),
                    radius: glow ? 16 : 9)
            .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            // 入场：右侧滑入 + 弹跳缩放 + 轻旋回正
            .scaleEffect(entered ? 1.0 : 0.3)
            .rotationEffect(.degrees(entered ? 0 : 8))
            .offset(x: entered ? 0 : 52)
            .opacity(entered ? 1 : 0)
            .overlay(sparkles)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.spring(response: 0.48,
                                      dampingFraction: 0.55)
                                .delay(appearDelay)) {
                    entered = true
                }
                withAnimation(.easeInOut(duration: 1.05)
                                .repeatForever(autoreverses: true)
                                .delay(appearDelay + 0.45)) {
                    glow = true
                }
                withAnimation(.linear(duration: 1.7)
                                .repeatForever(autoreverses: false)
                                .delay(appearDelay + 0.35)) {
                    shine = true
                }
            }
    }

    private var badge: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(Theme.goldGradient)
                    .frame(width: 30, height: 30)
                    .overlay(Circle().strokeBorder(
                        Color(red: 1.0, green: 0.95, blue: 0.75),
                        lineWidth: 1.4))
                Image(systemName: arrowIcon)
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(Color(red: 0.35, green: 0.20,
                                           blue: 0.0))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("首 出")
                    .font(.system(size: 17, weight: .black,
                                  design: .rounded))
                    .foregroundStyle(Theme.goldGradient)
                Text(name)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.cream.opacity(0.92))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 98)
        .background(
            LinearGradient(colors: [Theme.navyLight, Theme.navyDeep],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .strokeBorder(Theme.goldBorder, lineWidth: 1.8))
        // 金光扫过：斜向高光带周期横扫徽章表面
        .overlay(
            LinearGradient(
                colors: [.clear,
                         Color.white.opacity(0.38),
                         Theme.goldLight.opacity(0.30),
                         .clear],
                startPoint: .leading, endPoint: .trailing)
            .frame(width: 44)
            .rotationEffect(.degrees(18))
            .offset(x: shine ? 78 : -78)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// 徽章四周金色粒子微光：小星点错峰闪烁升腾。
    private var sparkles: some View {
        ZStack {
            ForEach(0..<7, id: \.self) { i in
                SparkleDot(delay: appearDelay + 0.3
                           + Double(i) * 0.22)
                    .offset(x: sparklePos(i).x, y: sparklePos(i).y)
            }
        }
        .opacity(entered ? 1 : 0)
    }

    private func sparklePos(_ i: Int) -> CGPoint {
        let pts: [CGPoint] = [
            CGPoint(x: -52, y: -22), CGPoint(x: -30, y: -30),
            CGPoint(x: 6, y: -32), CGPoint(x: 40, y: -26),
            CGPoint(x: 54, y: -4), CGPoint(x: 34, y: 26),
            CGPoint(x: -44, y: 24),
        ]
        return pts[i % pts.count]
    }
}

/// 单个金色微光粒子：缩放+透明度错峰呼吸闪烁。
private struct SparkleDot: View {
    var delay: Double
    @State private var twinkle = false

    var body: some View {
        Image(systemName: "sparkle")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Theme.goldLight)
            .scaleEffect(twinkle ? 1.25 : 0.45)
            .opacity(twinkle ? 1.0 : 0.15)
            .shadow(color: Theme.gold.opacity(0.9), radius: 4)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.75)
                                .repeatForever(autoreverses: true)
                                .delay(delay)) {
                    twinkle = true
                }
            }
    }
}


/// 座位徽章「剩 X 张」小标签：发牌期间观察 DealCounter 显示
/// 已落牌数，更新只重排这一个小标签（v2.0.11）。
private struct DealtCountLabel: View {
    @ObservedObject var counter: DealCounter
    var seat: Int
    var dealing: Bool
    var fallback: Int

    var body: some View {
        let count = dealing && seat >= 0 && seat < counter.counts.count
            ? counter.counts[seat] : fallback
        Text("剩 \(count) 张")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Theme.cream.opacity(0.75))
    }
}

/// 滑动选牌手势状态（v2.0.18）：无 @Published 属性的引用对象，
/// 拖动中改它不触发视图更新，避免每划过一张牌整桌重建闪烁。
private final class HandDragTracker: ObservableObject {
    var visited: Set<Int> = []
    // 滑动选牌模式（v2.0.25）：由起点牌决定整段滑动是选中
    // 还是取消（起点已选→划过取消，起点未选→划过选中）；
    // slideLastIndex 用于快滑时补齐两采样点之间跳过的牌；
    // 起点不在牌面上则整段手势无效（命中收紧不回退）。
    var slideSelecting: Bool? = nil
    var slideLastIndex: Int = -1
    var slideInvalid: Bool = false
    var groupedVisited: Set<Int> = []
    var groupedStart: Date? = nil
    var groupedStartCol: Int = -1
    var groupedMoved: Bool = false
    var groupedSelecting: Bool? = nil
    var groupedLastCol: Int = -1
    var groupedInvalid: Bool = false
    // 按住空白透明化按下时刻（v2.1.7 去延迟）：按下即
    // 透明化，时刻只供松开时区分短点/按住；放引用对象
    // 里不触发视图更新，只有 peekTransparent 变化才更新
    var peekPressStart: Date? = nil
}

/// 倒计时圆环（v2.0.15 设计，v2.0.30 抽为独立视图）：
/// 深蓝底金边圆环，进度随 15 秒缩短，中央数字+小闹钟；
/// ≤5 秒变红脉冲。AI 回合贴头像旁、己方并入操作组共用。
private struct ClockRingView: View {
    var countdown: Int
    var scaleFactor: CGFloat

    var body: some View {
        let urgent = countdown <= 5
        let size: CGFloat = 52 * scaleFactor
        let fraction = CGFloat(max(0, min(15, countdown))) / 15.0
        return ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [Theme.navyLight, Theme.navyDeep],
                    startPoint: .top, endPoint: .bottom))
            Circle()
                .strokeBorder(Theme.gold.opacity(0.35),
                              lineWidth: max(1.2, 1.6 * scaleFactor))
            Circle()
                .stroke(Theme.gold.opacity(0.22),
                        style: StrokeStyle(lineWidth: max(3, 4 * scaleFactor),
                                           lineCap: .round))
                .padding(max(2.5, 3.5 * scaleFactor))
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(urgent
                            ? AnyShapeStyle(Color.red)
                            : AnyShapeStyle(Theme.goldGradient),
                        style: StrokeStyle(lineWidth: max(3, 4 * scaleFactor),
                                           lineCap: .round))
                .padding(max(2.5, 3.5 * scaleFactor))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1.0), value: countdown)
            VStack(spacing: -3) {
                Image(systemName: "alarm.fill")
                    .font(.system(size: 10 * scaleFactor, weight: .bold))
                    .foregroundStyle(urgent ? Color.red : Theme.gold)
                Text("\(max(0, countdown))")
                    .font(.system(size: 20 * scaleFactor, weight: .black,
                                  design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(urgent
                        ? Color(red: 1.0, green: 0.45, blue: 0.42)
                        : Theme.cream)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: urgent ? Color.red.opacity(0.65)
                              : Theme.gold.opacity(0.45),
                radius: urgent ? 10 : 7, y: 2)
        .scaleEffect(urgent && countdown % 2 == 0 ? 1.09 : 1.0)
        .animation(.easeInOut(duration: 0.45), value: countdown)
        .allowsHitTesting(false)
    }
}

/// 操作组（不出-倒计时-提示-出牌，v2.0.32 Hayden 最新决定）：
/// 固定居中显示，不再拖动（去掉小巴掌手柄与位置记忆）；
/// 只在己方回合显示（父视图淡入淡出），别人回合整组隐藏，
/// AI 倒计时贴 AI 头像旁显示；托管时整组隐藏，底部栏
/// 「恢复」按钮保留可取消托管。独立视图 equatable 隔离，
/// 倒计时/气泡等整桌更新时参数不变就跳过重建。
private struct ActionClusterView: View, Equatable {
    static func == (lhs: ActionClusterView, rhs: ActionClusterView) -> Bool {
        lhs.pos == rhs.pos && lhs.scaleFactor == rhs.scaleFactor
            && lhs.countdown == rhs.countdown
            && lhs.hintEnabled == rhs.hintEnabled
            && lhs.passEnabled == rhs.passEnabled
            && lhs.playEnabled == rhs.playEnabled
            && lhs.noBeatOnly == rhs.noBeatOnly
            && lhs.clockOpacity == rhs.clockOpacity
    }

    var pos: CGPoint
    var scaleFactor: CGFloat
    var countdown: Int
    var hintEnabled: Bool
    var passEnabled: Bool
    var playEnabled: Bool
    var noBeatOnly: Bool = false
    // 按住空白透明化（v2.1.4）：只倒计时圆环半透明，按钮正常
    var clockOpacity: Double = 1
    var onHint: () -> Void
    var onPass: () -> Void
    var onPlay: () -> Void

    var body: some View {
        Group {
            if noBeatOnly {
                // 无牌可管（v2.0.34 截图样式）：中央只显示
                // 回合倒计时闹钟 + 黄色「不出」按钮，提示/出牌隐藏
                HStack(spacing: 12) {
                    ClockRingView(countdown: countdown, scaleFactor: 1)
                        .frame(width: 52, height: 52)
                        .opacity(clockOpacity)
                        .animation(.easeOut(duration: 0.08),
                                   value: clockOpacity)
                    actionButton("不出", prominent: true,
                                 enabled: passEnabled) { onPass() }
                }
            } else {
                HStack(spacing: 10) {
                    actionButton("不出", prominent: false,
                                 enabled: passEnabled) { onPass() }
                    ClockRingView(countdown: countdown, scaleFactor: 1)
                        .frame(width: 52, height: 52)
                        .opacity(clockOpacity)
                        .animation(.easeOut(duration: 0.08),
                                   value: clockOpacity)
                    actionButton("提示", prominent: false,
                                 enabled: hintEnabled) { onHint() }
                    actionButton("出牌", prominent: true,
                                 enabled: playEnabled) { onPlay() }
                }
            }
        }
        .scaleEffect(scaleFactor)
        .position(pos)
        .animation(.easeInOut(duration: 0.25), value: noBeatOnly)
    }

    private func actionButton(_ title: String, prominent: Bool,
                              enabled: Bool,
                              action: @escaping () -> Void) -> some View {
        Button {
            SoundManager.shared.haptic()
            action()
        } label: {
            Text(title)
                .font(.system(size: 19, weight: .black, design: .rounded))
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .buttonStyle(NavyGoldButtonStyle(prominent: prominent))
        .disabled(!enabled)
        .opacity(enabled ? 1.0 : 0.42)
    }
}

/// 全屏触摸监听：UILongPressGestureRecognizer 最小持续 0 秒，
/// 挂在 window 上、不取消下层触摸、与所有手势同时识别。
/// SwiftUI DragGesture 在部分区域要等手势竞技判定，按下到
/// onChanged 有明显延迟；UIKit 识别器在 touchesBegan 即回调。
/// 排除区（按钮/操作组/手牌牌面/底栏）按下不触发。
private struct PeekTouchOverlay: UIViewRepresentable {
    var excluded: [CGRect]
    var onPress: () -> Void
    var onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        context.coordinator.attach(to: v, excluded: excluded,
                                   onPress: onPress, onRelease: onRelease)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.excluded = excluded
        context.coordinator.onPress = onPress
        context.coordinator.onRelease = onRelease
        context.coordinator.ensureAttached(to: uiView)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var excluded: [CGRect] = []
        var onPress: () -> Void = {}
        var onRelease: () -> Void = {}
        private weak var hostView: UIView?
        private var recognizer: PeekPressRecognizer?
        private var active = false

        func attach(to view: UIView, excluded: [CGRect],
                    onPress: @escaping () -> Void,
                    onRelease: @escaping () -> Void) {
            hostView = view
            self.excluded = excluded
            self.onPress = onPress
            self.onRelease = onRelease
            ensureAttached(to: view)
        }

        func ensureAttached(to view: UIView) {
            hostView = view
            guard recognizer == nil, let window = view.window else { return }
            // 自定义识别器 touchesBegan 即回调：UILongPress
            // 即使 minimumPressDuration=0 在部分区域仍要等
            // 手势竞技判定，右侧空白按下有明显延迟
            let r = PeekPressRecognizer(
                target: self, action: #selector(handle(_:)))
            r.cancelsTouchesInView = false
            r.delaysTouchesBegan = false
            r.delaysTouchesEnded = false
            r.delegate = self
            window.addGestureRecognizer(r)
            recognizer = r
        }

        func detach() {
            if let r = recognizer { r.view?.removeGestureRecognizer(r) }
            recognizer = nil
            if active { active = false; onRelease() }
        }

        @objc private func handle(_ r: PeekPressRecognizer) {
            switch r.state {
            case .began:
                guard let host = hostView else { return }
                let loc = r.location(in: host)
                if excluded.contains(where: { $0.contains(loc) }) { return }
                active = true
                onPress()
            case .ended, .cancelled, .failed:
                if active { active = false; onRelease() }
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}


/// 按下瞬间即 began 的识别器：不做长按/移动判定，
/// touchesBegan 直接进 began，松开/取消进 ended/cancelled。
private final class PeekPressRecognizer: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if state == .possible { state = .began }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if state == .began { state = .changed }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = .cancelled
    }
}
