package com.qianboss1337.yiqilaiguandan

import android.content.Context
import android.graphics.BitmapFactory
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*

/**
 * 弹窗面板/遮罩阻断下层点击（v1.0.1）：无水波纹地消费点按，
 * 点面板内空白不穿透到遮罩误关、点遮罩不穿透到牌桌误操作。
 * 子控件（按钮/输入框/滚动列表）先消费，拖动滚动不受影响。
 */
@Composable
fun Modifier.consumeTaps(): Modifier {
    val source = remember { MutableInteractionSource() }
    return this.clickable(interactionSource = source, indication = null) {}
}

object Theme {
    val navyDeep = Color(0.02f, 0.05f, 0.12f)
    val navy = Color(0.04f, 0.10f, 0.22f)
    val navyLight = Color(0.10f, 0.19f, 0.38f)
    val felt = Color(0.03f, 0.16f, 0.18f)
    val gold = Color(0.98f, 0.72f, 0.18f)
    val goldLight = Color(1.0f, 0.87f, 0.48f)
    val goldDark = Color(0.72f, 0.50f, 0.12f)
    val cream = Color(1.0f, 0.97f, 0.90f)
    val cardRed = Color(0.85f, 0.10f, 0.16f)
    val cardBlack = Color(0.08f, 0.10f, 0.16f)
    val tableGradient = Brush.verticalGradient(listOf(navyLight, navy, navyDeep))
    val goldGradient = Brush.verticalGradient(listOf(goldLight, gold, goldDark))
    val goldBorder = Brush.linearGradient(listOf(goldLight, goldDark, goldLight))
}

private val bitmapCache = mutableMapOf<String, ImageBitmap?>()
@Composable
fun assetImage(name: String): ImageBitmap? {
    val ctx = LocalContext.current
    return remember(name) {
        bitmapCache.getOrPut(name) {
            try { ctx.assets.open(name).use { BitmapFactory.decodeStream(it)?.asImageBitmap() } }
            catch (_: Exception) { null }
        }
    }
}
fun loadAssetBitmap(ctx: Context, name: String): ImageBitmap? =
    bitmapCache.getOrPut(name) {
        try { ctx.assets.open(name).use { BitmapFactory.decodeStream(it)?.asImageBitmap() } }
        catch (_: Exception) { null }
    }

