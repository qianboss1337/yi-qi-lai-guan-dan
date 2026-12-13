package com.qianboss1337.yiqilaiguandan

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.input.pointer.changedToDown
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.*
import kotlin.random.Random

@Composable
fun TableScreen(game: Game, lanState: LanUiState) {
    game.tick.let { }
    var showRules by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }
    var transparent by remember { mutableStateOf(false) }
    BackHandler(enabled = !showRules && !showSettings) { game.goHome() }
    BackHandler(enabled = showRules || showSettings) {
        showRules = false; showSettings = false
    }
    val watchPartner = game.finished.contains(0) && !game.finished.contains(2) &&
        game.phase == Phase.PLAYING
    val handAlpha = if (transparent) 0.42f else 1f // 托管/无牌可管改单张牌变暗，不再整手透明
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val w = maxWidth.value; val h = maxHeight.value
        val u = min(w / 874f, h / 402f).coerceIn(0.72f, 1.35f)
        // 背景
        val bg = bgAsset(game.settings.tableBg)
        if (bg != null) {
            val img = assetImage(bg)
            if (img != null) Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else Box(Modifier.fillMaxSize().background(Theme.tableGradient))
        } else Box(Modifier.fillMaxSize().background(Theme.tableGradient))
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.14f)))

        // 空白手势层：按下即透明、松开恢复；短点取消/过牌
        BlankGestureLayer(game, onTransparent = { transparent = it })
        // 顶层触摸观察（不消费）：任意空白按下瞬间透明，绕开
        // 上层展示控件/按钮对手势的拦截延迟；按钮/操作组/
        // 手牌牌面/底栏区域除外，短点动作仍走空白手势层。
        Box(Modifier.fillMaxSize().pointerInput(w, h) {
            awaitPointerEventScope {
                var activeId: PointerId? = null
                while (true) {
                    val ev = awaitPointerEvent(PointerEventPass.Initial)
                    for (ch in ev.changes) {
                        val x = ch.position.x / density; val y = ch.position.y / density
                        val excluded = (x > w - 340f && y < 64f) ||
                            y > h - 52f ||
                            (y > h - 230f && y < h - 140f && x > w / 2 - 240f && x < w / 2 + 240f) ||
                            y > h - 140f
                        if (ch.changedToDown() && activeId == null && !excluded) {
                            activeId = ch.id; transparent = true
                        } else if (ch.id == activeId && !ch.pressed) {
                            activeId = null; transparent = false
                        }
                    }
                }
            }
        })

        // 左上：状态栏 + 级牌框 + 播报
        Column(Modifier.align(Alignment.TopStart).padding(start = 10.dp, top = 6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                StatusBarPill()
                if (game.settings.fps == 1) FpsLabel()
            }
            Spacer(Modifier.height(6.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(
                    Modifier.background(Brush.verticalGradient(listOf(Theme.navyLight, Theme.navy)), RoundedCornerShape(10.dp))
                        .border(1.4.dp, Theme.goldBorder, RoundedCornerShape(10.dp))
                        .padding(horizontal = 12.dp, vertical = 6.dp)
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("我方 ${game.rankText(listOf(2,3,4,5,6,7,8,9,10,11,12,13,14)[game.teamLevelIdx[0]])} · 对方 ${game.rankText(listOf(2,3,4,5,6,7,8,9,10,11,12,13,14)[game.teamLevelIdx[1]])}",
                            color = Theme.cream, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        Text(game.levelText, color = Theme.goldLight, fontSize = 17.sp, fontWeight = FontWeight.Black)
                    }
                }
                if (game.message.isNotEmpty()) {
                    Box(
                        Modifier.widthIn(max = (w * 0.34f).dp)
                            .background(Color(0.03f, 0.10f, 0.22f, 0.88f), RoundedCornerShape(10.dp))
                            .border(1.2.dp, Theme.goldBorder, RoundedCornerShape(10.dp))
                            .padding(horizontal = 12.dp, vertical = 7.dp)
                    ) {
                        Text(game.message, color = Theme.cream, fontSize = 13.5.sp, fontWeight = FontWeight.Medium, maxLines = 2)
                    }
                }
            }
            if (game.tributeNote.isNotEmpty() && game.phase == Phase.TRIBUTE) {
                Spacer(Modifier.height(6.dp))
                Text(game.tributeNote, color = Theme.goldLight, fontSize = 14.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(8.dp)).padding(horizontal = 10.dp, vertical = 5.dp))
            }
        }

        // 右上按钮排
        Row(Modifier.align(Alignment.TopEnd).padding(end = 12.dp, top = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            GoldButton("规则", fontSize = 14f) { showRules = true }
            GoldButton("设置", fontSize = 14f) { showSettings = true }
            GoldButton("首页", fontSize = 14f) { game.goHome() }
            GoldButton("重开", fontSize = 14f) { game.restartRound() }
        }

        // 座位徽章 + 出牌区
        SeatBadge(game, 2, Modifier.align(Alignment.TopCenter).padding(top = 8.dp), u, transparent)
        SeatBadge(game, 1, Modifier.align(Alignment.CenterStart).padding(start = 10.dp), u, transparent)
        SeatBadge(game, 3, Modifier.align(Alignment.CenterEnd).padding(end = 10.dp), u, transparent)

        PlayedArea(game, 2, Modifier.align(Alignment.TopCenter).padding(top = (92 * u).dp), u)
        PlayedArea(game, 1, Modifier.align(Alignment.CenterStart).padding(start = (128 * u).dp), u)
        PlayedArea(game, 3, Modifier.align(Alignment.CenterEnd).padding(end = (128 * u).dp), u)
        PlayedArea(game, 0, Modifier.align(Alignment.BottomCenter).padding(bottom = (196 * u).dp), u)

        // 首出标记
        if (game.firstMarkSeat >= 0 && (game.phase == Phase.DEALING || game.phase == Phase.PLAYING)) {
            val pulse by rememberInfiniteTransition(label = "fm").animateFloat(0.92f, 1.1f,
                infiniteRepeatable(tween(650), RepeatMode.Reverse), label = "fm2")
            Box(
                Modifier.align(Alignment.CenterEnd).padding(end = (150 * u).dp)
                    .scale(pulse)
                    .background(Theme.goldGradient, RoundedCornerShape(50))
                    .border(1.4.dp, Theme.goldLight, RoundedCornerShape(50))
                    .padding(horizontal = 14.dp, vertical = 6.dp)
            ) {
                Text("首出 ${when (game.firstMarkSeat) { 0 -> "▼"; 1 -> "◀"; 2 -> "▲"; else -> "▶" }} ${game.names[game.firstMarkSeat]}",
                    color = Color(0.25f, 0.15f, 0f), fontSize = 15.sp, fontWeight = FontWeight.Black)
            }
        }

        // 发牌动画层
        if (game.phase == Phase.DEALING) DealLayer(game, w, h, u)

        // 牌型特效
        game.fx?.let { FxLayer(it) }

        // 操作组：己方回合固定居中（不出-倒计时-提示-出牌）
        if (game.isPlayerTurn && game.phase == Phase.PLAYING && !game.trustee && !transparent) {
            val scaleBtn = game.settings.scale / 100f
            Row(
                Modifier.align(Alignment.BottomCenter).padding(bottom = (168 * u).dp).scale(scaleBtn),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                GoldButton("不出", fontSize = 18f, modifier = Modifier.width(104.dp)) { game.pass() }
                CountdownRing(game.countdown, 48f)
                GoldButton("提示", fontSize = 18f, modifier = Modifier.width(104.dp)) { game.hint() }
                GoldButton("出牌", prominent = true, fontSize = 18f, modifier = Modifier.width(118.dp),
                    enabled = game.canPlaySelected) { game.playSelected() }
            }
        } else if (game.phase == Phase.PLAYING && game.currentSeat != 0) {
            // AI 倒计时贴头像旁由 SeatBadge 内显示
        }

        // 无牌可管 / 托管 / 对家牌 金字叠牌面
        val goldText = when {
            watchPartner -> "对家的牌"
            game.noBeat && !game.trustee -> "当前没有大过上家的牌\n（点击空白处过牌）"
            game.trustee && game.phase == Phase.PLAYING -> "取消托管"
            else -> null
        }

        // 手牌
        HandArea(game, w, h, u, handAlpha)
        if (goldText != null) {
            // 只留金色大字叠牌面，不带底框：clickable 关 indication
            // （默认水波纹/焦点框即托管时那圈深色圆角橙边框），
            // 阴影改字形阴影而非 Text 矩形 shadow，与无牌可管一致
            Box(Modifier.align(Alignment.BottomCenter).padding(bottom = (58 * u).dp)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    enabled = game.trustee && !watchPartner
                ) { game.toggleTrustee(false) },
                contentAlignment = Alignment.Center) {
                Text(goldText, color = Theme.goldLight, fontSize = 30.sp, fontWeight = FontWeight.Black,
                    textAlign = TextAlign.Center, lineHeight = 38.sp,
                    style = TextStyle(shadow = Shadow(Color.Black.copy(alpha = 0.85f), Offset(0f, 3f), 8f)))
            }
        }
        if (game.noBeat && !game.trustee && !transparent) {
            Row(Modifier.align(Alignment.Center), horizontalArrangement = Arrangement.spacedBy(18.dp),
                verticalAlignment = Alignment.CenterVertically) {
                CountdownRing(game.countdown, 52f)
                GoldButton("不出", prominent = true, fontSize = 19f, modifier = Modifier.width(120.dp)) { game.noBeatPassNow() }
            }
        }

        // 底部栏：己方头像 + 花色 + 托管/理牌
        BottomBar(game, u)

        // 结算面板最高层
        if (game.phase == Phase.SETTLEMENT) SettlementPanel(game)
        if (showRules) RulesPanel { showRules = false }
        if (showSettings) SettingsPanel(game) { showSettings = false }
    }
}

