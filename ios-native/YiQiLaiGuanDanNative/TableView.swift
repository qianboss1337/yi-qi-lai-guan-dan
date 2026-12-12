import SwiftUI

/// 牌桌：四家布局、出牌区、手牌（滑动选牌）、可拖动操作按钮排、
/// 倒计时闹钟、气泡、炸弹特效、发牌/进贡/结算面板。
/// 右上角按钮排为深蓝金边普通按钮（不用液态玻璃）。
struct TableView: View {
    @ObservedObject var vm: GameViewModel
    @ObservedObject var settings: AppSettings
    var onRules: () -> Void
    var onSettings: () -> Void

    // 操作按钮排拖动位置（记住）
    @AppStorage("actionBarOffsetX") private var actionOffsetX: Double = 0
    @AppStorage("actionBarOffsetY") private var actionOffsetY: Double = 0
    @State private var actionDrag: CGSize = .zero

    // 滑动选牌：本次手势已划过的牌，避免重复切换
    @State private var dragVisited: Set<Int> = []

    // 炸弹特效动画
    @State private var bombScale: CGFloat = 0.5
    @State private var bombOpacity: Double = 0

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
            let handTop = h - 4 - handH

            // 操作按钮排默认位置与拖动钳制（始终留在安全区内）
            let actionHalfW: CGFloat = 152 * scaleFactor
            let actionDefault = CGPoint(x: w - margin - actionHalfW,
                                        y: landscape ? handTop - 52
                                                     : handTop - 152)
            let actionPos = CGPoint(
                x: min(max(actionDefault.x + CGFloat(actionOffsetX) + actionDrag.width,
                           margin + actionHalfW),
                       w - margin - actionHalfW),
                y: min(max(actionDefault.y + CGFloat(actionOffsetY) + actionDrag.height,
                           96),
                       handTop - 42))