@Composable
fun GoldButton(
    text: String, modifier: Modifier = Modifier, prominent: Boolean = false,
    dimmed: Boolean = false, glow: Boolean = false, fontSize: Float = 16f,
    enabled: Boolean = true, onClick: () -> Unit
) {
    val shape = RoundedCornerShape(10.dp)
    Box(
        modifier
            .alpha(if (enabled) 1f else 0.55f)
            .shadow(if (glow) 7.dp else 4.dp, shape, ambientColor = if (glow) Theme.gold else Color.Black, spotColor = if (glow) Theme.gold else Color.Black)
            .background(
                when {
                    prominent -> Theme.goldGradient
                    dimmed -> Brush.verticalGradient(listOf(Color(0.13f, 0.15f, 0.19f), Color(0.08f, 0.09f, 0.12f)))
                    else -> Brush.verticalGradient(listOf(Theme.navyLight, Theme.navy))
                }, shape
            )
            .border(if (glow) 1.6.dp else 1.2.dp,
                if (dimmed) Brush.linearGradient(listOf(Color(0.35f, 0.38f, 0.43f), Color(0.35f, 0.38f, 0.43f))) else Theme.goldBorder, shape)
            // 禁用时也消费点击，避免穿透到空白层误清选牌/误过牌（v1.0.1）
            .clickable { if (enabled) { Sound.click(); onClick() } }
            .padding(horizontal = 18.dp, vertical = 9.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(text, color = when {
            prominent -> Color(0.25f, 0.15f, 0f)
            dimmed -> Color(0.65f, 0.68f, 0.72f)
            else -> Theme.goldLight
        }, fontSize = fontSize.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

@Composable
fun CardFace(
    rankText: String, suitText: String, isRed: Boolean, joker: Int = 0,
    width: Float = 54f, selected: Boolean = false, levelBadge: String? = null,
    dimmed: Boolean = false, modifier: Modifier = Modifier
) {
    val height = width * 1.42f
    val ink = if (isRed) Theme.cardRed else Theme.cardBlack
    val radius = maxOf(4f, width * 0.12f).dp
    Box(
        modifier
            .size(width.dp, height.dp)
            .shadow(if (selected) 7.dp else 3.dp, RoundedCornerShape(radius),
                ambientColor = if (selected) Theme.gold else Theme.navyDeep,
                spotColor = if (selected) Theme.gold else Theme.navyDeep)
            .background(Brush.verticalGradient(listOf(Color.White, Color(0.96f, 0.94f, 0.88f))), RoundedCornerShape(radius))
            .border(if (selected) 2.4.dp else 0.8.dp,
                if (selected) Theme.gold else Theme.goldDark.copy(alpha = 0.38f), RoundedCornerShape(radius))
            .clip(RoundedCornerShape(radius))
    ) {
        if (joker != 0) {
            val img = assetImage(if (joker == 2) "JokerBig.jpg" else "JokerSmall.jpg")
            if (img != null) {
                Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                Box(
                    Modifier.align(Alignment.TopStart).padding((width * 0.05f).dp)
                        .background(Color.Black.copy(alpha = 0.62f), RoundedCornerShape(50))
                        .border(0.8.dp, if (joker == 2) Theme.gold else Color.White.copy(alpha = 0.7f), RoundedCornerShape(50))
                        .padding(horizontal = 4.dp, vertical = 1.dp)
                ) {
                    Text(if (joker == 2) "大王" else "小王",
                        color = if (joker == 2) Theme.goldLight else Color.White,
                        fontSize = maxOf(8f, width * 0.19f).sp, fontWeight = FontWeight.ExtraBold)
                }
            } else {
                Column(Modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) {
                    Text(if (joker == 2) "大" else "小", color = ink, fontSize = (width * 0.44f).sp, fontWeight = FontWeight.Black)
                    Text("王", color = ink, fontSize = (width * 0.44f).sp, fontWeight = FontWeight.Black)
                }
            }
        } else {
            Column(
                Modifier.align(Alignment.TopStart)
                    .padding(start = (width * 0.09f).dp, top = (width * 0.05f).dp)
            ) {
                Text(rankText, color = ink, fontSize = (width * 0.34f).sp, fontWeight = FontWeight.ExtraBold, lineHeight = (width * 0.36f).sp)
                Text(suitText, color = ink, fontSize = (width * 0.30f).sp, lineHeight = (width * 0.32f).sp)
            }
            Text(suitText, color = ink.copy(alpha = 0.92f), fontSize = (width * 0.62f).sp,
                modifier = Modifier.align(Alignment.Center).offset(x = (width * 0.10f).dp, y = (height * 0.16f).dp))
        }
        // 单张牌自身变暗：压暗层按牌面圆角裁切（Box 已 clip），
        // 不套整条矩形覆盖带（托管/无牌可管/看对家牌）
        if (dimmed) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.14f))) // 托管只轻微变暗，不成覆盖带
        if (levelBadge != null) {
            Box(
                Modifier.align(Alignment.TopEnd).padding((width * 0.05f).dp)
                    .background(Theme.goldGradient, RoundedCornerShape(50))
                    .border(0.8.dp, Theme.goldDark, RoundedCornerShape(50))
                    .padding(horizontal = 4.dp, vertical = 1.dp)
            ) {
                Text(levelBadge, color = Color(0.30f, 0.18f, 0f),
                    fontSize = maxOf(8f, width * 0.20f).sp, fontWeight = FontWeight.ExtraBold)
            }
        }
    }
}

@Composable
fun CardView(card: Card, width: Float = 54f, selected: Boolean = false, levelRank: Int? = null, dimmed: Boolean = false, modifier: Modifier = Modifier) {
    val badge = if (levelRank != null && card.joker == 0 && card.rank == levelRank)
        if (card.suit == 1) "配" else "级" else null
    CardFace(card.rankText, card.suitText, card.isRed, card.joker, width, selected, badge, dimmed, modifier)
}

@Composable
fun CardBack(width: Float = 54f, modifier: Modifier = Modifier) {
    val height = width * 1.42f; val radius = maxOf(4f, width * 0.12f).dp
    Box(
        modifier.size(width.dp, height.dp)
            .background(Color.White, RoundedCornerShape(radius))
            .border(0.8.dp, Theme.goldDark.copy(alpha = 0.5f), RoundedCornerShape(radius))
            .padding((width * 0.07f).dp)
            .background(Brush.linearGradient(listOf(Color(0.10f, 0.30f, 0.72f), Color(0.05f, 0.16f, 0.48f))), RoundedCornerShape(radius * 0.7f))
            .border(1.2.dp, Theme.gold, RoundedCornerShape(radius * 0.7f)),
        contentAlignment = Alignment.Center
    ) {
        Text("掼", color = Theme.goldLight, fontSize = (width * 0.42f).sp, fontWeight = FontWeight.Black)
    }
}

@Composable
fun AvatarView(resource: String, size: Float, modifier: Modifier = Modifier) {
    val img = assetImage("$resource.jpg")
    Box(
        modifier.size(size.dp).clip(CircleShape)
            .background(Theme.navyLight, CircleShape)
            .border(1.6.dp, Theme.goldBorder, CircleShape)
    ) {
        if (img != null) Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@Composable
fun StatusBarPill(modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    var time by remember { mutableStateOf("") }
    var battery by remember { mutableIntStateOf(-1) }
    var charging by remember { mutableStateOf(false) }
    var net by remember { mutableStateOf("WiFi") }
    LaunchedEffect(Unit) {
        while (true) {
            val cal = java.util.Calendar.getInstance()
            time = String.format("%02d:%02d", cal.get(java.util.Calendar.HOUR_OF_DAY), cal.get(java.util.Calendar.MINUTE))
            try {
                val bm = ctx.getSystemService(Context.BATTERY_SERVICE) as android.os.BatteryManager
                battery = bm.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
                charging = bm.isCharging
                val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
                val caps = cm.getNetworkCapabilities(cm.activeNetwork)
                net = when {
                    caps == null -> "无网络"
                    caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) -> "WiFi"
                    caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR) -> "5G"
                    else -> "网络"
                }
            } catch (_: Exception) {}
            kotlinx.coroutines.delay(5000)
        }
    }
    Row(
        modifier.background(Color.Black.copy(alpha = 0.38f), RoundedCornerShape(50))
            .border(0.8.dp, Theme.gold.copy(alpha = 0.45f), RoundedCornerShape(50))
            .padding(horizontal = 10.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Text(time, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
        // 信号格示意（iOS 同样拿不到真实格数）
        Row(horizontalArrangement = Arrangement.spacedBy(1.5.dp), verticalAlignment = Alignment.Bottom) {
            for (i in 1..4) Box(Modifier.size(3.dp, (4 + i * 2).dp).background(Color.White, RoundedCornerShape(1.dp)))
        }
        Text(net, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold)
        if (battery >= 0) {
            Text("${if (charging) "⚡" else ""}$battery%", color = if (battery <= 20) Color(1f, 0.45f, 0.4f) else Color.White,
                fontSize = 11.sp, fontWeight = FontWeight.Bold)
            Box(Modifier.size(22.dp, 11.dp).border(1.dp, Color.White.copy(alpha = 0.8f), RoundedCornerShape(3.dp)).padding(1.5.dp)) {
                Box(Modifier.fillMaxHeight().fillMaxWidth(battery / 100f)
                    .background(if (battery <= 20) Color(0.92f, 0.3f, 0.18f) else Color(0.35f, 0.85f, 0.4f), RoundedCornerShape(2.dp)))
            }
        }
    }
}

@Composable
fun CountdownRing(seconds: Int, size: Float = 44f, modifier: Modifier = Modifier) {
    val urgent = seconds <= 5
    Box(modifier.size(size.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            drawCircle(Color(0.03f, 0.12f, 0.23f, 0.92f))
            drawArc(
                color = if (urgent) Color(0.92f, 0.30f, 0.18f) else Theme.gold,
                startAngle = -90f, sweepAngle = 360f * seconds / 15f, useCenter = false,
                style = androidx.compose.ui.graphics.drawscope.Stroke(width = 3.5f)
            )
            drawCircle(Theme.goldDark, style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1.2f))
        }
        Text("$seconds", color = if (urgent) Color(1f, 0.55f, 0.45f) else Theme.goldLight,
            fontSize = (size * 0.42f).sp, fontWeight = FontWeight.Black)
    }
}

@Composable
fun RankBadge(rank: Int, modifier: Modifier = Modifier) {
    val (text, colors) = when (rank) {
        1 -> "头游" to listOf(Color(0.92f, 0.30f, 0.18f), Color(0.72f, 0.12f, 0.10f))
        2 -> "二游" to listOf(Color(0.95f, 0.55f, 0.16f), Color(0.85f, 0.45f, 0.08f))
        3 -> "三游" to listOf(Color(0.20f, 0.45f, 0.85f), Color(0.10f, 0.30f, 0.65f))
        else -> "末游" to listOf(Color(0.45f, 0.48f, 0.54f), Color(0.35f, 0.38f, 0.43f))
    }
    Box(
        modifier.background(Brush.verticalGradient(colors), RoundedCornerShape(50))
            .border(1.dp, Theme.goldLight, RoundedCornerShape(50))
            .padding(horizontal = 8.dp, vertical = 2.dp)
    ) { Text(text, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Black, maxLines = 1) }
}