@Composable
fun BlankGestureLayer(game: Game, onTransparent: (Boolean) -> Unit) {
    // 空白手势层（v1.0.1 最重要修复）：只处理未被上层控件消费的
    // 事件并消费之。此前不看 isConsumed 也不消费，点手牌/提示/
    // 花色按钮选中后随即被这里 clearSelection 清掉，无牌可管时
    // 点按钮还会误过牌。Main pass 下上层控件先收到并消费，
    // 这里看到 consumed 就整段忽略。
    Box(Modifier.fillMaxSize().pointerInput(game.phase, game.noBeat, game.trustee) {
        awaitPointerEventScope {
            while (true) {
                val downEvent = awaitPointerEvent()
                val down = downEvent.changes.firstOrNull { it.changedToDown() } ?: continue
                if (down.isConsumed) continue // 点在手牌/按钮上，不是空白
                down.consume()
                // 按下即透明（无长按延迟），松开/取消恢复
                onTransparent(true)
                val downId = down.id
                val downTime = System.currentTimeMillis()
                var moved = 0f; var up = false; var cancelled = false
                try {
                    while (!up) {
                        val ev = awaitPointerEvent()
                        val ch = ev.changes.firstOrNull { it.id == downId }
                        if (ch == null) { cancelled = true; break }
                        if (ch.isConsumed) { cancelled = true; break }
                        ch.consume()
                        moved += ch.positionChange().getDistance()
                        if (!ch.pressed) up = true
                    }
                } finally {
                    // 松开、取消或手势层重启都恢复，避免透明卡住
                    onTransparent(false)
                }
                // 短点（≤250ms 且几乎没移动）才取消选中/过牌，
                // 按住看牌后松开不误触发，与改即时透明前一致
                if (!cancelled && moved < 24f &&
                    System.currentTimeMillis() - downTime <= 250
                ) {
                    if (game.noBeat && !game.trustee) game.noBeatPassNow()
                    else if (game.selected.isNotEmpty()) game.clearSelection()
                }
            }
        }
    })
}