            ZStack {
                background
                    .onTapGesture { vm.clearSelection() }

                // 顶部：比分框在 FPS 下方，右上角按钮排贴安全区右缘
                levelPanel
                    .position(x: margin + 88, y: 64)
                topRightButtons
                    .position(x: w - margin - 156,
                              y: landscape ? 30 : 92)

                // 四家座位（左右徽章离开岛与边缘）
                seatBadge(seat: 2).position(x: w / 2, y: 34)
                seatBadge(seat: 1).position(x: margin + 56, y: h * 0.34)
                seatBadge(seat: 3).position(x: w - margin - 56, y: h * 0.34)
                seatBadge(seat: 0).position(x: margin + 56, y: handTop - 34)

                // 气泡
                bubbleView(seat: 2).position(x: w / 2 + 158, y: 34)
                bubbleView(seat: 1).position(x: margin + 138, y: h * 0.34 - 42)
                bubbleView(seat: 3).position(x: w - margin - 138, y: h * 0.34 - 42)
                bubbleView(seat: 0).position(x: margin + 218, y: handTop - 34)

                // 各座位最近出牌
                playedZone(seat: 2).position(x: w / 2, y: h * 0.31)
                playedZone(seat: 1).position(x: w * 0.27, y: h * 0.38)
                playedZone(seat: 3).position(x: w * 0.73, y: h * 0.38)
                playedZone(seat: 0).position(x: w / 2 + 16, y: handTop - 66)

                if !vm.message.isEmpty && vm.phase != .dealing {
                    messagePill.position(x: w / 2 + 30, y: h * 0.44)
                }

                if vm.phase == .playing {
                    clockView.position(clockPosition(w: w, h: h, handTop: handTop))
                }

                // 发牌期间隐藏操作区与真实手牌（手牌由发牌层逐张飞入，
                // 落点与真实手牌完全一致，播完无缝衔接、不瞬间整排出现）
                bottomControls
                    .position(x: margin + 160, y: handTop - 82)
                    .opacity(vm.phase == .dealing ? 0 : 1)
                    .allowsHitTesting(vm.phase != .dealing)
                    .animation(.easeInOut(duration: 0.35),
                               value: vm.phase == .dealing)

                actionCluster(defaultPos: actionDefault,
                              minX: margin + actionHalfW,
                              maxX: w - margin - actionHalfW,
                              minY: 96, maxY: handTop - 42)
                    .position(actionPos)
                    .opacity(vm.phase == .dealing ? 0 : 1)
                    .allowsHitTesting(vm.phase != .dealing)
                    .animation(.easeInOut(duration: 0.35),
                               value: vm.phase == .dealing)

                // 发牌期间不渲染真实手牌（27 张带阴影牌面在发牌层
                // 下方参与合成是掉帧元凶之一）；发牌层落点与真实
                // 手牌一致，播完切换无缝。
                if vm.phase != .dealing {
                    handArea(width: w, cardW: cardW, handH: handH)
                        .frame(width: w, height: handH)
                        .position(x: w / 2, y: handTop + handH / 2)
                }

                if !vm.bombFx.isEmpty {
                    bombFxView.position(x: w / 2, y: h * 0.38)
                }

                if vm.firstMarkSeat >= 0
                    && (vm.phase == .tribute || vm.phase == .playing) {
                    FirstMarkView()
                        .position(firstMarkPosition(seat: vm.firstMarkSeat,
                                                    w: w, h: h, handTop: handTop))
                }
                if vm.phase == .dealing {
                    DealOverlayView(vm: vm, hand: myHand, w: w, h: h,
                                    cardW: cardW, handTop: handTop,
                                    handH: handH)
                }
                if vm.phase == .tribute && !vm.tributeNote.isEmpty {
                    tributePanel
                        .frame(maxWidth: min(520, w - 48))
                        .position(x: w / 2, y: h * 0.44)
                }
                if vm.phase == .settlement {
                    settlementOverlay(w: w, h: h)
                }
            }
            .frame(width: w, height: h)
        }
        .onChange(of: vm.bombFx) { _, newValue in
            guard !newValue.isEmpty else { return }
            bombScale = 0.45
            bombOpacity = 0
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) {
                bombScale = 1.12
                bombOpacity = 1
            }
            withAnimation(.easeOut(duration: 0.35).delay(0.85)) {
                bombScale = 1.0
                bombOpacity = 0
            }
        }
    }

    // MARK: - 背景与顶部

    private var background: some View {
        ZStack {
            Theme.tableGradient
            Ellipse()
                .fill(RadialGradient(colors: [Theme.felt.opacity(0.95), Color.clear],
                                     center: .center, startRadius: 20, endRadius: 520))
                .padding(.horizontal, 60)
                .padding(.vertical, 40)
            Ellipse()
                .strokeBorder(Theme.gold.opacity(0.28), lineWidth: 1.5)
                .padding(.horizontal, 90)
                .padding(.vertical, 56)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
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
        .padding(.vertical, 8)
        .background(Theme.navy.opacity(0.82), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Theme.gold.opacity(0.65), lineWidth: 1))
    }

    private var topRightButtons: some View {
        HStack(spacing: 8) {
            topButton("规则", icon: "book.fill") { onRules() }
            topButton("设置", icon: "gearshape.fill") { onSettings() }
            topButton("首页", icon: "house.fill") { vm.goHome() }
            topButton("重开", icon: "arrow.counterclockwise") { vm.restartRound() }
        }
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

    private var messagePill: some View {
        Text(vm.message)
            .font(.system(size: 13.5, weight: .bold))
            .foregroundStyle(Theme.cream)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.45), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.55), lineWidth: 1))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .allowsHitTesting(false)
    }

    // MARK: - 座位 / 气泡 / 闹钟

    private func handCount(_ seat: Int) -> Int {
        guard seat >= 0, seat < vm.hands.count else { return 0 }
        // 发牌中徽章显示已落牌数，逐张涨到 27；开打后显示真实剩余
        if vm.phase == .dealing, seat < vm.dealtCounts.count {
            return vm.dealtCounts[seat]
        }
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

    private func seatBadge(seat: Int) -> some View {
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
                Text(String(name.prefix(1)))
                    .font(.system(size: 19, weight: .black))
                    .foregroundStyle(isOurs ? Color(red: 0.28, green: 0.17, blue: 0.0)
                                            : Theme.cream)
            }
            .frame(width: 42, height: 42)
            .overlay(Circle().strokeBorder(
                isCurrent ? Theme.goldLight : Theme.gold.opacity(0.6),
                lineWidth: isCurrent ? 3 : 1.4))
            .shadow(color: isCurrent ? Theme.gold.opacity(0.8) : .black.opacity(0.4),
                    radius: isCurrent ? 10 : 3)

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isCurrent ? Theme.goldLight : Theme.cream)
                    .lineLimit(1)
                if let label = finishLabel(seat) {
                    Text(label)
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundStyle(Theme.gold)
                } else {
                    Text("剩 \(handCount(seat)) 张")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.cream.opacity(0.75))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.black.opacity(isCurrent ? 0.42 : 0.30),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(isCurrent ? Theme.gold : Color.clear, lineWidth: 1.4))
        .scaleEffect(isCurrent ? 1.06 : 1.0)
        .animation(.easeInOut(duration: 0.25), value: isCurrent)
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

    /// 倒计时闹钟在当前玩家面前居中（照网页版规格，四人统一大小）：
    /// 对家在徽章下方居中，左右家在徽章与出牌区之间，
    /// 自己在手牌上方正中；均不压徽章/手牌/按钮、不进灵动岛区域。
    private func clockPosition(w: CGFloat, h: CGFloat, handTop: CGFloat) -> CGPoint {
        switch vm.currentSeat {
        case 1: return CGPoint(x: 146, y: h * 0.35)
        case 2: return CGPoint(x: w / 2, y: 80)
        case 3: return CGPoint(x: w - 146, y: h * 0.35)
        default: return CGPoint(x: w / 2, y: handTop - 30)
        }
    }

    private var clockView: some View {
        let urgent = vm.countdown <= 5
        let size: CGFloat = 46 * scaleFactor
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color.white,
                                              Color(red: 0.94, green: 0.92, blue: 0.86)],
                                     startPoint: .top, endPoint: .bottom))
            Circle()
                .strokeBorder(urgent ? Color.red : Theme.goldDark,
                              lineWidth: max(2.5, 3.5 * scaleFactor))
            VStack(spacing: -2) {
                Image(systemName: "alarm.fill")
                    .font(.system(size: 11 * scaleFactor, weight: .bold))
                    .foregroundStyle(urgent ? Color.red : Theme.goldDark)
                Text("\(max(0, vm.countdown))")
                    .font(.system(size: 19 * scaleFactor, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(urgent ? Color.red : Theme.cardBlack)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: urgent ? Color.red.opacity(0.55) : .black.opacity(0.4),
                radius: 6, y: 2)
        .allowsHitTesting(false)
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
                    .offset(x: CGFloat(index) * step - (totalW - cardW) / 2)
            }
        }
        .frame(width: totalW, height: cardW * 1.42)
    }

    private var bombFxView: some View {
        Text(vm.bombFx)
            .font(.system(size: 54, weight: .black, design: .rounded))
            .foregroundStyle(Theme.goldGradient)
            .shadow(color: Color.orange.opacity(0.9), radius: 18)
            .shadow(color: .black.opacity(0.65), radius: 4, y: 3)
            .scaleEffect(bombScale)
            .opacity(bombOpacity)
            .allowsHitTesting(false)
    }

    // MARK: - 操作按钮

    private var canPass: Bool {
        guard vm.isPlayerTurn, !vm.trustee else { return false }
        guard let last = vm.lastPlay else { return false }
        return last.seat != 0
    }

    private func actionCluster(defaultPos: CGPoint,
                               minX: CGFloat, maxX: CGFloat,
                               minY: CGFloat, maxY: CGFloat) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.goldLight.opacity(0.85))
                .padding(.horizontal, 22)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.35), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.5), lineWidth: 1))
                .gesture(
                    DragGesture()
                        .onChanged { value in actionDrag = value.translation }
                        .onEnded { value in
                            // 存入前先钳制到安全区内，避免拖出屏幕后回不来
                            let targetX = defaultPos.x + CGFloat(actionOffsetX)
                                + value.translation.width
                            let targetY = defaultPos.y + CGFloat(actionOffsetY)
                                + value.translation.height
                            actionOffsetX = Double(min(max(targetX, minX), maxX)
                                                   - defaultPos.x)
                            actionOffsetY = Double(min(max(targetY, minY), maxY)
                                                   - defaultPos.y)
                            actionDrag = .zero
                        })
            HStack(spacing: 10) {
                actionButton("提示", prominent: false,
                             enabled: vm.isPlayerTurn && !vm.trustee) { vm.hint() }
                actionButton("不出", prominent: false, enabled: canPass) { vm.pass() }
                actionButton("出牌", prominent: true,
                             enabled: vm.isPlayerTurn && !vm.trustee
                                 && vm.canPlaySelected) { vm.playSelected() }
            }
        }
        .scaleEffect(scaleFactor)
    }

    private func actionButton(_ title: String, prominent: Bool, enabled: Bool,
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

    private var bottomControls: some View {
        HStack(spacing: 8) {
            Button {
                SoundManager.shared.click()
                vm.setTrustee(!vm.trustee)
            } label: {
                Text(vm.trustee ? "恢复" : "托管")
                    .font(.system(size: 14.5, weight: .bold))
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8)
            }
            .buttonStyle(NavyGoldButtonStyle(prominent: vm.trustee))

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

            // 花色按钮：一键选取该花色同花顺
            ForEach(0..<4, id: \.self) { suit in
                suitButton(suit: suit)
            }
        }
    }

    private func suitButton(suit: Int) -> some View {
        let symbols = ["♠", "♥", "♣", "♦"]
        let red = suit == 1 || suit == 3
        return Button {
            SoundManager.shared.click()
            vm.selectSuitFlush(suit: suit)
        } label: {
            Text(symbols[suit])
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(red ? Color(red: 1.0, green: 0.42, blue: 0.48)
                                     : Theme.cream)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(NavyGoldButtonStyle())
        .disabled(!vm.isPlayerTurn || vm.trustee)
        .opacity(vm.isPlayerTurn && !vm.trustee ? 1.0 : 0.55)
    }

    // MARK: - 玩家手牌

    private var myHand: [Card] {
        vm.hands.count > 0 ? vm.hands[0] : []
    }

    @ViewBuilder
    private func handArea(width: CGFloat, cardW: CGFloat, handH: CGFloat) -> some View {
        if vm.grouped {
            groupedHand(width: width, cardW: cardW, handH: handH)
        } else {
            normalHand(width: width, cardW: cardW, handH: handH)
        }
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
                         levelRank: vm.roundLevel)
                    .position(x: startX + CGFloat(index) * step + cardW / 2,
                              y: handH - 6 - cardW * 0.71 - (isSel ? 12 : 0))
                    .animation(.easeOut(duration: 0.14), value: isSel)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard n > 0, !vm.trustee else { return }
                    let x = value.location.x
                    guard x >= startX - 12,
                          x <= startX + CGFloat(n - 1) * step + cardW + 12 else {
                        return
                    }
                    let raw = step > 0 ? Int((x - startX) / step) : 0
                    let index = min(max(raw, 0), n - 1)
                    let card = hand[index]
                    if !dragVisited.contains(card.id) {
                        dragVisited.insert(card.id)
                        vm.toggleSelect(card)
                        SoundManager.shared.click()
                    }
                }
                .onEnded { _ in dragVisited.removeAll() })
    }

    /// 一键理分组显示（简化版）：按点数分列，同点数竖向叠放，
    /// 列底小标签标牌型（炸弹/三张/对子/单张/王）。点按切换选中。
    private func groupedHand(width: CGFloat, cardW: CGFloat, handH: CGFloat) -> some View {
        let groups = groupedColumns()
        let cols = max(groups.count, 1)
        let avail = width - 24
        // 堆叠偏移随最高列自适应：总堆叠高度封顶 30pt（牌面尺寸不变），
        // 炸弹列再高也不冲出牌桌、不压住上方徽章与按钮
        let maxRows = max(groups.map { $0.cards.count }.max() ?? 1, 1)
        let rowStep: CGFloat = maxRows > 1
            ? min(12, 30 / CGFloat(maxRows - 1)) : 0
        let step: CGFloat = cols > 1
            ? min(cardW * 0.92, (avail - cardW) / CGFloat(cols - 1))
            : 0
        let totalW = cardW + CGFloat(cols - 1) * step
        let startX = (width - totalW) / 2
        return ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { vm.clearSelection() }
            ForEach(Array(groups.enumerated()), id: \.offset) { colIndex, group in
                let cx = startX + CGFloat(colIndex) * step + cardW / 2
                ForEach(Array(group.cards.enumerated()), id: \.offset) { row, card in
                    let isSel = vm.selected.contains(card.id)
                    // 列底对齐、向上叠放，底部给标签留位
                    let baseY = handH - 20 - cardW * 0.71
                    let rowY = baseY - CGFloat(group.cards.count - 1 - row) * rowStep
                    CardView(card: card, width: cardW, selected: isSel,
                             levelRank: vm.roundLevel)
                        .position(x: cx, y: rowY - (isSel ? 6 : 0))
                        .onTapGesture {
                            guard !vm.trustee else { return }
                            vm.toggleSelect(card)
                            SoundManager.shared.click()
                        }
                }
                Text(group.label)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Theme.goldLight)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.45), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.5),
                                                    lineWidth: 0.8))
                    .position(x: cx, y: handH - 9)
            }
        }
    }

    private struct HandGroup {
        var cards: [Card]
        var label: String
    }

    private func groupedColumns() -> [HandGroup] {
        var order: [Int] = []
        var map: [Int: [Card]] = [:]
        for card in myHand {
            let key = card.joker != 0 ? 100 + card.joker : card.rank
            if map[key] == nil {
                order.append(key)
                map[key] = []
            }
            map[key]?.append(card)
        }
        return order.map { key in
            let cards = map[key] ?? []
            let label: String
            if key >= 100 {
                label = cards.count >= 2 ? "王炸" : "王"
            } else if cards.count >= 4 {
                label = "炸弹"
            } else if cards.count == 3 {
                label = "三张"
            } else if cards.count == 2 {
                label = "对子"
            } else {
                label = "单张"
            }
            return HandGroup(cards: cards, label: label)
        }
    }

    // MARK: - 阶段面板

    // MARK: - 发牌动画（v2.0.5，不可跳过，约 2.8 秒）
    //
    // 中央牌堆逐轮顺时针连发：每轮每家 2 张（共 14 轮 56 手），
    // 牌背带弧线/旋转/缩放飞向三家面前落摞；自己手牌正面逐张
    // 飞入底部抬高的一排，随后理牌滑入最终定位（与真实手牌
    // 坐标完全一致）；再浮现中央级牌提示与首出标记，播完由
    // 状态机自动衔接进贡/开打并启动倒计时。点按只防误触、
    // 不结束动画（Hayden 明确要求不可跳过）。
    // TimelineView 按真实时间插值，120Hz 下逐帧流畅。

    /// 首出标记位置：首出玩家出牌区居中。
    private func firstMarkPosition(seat: Int, w: CGFloat, h: CGFloat,
                                   handTop: CGFloat) -> CGPoint {
        switch seat {
        case 1: return CGPoint(x: w * 0.27, y: h * 0.38)
        case 2: return CGPoint(x: w / 2, y: h * 0.31)
        case 3: return CGPoint(x: w * 0.73, y: h * 0.38)
        default: return CGPoint(x: w / 2 + 16, y: handTop - 66)
        }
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

/// 发牌动画层（独立结构体，隔离 SwiftUI 类型检查负担）。
private struct DealOverlayView: View {
    @ObservedObject var vm: GameViewModel
    var hand: [Card]
    var w: CGFloat
    var h: CGFloat
    var cardW: CGFloat
    var handTop: CGFloat
    var handH: CGFloat

    private func clamp01(_ v: Double) -> Double { min(max(v, 0), 1) }
    private func easeOutCubic(_ v: Double) -> Double {
        let t = clamp01(v)
        return 1 - pow(1 - t, 3)
    }
    private func easeInOut(_ v: Double) -> Double {
        let t = clamp01(v)
        return t * t * (3 - 2 * t)
    }
    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat {
        a + (b - a) * CGFloat(t)
    }
    private func bezier(_ from: CGPoint, _ control: CGPoint,
                        _ to: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        let x = u * u * Double(from.x) + 2 * u * t * Double(control.x)
            + t * t * Double(to.x)
        let y = u * u * Double(from.y) + 2 * u * t * Double(control.y)
            + t * t * Double(to.y)
        return CGPoint(x: CGFloat(x), y: CGFloat(y))
    }

    /// 首出标记位置：首出玩家出牌区居中（与主牌桌一致）。
    private func firstMarkPosition(seat: Int, w: CGFloat, h: CGFloat,
                                   handTop: CGFloat) -> CGPoint {
        switch seat {
        case 1: return CGPoint(x: w * 0.27, y: h * 0.38)
        case 2: return CGPoint(x: w / 2, y: h * 0.31)
        case 3: return CGPoint(x: w * 0.73, y: h * 0.38)
        default: return CGPoint(x: w / 2 + 16, y: handTop - 66)
        }
    }

    /// 当前需要渲染的发牌手：已开始发出的；三家的牌落摞后
    /// 由牌摞接管显示、不再渲染飞行牌；自己的牌落入底排后保留。
    private func activeEmissions(elapsed: Double) -> [Int] {
        (0..<DealTiming.emissions).filter { emission in
            let start = DealTiming.startDelay
                + Double(emission) * DealTiming.emitInterval
            guard elapsed >= start else { return false }
            if emission % 4 == 0 { return true }
            return elapsed < start + DealTiming.flightDuration + 0.04
        }
    }

    private func deckPosition(w: CGFloat, h: CGFloat) -> CGPoint {
        CGPoint(x: w / 2, y: h * 0.40)
    }

    /// 三家落摞位置（各玩家面前，安全区内）。
    private func dealPilePosition(seat: Int, w: CGFloat, h: CGFloat,
                                  handTop: CGFloat) -> CGPoint {
        let sideX = min(172, w * 0.25)
        switch seat {
        case 1: return CGPoint(x: sideX, y: h * 0.38)
        case 2: return CGPoint(x: w / 2, y: max(116, h * 0.24))
        case 3: return CGPoint(x: w - sideX, y: h * 0.38)
        default: return CGPoint(x: w / 2, y: handTop - 66)
        }
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(vm.dealStartedAt))
            ZStack {
                Color.black.opacity(0.20).ignoresSafeArea()

                // 三家已落摞的牌背（随发牌逐摞长高）
                ForEach(1..<4, id: \.self) { seat in
                    dealPileView(seat: seat, elapsed: elapsed, w: w, h: h,
                                 handTop: handTop)
                }

                deckView(elapsed: elapsed, w: w, h: h)

                // 飞行中的牌 + 自己已落入底排的手牌。
                // 每帧先按时间窗过滤（整数运算），未开始/已落摞的
                // 不建视图，避免 120Hz 下全量重建 56 手牌视图。
                ForEach(activeEmissions(elapsed: elapsed), id: \.self) { emission in
                    dealFlightView(emission: emission, elapsed: elapsed,
                                   w: w, h: h, cardW: cardW,
                                   handTop: handTop, handH: handH)
                }

                if elapsed < DealTiming.settleStart {
                    Text("发牌中…")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.goldLight)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.45), in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            Theme.gold.opacity(0.55), lineWidth: 1))
                        .opacity(clamp01(elapsed / 0.25)
                                 * clamp01((DealTiming.settleStart - elapsed) / 0.25))
                        .position(x: w / 2, y: h * 0.40 + 64)
                        .allowsHitTesting(false)
                }

                if elapsed >= DealTiming.levelStart {
                    levelPromptView(elapsed: elapsed)
                        .position(x: w / 2, y: h * 0.42)
                }

                if elapsed >= DealTiming.firstMarkStart, vm.firstMarkSeat >= 0 {
                    FirstMarkView()
                        .scaleEffect(CGFloat(0.6 + 0.4 * easeOutCubic(
                            (elapsed - DealTiming.firstMarkStart) / 0.24)))
                        .opacity(easeOutCubic(
                            (elapsed - DealTiming.firstMarkStart) / 0.24))
                        .position(firstMarkPosition(seat: vm.firstMarkSeat,
                                                    w: w, h: h,
                                                    handTop: handTop))
                }
            }
            .contentShape(Rectangle())
            // 发牌不可跳过：吞掉点按防误触，不结束动画
            .onTapGesture { }
        }
    }

    /// 中央牌堆：三层牌背叠放 + 金色呼吸光圈，连发中渐缩、理牌时淡出。
    @ViewBuilder
    private func deckView(elapsed: Double, w: CGFloat, h: CGFloat) -> some View {
        let appear = easeOutCubic(elapsed / 0.18)
        let fade = 1 - clamp01((elapsed - DealTiming.settleStart)
                               / (DealTiming.settleEnd - DealTiming.settleStart))
        if fade > 0.01 {
            let center = deckPosition(w: w, h: h)
            let shrink = 1 - 0.14 * clamp01(elapsed / DealTiming.settleStart)
            ZStack {
                Circle()
                    .strokeBorder(Theme.gold.opacity(0.45), lineWidth: 2)
                    .frame(width: 92, height: 92)
                    .scaleEffect(CGFloat(1 + 0.07 * sin(elapsed * 6)))
                    .opacity(0.75)
                ForEach(0..<3, id: \.self) { i in
                    CardBackView(width: 46, flat: true).equatable()
                        .rotationEffect(.degrees(Double(i - 1) * 5))
                        .offset(x: CGFloat(i - 1) * 3, y: CGFloat(1 - i) * 3)
                }
            }
            .scaleEffect(CGFloat((0.7 + 0.3 * appear) * shrink))
            .opacity(appear * fade)
            .position(center)
            .allowsHitTesting(false)
        }
    }

    /// 三家面前已落摞牌背：左/右横排扇形，对家竖列，随张数长高。
    @ViewBuilder
    private func dealPileView(seat: Int, elapsed: Double, w: CGFloat,
                              h: CGFloat, handTop: CGFloat) -> some View {
        let landed = dealLandedCount(seat: seat, elapsed: elapsed)
        if landed > 0 {
            let backs = min(8, (landed + 3) / 4)
            let center = dealPilePosition(seat: seat, w: w, h: h,
                                          handTop: handTop)
            ZStack {
                ForEach(0..<backs, id: \.self) { i in
                    let offset = CGFloat(i) - CGFloat(backs - 1) / 2
                    CardBackView(width: 36, flat: true).equatable()
                        .rotationEffect(.degrees(seat == 1 ? -90
                                                 : (seat == 3 ? 90 : 0)))
                        .offset(x: seat == 2 ? offset * 2 : offset * 10,
                                y: seat == 2 ? offset * 9 : offset * 1.5)
                }
            }
            .position(center)
            .allowsHitTesting(false)
        }
    }

    private func dealLandedCount(seat: Int, elapsed: Double) -> Int {
        var count = 0
        for flightIndex in 0..<14 {
            let emission = flightIndex * 4 + seat
            let landAt = DealTiming.startDelay
                + Double(emission) * DealTiming.emitInterval
                + DealTiming.flightDuration + 0.03
            if elapsed >= landAt {
                count += flightIndex < 13 ? 2 : 1
            }
        }
        return min(27, count)
    }

    @ViewBuilder
    private func dealFlightView(emission: Int, elapsed: Double,
                                w: CGFloat, h: CGFloat, cardW: CGFloat,
                                handTop: CGFloat, handH: CGFloat) -> some View {
        let seat = emission % 4
        let flightIndex = emission / 4
        if seat == 0 {
            // 自己手牌：正面逐张飞入底排（排序后的顺序）
            let indices = [flightIndex * 2, flightIndex * 2 + 1]
                .filter { $0 < hand.count }
            ForEach(indices, id: \.self) { index in
                ownDealCardView(index: index, emission: emission,
                                pairOffset: index - flightIndex * 2,
                                elapsed: elapsed, w: w, h: h, cardW: cardW,
                                handTop: handTop, handH: handH)
                    .zIndex(Double(index))
            }
        } else {
            // 三家：牌背成对飞出，落入面前牌摞后由牌摞接管显示
            let pairCount = flightIndex < 13 ? 2 : 1
            ForEach(0..<pairCount, id: \.self) { i in
                otherDealCardView(seat: seat, emission: emission,
                                  pairOffset: i, elapsed: elapsed,
                                  w: w, h: h, handTop: handTop)
                    .zIndex(Double(emission))
            }
        }
    }

    /// 自己一张手牌的飞行 → 落入抬高底排 → 理牌滑入最终定位。
    @ViewBuilder
    private func ownDealCardView(index: Int, emission: Int, pairOffset: Int,
                                 elapsed: Double, w: CGFloat, h: CGFloat,
                                 cardW: CGFloat, handTop: CGFloat,
                                 handH: CGFloat) -> some View {
        let start = DealTiming.startDelay
            + Double(emission) * DealTiming.emitInterval
            + Double(pairOffset) * 0.035
        let p = clamp01((elapsed - start) / DealTiming.flightDuration)
        if p > 0 {
            let layout = ownCardLayout(index: index, p: p, elapsed: elapsed,
                                       w: w, h: h, cardW: cardW,
                                       handTop: handTop, handH: handH)
            CardView(card: hand[index], width: cardW, selected: false,
                     levelRank: vm.roundLevel, flat: true)
                .equatable()
                .rotationEffect(.degrees(layout.rotation))
                .scaleEffect(layout.scale)
                .position(layout.pos)
                .allowsHitTesting(false)
        }
    }

    /// 自己手牌在发牌中的位置/转角/缩放（纯计算，非 ViewBuilder）。
    private func ownCardLayout(index: Int, p: Double, elapsed: Double,
                               w: CGFloat, h: CGFloat, cardW: CGFloat,
                               handTop: CGFloat, handH: CGFloat)
        -> (pos: CGPoint, rotation: Double, scale: CGFloat) {
        let finalPos = ownCardFinalPosition(index: index, w: w,
                                            cardW: cardW,
                                            handTop: handTop, handH: handH)
        // 落入时先在抬高、微倾、略放大的一排，理牌时滑入定位
        let raisedPos = CGPoint(
            x: w / 2 + (finalPos.x - w / 2) * 0.97,
            y: finalPos.y - 28)
        let settle = easeInOut((elapsed - DealTiming.settleStart)
                               / (DealTiming.settleEnd - DealTiming.settleStart))
        let tilt = Double((index % 5) - 2) * 2.2
        if p < 1 {
            let e = easeOutCubic(p)
            let deck = deckPosition(w: w, h: h)
            let control = CGPoint(
                x: (deck.x + raisedPos.x) / 2
                    + CGFloat((index % 3) - 1) * 26,
                y: min(deck.y, raisedPos.y) - 46)
            return (pos: bezier(deck, control, raisedPos, e),
                    rotation: Double(lerp(-16, CGFloat(tilt), e)),
                    scale: lerp(0.78, 1.07, e)
                        + CGFloat(sin(p * Double.pi)) * 0.10)
        }
        return (pos: CGPoint(x: lerp(raisedPos.x, finalPos.x, settle),
                             y: lerp(raisedPos.y, finalPos.y, settle)),
                rotation: tilt * (1 - settle),
                scale: lerp(1.07, 1.0, settle))
    }

    /// 与 normalHand 完全一致的最终落点，保证播完无缝衔接真实手牌。
    private func ownCardFinalPosition(index: Int, w: CGFloat, cardW: CGFloat,
                                      handTop: CGFloat,
                                      handH: CGFloat) -> CGPoint {
        let n = max(hand.count, 1)
        let avail = w - 24
        let step: CGFloat = n > 1
            ? min(cardW * 0.64, (avail - cardW) / CGFloat(n - 1))
            : 0
        let totalW = cardW + CGFloat(max(0, n - 1)) * step
        let startX = (w - totalW) / 2
        return CGPoint(x: startX + CGFloat(index) * step + cardW / 2,
                       y: handTop + handH - 6 - cardW * 0.71)
    }

    /// 三家一张牌背的飞行：弧线 + 旋转到落摞朝向 + 缩放。
    @ViewBuilder
    private func otherDealCardView(seat: Int, emission: Int, pairOffset: Int,
                                   elapsed: Double, w: CGFloat, h: CGFloat,
                                   handTop: CGFloat) -> some View {
        let start = DealTiming.startDelay
            + Double(emission) * DealTiming.emitInterval
            + Double(pairOffset) * 0.03
        let p = clamp01((elapsed - start) / DealTiming.flightDuration)
        if p > 0 && p < 1 {
            let e = easeOutCubic(p)
            let deck = deckPosition(w: w, h: h)
            let pile = dealPilePosition(seat: seat, w: w, h: h,
                                        handTop: handTop)
            let fan = CGFloat((emission / 4) % 5 - 2) * 5
            let target = CGPoint(x: pile.x + (seat == 2 ? fan * 0.4 : fan),
                                 y: pile.y + (seat == 2 ? fan : fan * 0.15))
            let control = CGPoint(x: (deck.x + target.x) / 2,
                                  y: min(deck.y, target.y) - 52)
            let endRotation: CGFloat = seat == 1 ? -90 : (seat == 3 ? 90 : 0)
            CardBackView(width: 36, flat: true)
                .equatable()
                .rotationEffect(.degrees(Double(lerp(-18, endRotation, e))))
                .scaleEffect(lerp(0.80, 1.0, e)
                             + CGFloat(sin(p * Double.pi)) * 0.12)
                .position(bezier(deck, control, target, e))
                .allowsHitTesting(false)
        }
    }

    /// 中央级牌提示：白牌大红字级牌 + 「本局打 X · 逢人配 ♥X」，
    /// 弹性浮现、停留、淡出后由首出标记接棒。
    private func levelPromptView(elapsed: Double) -> some View {
        let pop = easeOutCubic((elapsed - DealTiming.levelStart) / 0.24)
        let fadeOut = 1 - clamp01((elapsed - 2.60)
                                  / (DealTiming.total - 2.60))
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(
                        colors: [Color.white,
                                 Color(red: 0.96, green: 0.94, blue: 0.88)],
                        startPoint: .top, endPoint: .bottom))
                VStack(spacing: 0) {
                    Text(vm.levelRankText)
                        .font(.system(size: 40, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.cardRed)
                    Text("♥")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Theme.cardRed)
                }
                Text("级牌")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(LinearGradient(
                        colors: [Color(red: 1.0, green: 0.55, blue: 0.10),
                                 Color(red: 0.92, green: 0.35, blue: 0.05)],
                        startPoint: .top, endPoint: .bottom), in: Capsule())
                    .offset(x: 26, y: -34)
            }
            .frame(width: 62, height: 88)
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Theme.gold, lineWidth: 1.6))
            .shadow(color: .black.opacity(0.45), radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text("本局打 \(vm.levelRankText)")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.goldGradient)
                Text("逢人配 ♥\(vm.levelRankText)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.cream)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(Theme.navy.opacity(0.92),
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18)
            .strokeBorder(Theme.goldBorder, lineWidth: 1.6))
        .shadow(color: .black.opacity(0.55), radius: 16, y: 8)
        .scaleEffect(CGFloat(0.72 + 0.28 * pop))
        .opacity(pop * fadeOut)
        .allowsHitTesting(false)
    }
}

/// 首出标记：金色发光胶囊，首手出/不出后消失。
struct FirstMarkView: View {
    var body: some View {
        Text("首 出")
            .font(.system(size: 16, weight: .black, design: .rounded))
            .foregroundStyle(Color(red: 0.48, green: 0.24, blue: 0.0))
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(LinearGradient(
                colors: [Color(red: 1.0, green: 0.88, blue: 0.40),
                         Color(red: 0.96, green: 0.65, blue: 0.10)],
                startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay(Capsule().strokeBorder(
                Color(red: 1.0, green: 0.95, blue: 0.75), lineWidth: 2))
            .shadow(color: Theme.gold.opacity(0.9), radius: 12)
            .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            .allowsHitTesting(false)
    }
}