@Composable
fun SeatBadge(game: Game, seat: Int, modifier: Modifier, u: Float, transparent: Boolean) {
    val count = if (game.phase == Phase.DEALING) game.dealCounts[seat] else game.hands[seat].size
    val rank = game.finished.indexOf(seat).let { if (it >= 0) it + 1 else 0 }
    val isCurrent = game.phase == Phase.PLAYING && game.currentSeat == seat
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        if (rank > 0) { RankBadge(rank); Spacer(Modifier.height(3.dp)) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Box(contentAlignment = Alignment.BottomEnd) {
                AvatarView(game.avatars[seat], 54f * u,
                    Modifier.then(if (isCurrent) Modifier.border(2.6.dp, Theme.gold, androidx.compose.foundation.shape.CircleShape) else Modifier))
                if (count in 1..10 && game.phase == Phase.PLAYING) AlarmDot(Modifier.offset(x = 4.dp, y = 4.dp))
            }
            Column {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(game.names[seat], color = Theme.cream, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                        modifier = Modifier.background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(7.dp)).padding(horizontal = 8.dp, vertical = 2.dp))
                    if (game.aiThinkingSeat == seat) ThinkingDots()
                }
                Spacer(Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    CardBack(17f * u)
                    Text("× $count", color = Theme.goldLight, fontSize = 14.sp, fontWeight = FontWeight.Bold,
                        modifier = Modifier.background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(7.dp)).padding(horizontal = 7.dp, vertical = 2.dp))
                    if (game.netTrusteeSeats.contains(seat)) Text("托管中", color = Theme.gold, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
            }
            if (isCurrent && !transparent) CountdownRing(game.countdown, 42f * u)
        }
        game.bubble[seat]?.let { text ->
            Spacer(Modifier.height(5.dp))
            Text(text, color = Color(0.25f, 0.15f, 0f), fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                modifier = Modifier.background(Theme.cream, RoundedCornerShape(12.dp))
                    .border(1.dp, Theme.goldDark, RoundedCornerShape(12.dp))
                    .padding(horizontal = 11.dp, vertical = 5.dp))
        }
    }
}

@Composable
fun AlarmDot(modifier: Modifier = Modifier) {
    val a by rememberInfiniteTransition(label = "alarm").animateFloat(1f, 0.25f,
        infiniteRepeatable(tween(420), RepeatMode.Reverse), label = "alarm2")
    Box(modifier.size(15.dp).alpha(a).background(Color(0.92f, 0.2f, 0.14f), CircleShape)
        .border(1.6.dp, Color.White, CircleShape), contentAlignment = Alignment.Center) {
        Text("!", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Black)
    }
}

@Composable
fun ThinkingDots() {
    var t by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { while (true) { delay(320); t = (t + 1) % 3 } }
    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        for (i in 0..2) Box(Modifier.size(6.dp).alpha(if (i == t) 1f else 0.3f)
            .background(Theme.goldLight, CircleShape))
    }
}

@Composable
fun PlayedArea(game: Game, seat: Int, modifier: Modifier, u: Float) {
    val rec = game.tablePlays[seat] ?: return
    Box(modifier, contentAlignment = Alignment.Center) {
        if (rec.cards.isEmpty()) {
            Text("不出", color = Theme.cream.copy(alpha = 0.92f), fontSize = 24.sp, fontWeight = FontWeight.Black,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.38f), RoundedCornerShape(10.dp))
                    .padding(horizontal = 16.dp, vertical = 7.dp))
        } else {
            val cw = 46f * u
            val step = min(cw * 0.62f, (300f * u) / max(1, rec.cards.size))
            Box(Modifier.width((cw + step * (rec.cards.size - 1)).dp).height((cw * 1.42f).dp)) {
                rec.cards.forEachIndexed { i, c ->
                    CardView(c, cw, levelRank = game.roundLevel,
                        modifier = Modifier.offset(x = (step * i).dp))
                }
            }
        }
    }
}

@Composable
fun HandArea(game: Game, w: Float, h: Float, u: Float, alpha: Float) {
    // 发牌/进贡期隐藏手牌（v1.0.1：此前发牌动画下手牌已可见）
    if (game.phase == Phase.DEALING || game.phase == Phase.TRIBUTE) return
    // 自己出完后显示对家牌：先判 watchPartner 再判空（v1.0.1，
    // 此前自己手牌为空直接 return，对家牌永远显示不出来）
    val watchPartner = game.finished.contains(0) && !game.finished.contains(2) &&
        game.phase == Phase.PLAYING
    val display = if (watchPartner) game.hands[2] else game.hands[0]
    if (display.isEmpty()) return
    // 托管中/看对家牌时手牌手势只消费不操作，防误取消托管/误过牌
    val inert = watchPartner || game.trustee
    val cardW = 58f * u * (game.settings.scale / 100f).coerceIn(0.9f, 1.1f)
    val density = LocalDensity.current
    Box(
        Modifier.fillMaxWidth().height((150 * u).dp)
            .offset(y = (h - 150 * u - 46 * u).dp)
            .alpha(alpha),
        contentAlignment = Alignment.BottomCenter
    ) {
        if (game.grouped && !watchPartner && game.groupedGroups.isNotEmpty()) {
            // 理牌列式：列紧贴居中，叠放步距自适应，竖排标签贴底牌左下。
            // 短按整组选、整组已选单点只留一张、长按选单张、
            // 横向滑动跨列整组选/取消（v1.0.1，与 iOS 一致）。
            val groups = game.groupedGroups
            val colW = cardW + 3f
            val totalW = colW * groups.size
            val startX = (w - totalW) / 2f
            groups.forEachIndexed { gi, group ->
                val maxStack = 118f * u
                val stepY = if (group.size <= 1) 0f else min(cardW * 0.42f, (maxStack - cardW * 1.42f).coerceAtLeast(0f) / (group.size - 1))
                group.forEachIndexed { ci, card ->
                    val sel = game.selected.contains(card.id)
                    Box(Modifier.offset(
                        x = (startX + gi * colW - w / 2 + cardW / 2).dp,
                        y = (-(group.size - 1 - ci) * stepY - if (sel) 16f else 0f).dp
                    ).pointerInput(card.id, group.map { it.id }, gi, inert) {
                        awaitPointerEventScope {
                            while (true) {
                                val down = awaitPointerEvent().changes
                                    .firstOrNull { it.changedToDown() } ?: continue
                                if (down.isConsumed) continue
                                down.consume()
                                val downId = down.id
                                val downTime = System.currentTimeMillis()
                                val gids = group.map { it.id }.toSet()
                                val selectMode = !game.selected.containsAll(gids)
                                var dragX = 0f; var moved = 0f
                                var sliding = false; var longPressed = false
                                var lastCol = gi; var up = false
                                while (!up) {
                                    val ev = withTimeoutOrNull(if (longPressed || sliding) 1000L else 400L) {
                                        awaitPointerEvent()
                                    }
                                    if (ev == null) {
                                        if (!longPressed && !sliding && moved < 24f &&
                                            System.currentTimeMillis() - downTime >= 400
                                        ) {
                                            longPressed = true
                                            if (!inert) game.toggleSelect(card)
                                        }
                                        continue
                                    }
                                    val ch = ev.changes.firstOrNull { it.id == downId } ?: break
                                    ch.consume()
                                    val pc = ch.positionChange()
                                    dragX += pc.x; moved += pc.getDistance()
                                    if (!longPressed && !inert) {
                                        val colDelta = (dragX / density.density / colW).roundToInt()
                                        val targetCol = (gi + colDelta).coerceIn(0, groups.size - 1)
                                        if (targetCol != lastCol || (abs(dragX) / density.density > colW * 0.45f && !sliding)) {
                                            sliding = true
                                            val range = if (targetCol >= gi) gi..targetCol else targetCol..gi
                                            game.slideSelectGroups(range.map { groups[it] }, selectMode)
                                            lastCol = targetCol
                                        }
                                    }
                                    if (!ch.pressed) up = true
                                }
                                if (!inert && !longPressed && !sliding && moved < 24f) {
                                    when {
                                        // 整组已选：单点只留这一张
                                        group.size > 1 && game.selected.containsAll(gids) ->
                                            game.selectOnlyInGroup(group, card)
                                        // 短按整组选（部分已选则补齐整组）
                                        else -> game.toggleSelectGroup(group)
                                    }
                                }
                            }
                        }
                    }) {
                        CardView(card, cardW, sel, game.roundLevel, dimmed = game.trustee || game.noBeat || watchPartner)
                    }
                }
                groupLabel(group, game.roundLevel)?.let { (label, color) ->
                    Box(Modifier.offset(
                        x = (startX + gi * colW - w / 2 + 9f).dp, y = (-4f).dp)
                        .background(color, RoundedCornerShape(4.dp))
                        .padding(horizontal = 3.dp, vertical = 4.dp)) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            label.forEach { ch -> Text("$ch", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Black, lineHeight = 11.sp) }
                        }
                    }
                }
            }
        } else {
            val n = display.size
            val step = min(cardW * 0.58f, (w * 0.86f - cardW) / max(1, n - 1))
            val totalW = cardW + step * (n - 1)
            Box(
                Modifier.width(totalW.dp).height((cardW * 1.42f + 20f).dp)
                    .pointerInput(display.map { it.id }, inert) {
                        awaitPointerEventScope {
                            while (true) {
                                val down = awaitPointerEvent().changes
                                    .firstOrNull { it.changedToDown() } ?: continue
                                if (down.isConsumed) continue
                                // 须点在牌面上：牌上方空白不消费，交给空白层取消选中
                                val downXD = down.position.x / density.density
                                // 牌上方空白不消费（v1.0.2）：交给空白层
                                // 即时透明，此前整块消费导致该区域延迟/无反应
                                if (downXD < 0f || downXD > totalW ||
                                    down.position.y / density.density < 14f) continue
                                down.consume()
                                fun idxAt(x: Float): Int {
                                    val lx = x / density.density
                                    return ((lx - cardW * 0.5f) / step).roundToInt().coerceIn(0, n - 1)
                                }
                                val startIdx = idxAt(down.position.x)
                                val startCard = display[startIdx]
                                val selectMode = !game.selected.contains(startCard.id)
                                var lastIdx = startIdx
                                var movedDist = 0f
                                var up = false
                                while (!up) {
                                    val ev = awaitPointerEvent()
                                    val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                                    ch.consume()
                                    movedDist += ch.positionChange().getDistance()
                                    if (!inert) {
                                        val idx = idxAt(ch.position.x)
                                        if (idx != lastIdx) {
                                            val range = if (idx > lastIdx) lastIdx..idx else idx..lastIdx
                                            game.slideSelect(range.map { display[it] }, selectMode)
                                            lastIdx = idx
                                        }
                                    }
                                    if (!ch.pressed) up = true
                                }
                                if (!inert && movedDist < 24f) {
                                    // 短按/长按都切换单张（长按约 0.4 秒口径一致）
                                    game.toggleSelect(startCard)
                                }
                            }
                        }
                    }
            ) {
                display.forEachIndexed { i, card ->
                    val sel = !watchPartner && game.selected.contains(card.id)
                    Box(Modifier.offset(x = (step * i).dp, y = (if (sel) 0f else 16f).dp)) {
                        CardView(card, cardW, sel, game.roundLevel, dimmed = game.trustee || game.noBeat || watchPartner)
                    }
                }
            }
        }
    }
}

fun groupLabel(group: List<Card>, level: Int): Pair<String, Color>? {
    val info = Rules.analyze(group, level) ?: return null
    return when (info.type) {
        ComboType.jokerBomb -> "天王炸" to Color(0.72f, 0.12f, 0.10f)
        ComboType.bomb -> "${mapOf(4 to "四", 5 to "五", 6 to "六", 7 to "七", 8 to "八", 9 to "九", 10 to "十")[group.size] ?: group.size}炸" to Color(0.85f, 0.16f, 0.14f)
        ComboType.sflush -> "同花顺" to Color(0.85f, 0.58f, 0.05f)
        ComboType.straight -> "顺子" to Color(0.16f, 0.62f, 0.30f)
        ComboType.trioSeq -> "钢板" to Color(0.42f, 0.30f, 0.80f)
        ComboType.pairSeq -> "三连对" to Color(0.16f, 0.42f, 0.85f)
        ComboType.full -> "三带二" to Color(0.92f, 0.50f, 0.10f)
        ComboType.trio -> "三张" to Color(0.05f, 0.58f, 0.62f)
        else -> null
    }
}

@Composable
fun BottomBar(game: Game, u: Float) {
    Box(Modifier.fillMaxSize()) {
        Row(
            Modifier.align(Alignment.BottomStart).padding(start = 12.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Box(contentAlignment = Alignment.BottomEnd) {
                AvatarView("AvatarSelf", 46f * u)
                val rank = game.finished.indexOf(0).let { if (it >= 0) it + 1 else 0 }
                if (rank > 0) RankBadge(rank, Modifier.offset(x = 10.dp, y = (-38).dp))
            }
            Column {
                Text(game.names[0], color = Theme.cream, fontSize = 14.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(7.dp)).padding(horizontal = 8.dp, vertical = 2.dp))
                Text("× ${game.hands[0].size}", color = Theme.goldLight, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            }
        }
        // 花色按钮居中底部
        Row(Modifier.align(Alignment.BottomCenter).padding(bottom = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val suits = listOf("♠" to false, "♥" to true, "♣" to false, "♦" to true)
            suits.forEachIndexed { suit, (sym, red) ->
                val avail = game.phase == Phase.PLAYING && game.suitFlushAvailable(suit)
                Box(
                    Modifier.size(44.dp)
                        .background(Brush.verticalGradient(listOf(Theme.navyLight, Theme.navy)), RoundedCornerShape(10.dp))
                        .border(if (avail) 1.8.dp else 1.2.dp,
                            if (avail) Theme.goldBorder else Brush.linearGradient(listOf(Color(0.35f, 0.38f, 0.43f), Color(0.35f, 0.38f, 0.43f))),
                            RoundedCornerShape(10.dp))
                        .clickable { game.selectSuitFlush(suit) },
                    contentAlignment = Alignment.Center
                ) {
                    Text(sym, color = if (!avail) Color(0.55f, 0.58f, 0.62f)
                        else if (red) Color(1f, 0.45f, 0.42f) else Theme.cream,
                        fontSize = 24.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
        Row(Modifier.align(Alignment.BottomEnd).padding(end = 12.dp, bottom = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val opsEnabled = game.phase == Phase.PLAYING
            GoldButton(if (game.trustee) "托管中" else "托管", prominent = game.trustee, glow = game.trustee,
                fontSize = 15f, enabled = opsEnabled) {
                game.toggleTrustee(!game.trustee)
            }
            GoldButton(if (game.grouped) "还原" else "一键理", fontSize = 15f, enabled = opsEnabled) { game.sortToggle() }
        }
    }
}

@Composable
fun DealLayer(game: Game, w: Float, h: Float, u: Float) {
    var t by remember(game.dealStartedAt) { mutableFloatStateOf(0f) }
    LaunchedEffect(game.dealStartedAt) {
        while (true) {
            t = ((System.currentTimeMillis() - game.dealStartedAt) / 1000f)
            if (t > DealTiming.total.toFloat() + 0.2f) break
            delay(16)
        }
    }
    val density = LocalDensity.current
    // 座位目标点（逆时针连发：己方→右→对→左）
    val targets = listOf(
        Offset(w * 0.5f, h * 0.86f), Offset(w * 0.06f, h * 0.5f),
        Offset(w * 0.5f, h * 0.12f), Offset(w * 0.94f, h * 0.5f)
    )
    val order = listOf(0, 3, 2, 1)
    Box(Modifier.fillMaxSize()) {
        // 中央牌堆
        if (t < DealTiming.settleStart.toFloat()) {
            Box(Modifier.align(Alignment.Center).offset(y = (-30 * u).dp)) { CardBack(54f * u) }
        }
        for (emission in 0 until DealTiming.emissions) {
            val emitAt = DealTiming.startDelay + emission * DealTiming.emitInterval
            val p = ((t - emitAt) / DealTiming.flightDuration).toFloat()
            if (p < 0f || p > 1f) continue
            val seat = order[emission % 4]
            val target = targets[seat]
            val eased = 1 - (1 - p) * (1 - p)
            val x = w * 0.5f + (target.x - w * 0.5f) * eased
            val y = h * 0.42f + (target.y - h * 0.42f) * eased - sin(p * PI.toFloat()) * 26f
            Box(Modifier.offset(x = (x - 24 * u).dp, y = (y - 34 * u).dp).rotate((1 - p) * 160f * (if (seat == 3) 1 else -1))) {
                CardBack(48f * u)
            }
        }
        // 级牌提示
        if (t >= DealTiming.levelStart.toFloat()) {
            val p = ((t - DealTiming.levelStart) / 0.35).toFloat().coerceIn(0f, 1f)
            Box(Modifier.align(Alignment.Center).offset(y = (-64 * u).dp).alpha(p).scale(0.8f + 0.2f * p)
                .background(Brush.verticalGradient(listOf(Theme.navyLight, Theme.navy)), RoundedCornerShape(14.dp))
                .border(1.6.dp, Theme.goldBorder, RoundedCornerShape(14.dp))
                .padding(horizontal = 22.dp, vertical = 10.dp)) {
                Text("本局打 ${game.rankText(game.roundLevel)} · 红桃 ${game.rankText(game.roundLevel)} 逢人配",
                    color = Theme.goldLight, fontSize = 19.sp, fontWeight = FontWeight.Black)
            }
        }
    }
}

@Composable
fun FxLayer(fx: FxEvent) {
    var t by remember(fx.id) { mutableFloatStateOf(0f) }
    LaunchedEffect(fx.id) {
        val start = System.currentTimeMillis()
        while (t < 1f) { t = ((System.currentTimeMillis() - start) / 1150f).coerceAtMost(1f); delay(16) }
    }
    val shake = if (fx.kind == "bomb" || fx.kind == "jokerBomb") sin(t * 40f) * (1 - t) * 7f else 0f
    Box(Modifier.fillMaxSize().offset(x = shake.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2, size.height * 0.42f)
            when (fx.kind) {
                "bomb", "jokerBomb" -> {
                    val r = t * size.minDimension * (if (fx.kind == "jokerBomb") 0.85f else 0.55f)
                    drawCircle(Color(1f, 0.55f, 0.15f, (1 - t) * 0.5f), radius = r, center = center)
                    drawCircle(Color(1f, 0.85f, 0.4f, (1 - t) * 0.8f), radius = r * 0.55f, center = center)
                    val rnd = Random(fx.id)
                    repeat(36) {
                        val ang = rnd.nextFloat() * 2 * PI.toFloat()
                        val dist = r * (0.5f + rnd.nextFloat() * 0.7f)
                        drawCircle(Theme.goldLight.copy(alpha = 1 - t), radius = 3.5f,
                            center = center + Offset(cos(ang) * dist, sin(ang) * dist))
                    }
                }
                "sflush" -> {
                    val x = -size.width * 0.2f + t * size.width * 1.4f
                    drawRect(Brush.horizontalGradient(listOf(Color.Transparent, Theme.gold.copy(alpha = (1 - t) * 0.55f), Color.Transparent)),
                        topLeft = Offset(x, 0f), size = androidx.compose.ui.geometry.Size(size.width * 0.28f, size.height))
                }
                "straight", "pairSeq" -> {
                    drawArc(Theme.gold.copy(alpha = (1 - t) * 0.8f), startAngle = 180f, sweepAngle = 180f * t,
                        useCenter = false, topLeft = Offset(center.x - 220f, center.y - 130f),
                        size = androidx.compose.ui.geometry.Size(440f, 260f),
                        style = androidx.compose.ui.graphics.drawscope.Stroke(width = 7f))
                }
                "trioSeq" -> {
                    drawRect(Brush.horizontalGradient(listOf(Color.Transparent, Color(0.75f, 0.82f, 0.95f, (1 - t) * 0.6f), Color.Transparent)),
                        topLeft = Offset(0f, center.y - 60f + t * 40f),
                        size = androidx.compose.ui.geometry.Size(size.width, 120f))
                }
            }
        }
        val p = if (t < 0.25f) t / 0.25f else 1f
        Text(fx.text, color = Theme.goldLight, fontSize = 46.sp, fontWeight = FontWeight.Black,
            modifier = Modifier.offset(y = (-52).dp).alpha((1 - t * t).coerceIn(0f, 1f)).scale(0.7f + 0.45f * p)
                .shadow(10.dp, RoundedCornerShape(10.dp), ambientColor = Color(1f, 0.5f, 0.1f), spotColor = Color(1f, 0.5f, 0.1f)))
    }
}

@Composable
fun SettlementPanel(game: Game) {
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.58f)).consumeTaps(),
        contentAlignment = Alignment.Center) {
        Column(
            Modifier.fillMaxWidth(0.66f).consumeTaps()
                .background(Brush.verticalGradient(listOf(Color(0.07f, 0.16f, 0.34f), Color(0.03f, 0.08f, 0.19f))), RoundedCornerShape(20.dp))
                .border(2.dp, Theme.goldBorder, RoundedCornerShape(20.dp))
                .padding(26.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(game.settlementTitle, color = Theme.goldLight, fontSize = 32.sp, fontWeight = FontWeight.Black)
            Spacer(Modifier.height(12.dp))
            Text(game.settlementText, color = Theme.cream, fontSize = 16.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                if (game.mode == GameMode.QUICK && game.netRole == NetRole.NONE) {
                    GoldButton("再来一局", prominent = true, fontSize = 18f, modifier = Modifier.width(170.dp)) { game.playAgainQuick() }
                    GoldButton("回到首页", fontSize = 18f, modifier = Modifier.width(170.dp)) { game.goHome() }
                } else if (game.mode == GameMode.QUICK) {
                    GoldButton("回到首页", prominent = true, fontSize = 18f, modifier = Modifier.width(200.dp)) { game.nextRound() }
                } else {
                    GoldButton(if (game.matchOver) "重新开赛" else "下一局", prominent = true, fontSize = 18f,
                        modifier = Modifier.width(200.dp)) { game.nextRound() }
                    GoldButton("回到首页", fontSize = 18f, modifier = Modifier.width(170.dp)) { game.goHome() }
                }
            }
        }
    }
}
