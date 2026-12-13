package com.qianboss1337.yiqilaiguandan

import android.app.Application
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.core.view.WindowCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlinx.coroutines.delay
import kotlin.math.*
import kotlin.random.Random

// 更新日志（规矩：每次升版新增一条，文案由 Hayden 确认后定稿）
data class LogItem(val icon: String, val title: String, val desc: String = "")
data class Announcement(val version: String, val items: List<LogItem>)
val CHANGELOG = listOf(
    Announcement("1.0.2", listOf(
        LogItem("👆", "修复牌桌部分空白区域按住透明延迟"),
        LogItem("👆", "按住空白时隐藏倒计时和操作按钮"),
        LogItem("🤖", "修复首页漂浮牌聚集和标题底框"),
        LogItem("🤖", "修复首页点击进不去对局")
    )),
    Announcement("1.0.1", listOf(
        LogItem("🤖", "修复选牌被清、发牌期手牌可见、断线重连等多个问题"),
        LogItem("👆", "按住空白透明化改为即时响应")
    )),
    Announcement("1.0.0", listOf(LogItem("🤖", "一起来掼蛋安卓版首发，与 iPhone 版局域网同房联机")))
)

/**
 * Game 移入 ViewModel（v1.0.2）：Activity 重建（旋转/主题/字体等
 * 配置变化）不再丢局，联机房间与对局状态都保留。
 */
class GameViewModel(app: Application) : AndroidViewModel(app) {
    val game = Game(app)
    val lanState = LanUiState(app, game)
    var launched by mutableStateOf(false)
    override fun onCleared() {
        game.dispose()
        super.onCleared()
    }
}

class MainActivity : ComponentActivity() {
    private lateinit var vm: GameViewModel
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).apply {
            hide(WindowInsetsCompat.Type.systemBars())
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
        Sound.init(this)
        vm = ViewModelProvider(this)[GameViewModel::class.java]
        setContent { App(vm) }
    }

    override fun onPause() {
        super.onPause()
        // 切后台冻结倒计时与 BGM（v1.0.2）
        if (::vm.isInitialized) vm.game.setPaused(true)
        Sound.pauseBGM()
    }

    override fun onResume() {
        super.onResume()
        if (::vm.isInitialized) {
            vm.game.setPaused(false)
            vm.lanState.refreshPermission()
            if (vm.game.settings.bgm == 1) Sound.setBGM(true)
        }
    }
}

@Composable
fun App(vm: GameViewModel) {
    val game = vm.game
    val lanState = vm.lanState
    var launched by vm::launched
    LaunchedEffect(Unit) {
        Sound.bgmOn = game.settings.bgm == 1; Sound.sfxOn = game.settings.sfx == 1; Sound.vibOn = game.settings.vib == 1
        Sound.setBGM(game.settings.bgm == 1)
    }
    // 刘海/挖孔适配（v1.0.2）：背景铺满，内容避开 safeDrawing 区域
    Box(Modifier.fillMaxSize().background(Theme.tableGradient)
        .windowInsetsPadding(WindowInsets.safeDrawing)) {
        if (!launched) {
            LaunchScreen { launched = true }
        } else if (game.screen == Screen.HOME) {
            HomeScreen(game, lanState)
        } else {
            TableScreen(game, lanState)
        }
        if (lanState.showLobby) {
            LanLobby(game, lanState)
        }
    }
}

@Composable
fun LaunchScreen(onDone: () -> Unit) {
    var t by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(Unit) {
        val start = System.currentTimeMillis()
        while (t < 1f) { t = ((System.currentTimeMillis() - start) / 2300f).coerceAtMost(1f); delay(16) }
        delay(120); onDone()
    }
    val fan = listOf(
        Triple("A", "♠", false) to -28f, Triple("K", "♥", true) to -14f,
        Triple("", "", false) to 0f, Triple("Q", "♦", true) to 14f, Triple("J", "♣", false) to 28f
    )
    Box(Modifier.fillMaxSize().clickable { onDone() }, contentAlignment = Alignment.Center) {
        // 金色粒子
        Canvas(Modifier.fillMaxSize()) {
            val rnd = Random(7)
            repeat(70) {
                val x = rnd.nextFloat() * size.width
                val y = ((rnd.nextFloat() + t * 0.35f) % 1f) * size.height
                drawCircle(Theme.gold.copy(alpha = 0.25f + 0.5f * rnd.nextFloat()), radius = 1.5f + rnd.nextFloat() * 2.5f, center = Offset(x, y))
            }
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.height(170.dp), contentAlignment = Alignment.BottomCenter) {
                fan.forEachIndexed { i, (face, angle) ->
                    val p = ((t * 1.6f - i * 0.12f).coerceIn(0f, 1f))
                    val eased = 1 - (1 - p) * (1 - p)
                    Box(Modifier.offset(x = (angle * 3.2f * eased).dp, y = (-abs(angle) * 0.55f * eased).dp)
                        .rotate(angle * eased).alpha(eased)) {
                        if (i == 2) CardFace("", "", false, joker = 2, width = 84f)
                        else CardFace(face.first, face.second, face.third, width = 84f)
                    }
                }
            }
            Spacer(Modifier.height(18.dp))
            Row {
                "一起来掼蛋".forEachIndexed { i, ch ->
                    val p = ((t * 1.8f - 0.35f - i * 0.09f).coerceIn(0f, 1f))
                    Text("$ch", color = Theme.goldLight, fontSize = 54.sp, fontWeight = FontWeight.Black,
                        modifier = Modifier.alpha(p).offset(y = ((1 - p) * 26).dp))
                }
            }
            Spacer(Modifier.height(8.dp))
            Text("◆ 两副牌 · 逢人配 · 升级打 A ◆", color = Theme.cream.copy(alpha = 0.85f),
                fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.alpha(((t - 0.55f) * 2.5f).coerceIn(0f, 1f)))
        }
        Text("v${CHANGELOG[0].version}", color = Theme.gold.copy(alpha = 0.8f), fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.align(Alignment.BottomEnd).padding(end = 16.dp, bottom = 10.dp))
    }
}

data class FloatCard(var x: Float, var y: Float, var vx: Float, var vy: Float, var rot: Float, var vr: Float,
                     val rank: String, val suit: String, val red: Boolean, val joker: Int, val width: Float)

@Composable
fun HomeScreen(game: Game, lanState: LanUiState) {
    var showRules by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }
    var showChangelog by remember { mutableStateOf(false) }
    var showAnnouncement by remember {
        mutableStateOf(game.settings.seenAnnouncement != CHANGELOG[0].version)
    }
    fun dismissAnnouncement() {
        game.settings.seenAnnouncement = CHANGELOG[0].version; game.settings.save()
        showAnnouncement = false
    }
    BackHandler(enabled = showRules || showSettings || showChangelog || showAnnouncement) {
        when {
            showRules -> showRules = false
            showSettings -> showSettings = false
            showChangelog -> showChangelog = false
            showAnnouncement -> dismissAnnouncement()
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val w = maxWidth.value; val h = maxHeight.value
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.height((h * 0.07f).dp))
            // 标题只用字形阴影（v1.0.2）：Modifier.shadow 会在文字
            // 后画一块深色圆角底框，截图里标题后那块就是它
            Text("一起来掼蛋", color = Theme.goldLight, fontSize = 52.sp, fontWeight = FontWeight.Black,
                style = TextStyle(shadow = Shadow(Theme.gold.copy(alpha = 0.55f), Offset(0f, 3f), 14f)))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.size(64.dp, 1.5.dp).background(Brush.horizontalGradient(listOf(Color.Transparent, Theme.gold))))
                Text("◆ 两副牌 · 逢人配 · 升级打 A ◆", color = Theme.cream.copy(alpha = 0.9f), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Box(Modifier.size(64.dp, 1.5.dp).background(Brush.horizontalGradient(listOf(Theme.gold, Color.Transparent))))
            }
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                ModeButton("快速一局", "轻松短局", "一副牌 · 打完立即结算", false, w * 0.36f) { game.startGame(GameMode.QUICK) }
                ModeButton("完整对局", "经典长局", "升级打 A · 进贡还贡，一路打到过 A", true, w * 0.36f) { game.startGame(GameMode.FULL) }
            }
            Spacer(Modifier.height(16.dp))
            GoldButton("📶  局域网联机   同 WiFi · AI 补位", fontSize = 19f,
                modifier = Modifier.width((w * 0.44f).dp)) { lanState.openLobby() }
            Spacer(Modifier.height(14.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                GoldButton("📖 规则", fontSize = 16f) { showRules = true }
                GoldButton("⚙ 设置", fontSize = 16f) { showSettings = true }
            }
        }
        // 漂浮牌最高层
        FloatingCards(w, h)
        StatusBarPill(Modifier.align(Alignment.TopStart).padding(start = 12.dp, top = 8.dp))
        if (game.settings.fps == 1) FpsLabel(Modifier.align(Alignment.TopStart).padding(start = 215.dp, top = 8.dp))
        GoldButton("更新日志", fontSize = 14f, modifier = Modifier.align(Alignment.TopEnd).padding(end = 14.dp, top = 6.dp)) { showChangelog = true }
        Text("v${CHANGELOG[0].version}", color = Theme.gold.copy(alpha = 0.85f), fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.align(Alignment.BottomEnd).padding(end = 16.dp, bottom = 10.dp))
        if (showRules) RulesPanel { showRules = false }
        if (showSettings) SettingsPanel(game) { showSettings = false }
        if (showChangelog) ChangelogPanel { showChangelog = false }
        if (showAnnouncement && !showRules && !showSettings && !showChangelog) {
            AnnouncementPanel(CHANGELOG[0]) { dismissAnnouncement() }
        }
    }
}

@Composable
fun ModeButton(title: String, tag: String, desc: String, prominent: Boolean, width: Float, onClick: () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    Box(
        Modifier.width(width.dp)
            .shadow(8.dp, shape, ambientColor = Color.Black, spotColor = Color.Black)
            .background(if (prominent) Theme.goldGradient else Brush.verticalGradient(listOf(Theme.navyLight, Theme.navy)), shape)
            .border(1.6.dp, Theme.goldBorder, shape)
            .clickable { Sound.click(); Sound.haptic(); onClick() }
            .padding(horizontal = 10.dp, vertical = 14.dp),
        contentAlignment = Alignment.Center
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(tag, color = if (prominent) Color(0.45f, 0.22f, 0f) else Theme.gold,
                fontSize = 12.sp, fontWeight = FontWeight.Bold)
            Text(title, color = if (prominent) Color(0.25f, 0.15f, 0f) else Theme.goldLight,
                fontSize = 26.sp, fontWeight = FontWeight.Black)
            Text(desc, color = if (prominent) Color(0.35f, 0.20f, 0f) else Theme.cream.copy(alpha = 0.85f),
                fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
        }
    }
}

@Composable
fun FloatingCards(w: Float, h: Float) {
    val ctx = LocalContext.current
    val faces = remember {
        listOf(
            Triple("Q", "♦", true) to 0, Triple("10", "♥", true) to 0, Triple("K", "♥", true) to 0,
            Triple("8", "♦", true) to 0, Triple("", "", false) to 1, Triple("J", "♣", false) to 0,
            Triple("A", "♠", false) to 0, Triple("9", "♠", false) to 0, Triple("", "", false) to 2
        )
    }
    val cards = remember {
        faces.mapIndexed { i, (f, j) ->
            FloatCard(
                // 全屏分散初始位（v1.0.2）：横向铺满、纵向错落，
                // 不再挤在左侧
                x = (w * (0.04f + 0.105f * i)).coerceAtMost((w - 70f).coerceAtLeast(0f)),
                y = h * listOf(0.10f, 0.58f, 0.24f, 0.70f, 0.14f, 0.62f, 0.30f, 0.74f, 0.18f)[i],
                vx = (Random.nextFloat() - 0.5f) * 90, vy = (Random.nextFloat() - 0.5f) * 70,
                rot = (Random.nextFloat() - 0.5f) * 24, vr = (Random.nextFloat() - 0.5f) * 14,
                rank = f.first, suit = f.second, red = f.third, joker = j, width = 62f
            )
        }.toMutableStateList()
    }
    var frame by remember { mutableIntStateOf(0) }
    var dragIdx by remember { mutableIntStateOf(-1) }
    var tiltX by remember { mutableFloatStateOf(0f) }
    var tiltY by remember { mutableFloatStateOf(0f) }
    val particles = remember { mutableStateListOf<Triple<Float, Float, Long>>() }
    DisposableEffect(Unit) {
        val sm = ctx.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val sensor = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val listener = object : SensorEventListener {
            private var baseX: Float? = null
            private var baseY: Float? = null
            override fun onSensorChanged(e: SensorEvent) {
                // 重力校准（v1.0.2 修漂浮牌全挤左边）：以进入首页时
                // 的姿态为零点，只取相对倾斜并限幅+死区。此前用绝对
                // 重力，模拟器/横屏下恒定分量把 9 张牌全压到左墙。
                if (baseX == null) { baseX = e.values[1]; baseY = e.values[0] }
                val dx = -(e.values[1] - (baseX ?: 0f)) * 12f
                val dy = (e.values[0] - (baseY ?: 0f)) * 9f
                tiltX = if (abs(dx) < 6f) 0f else dx.coerceIn(-38f, 38f)
                tiltY = if (abs(dy) < 6f) 0f else dy.coerceIn(-30f, 30f)
            }
            override fun onAccuracyChanged(s: Sensor?, a: Int) {}
        }
        if (sensor != null) sm.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_GAME)
        onDispose { sm.unregisterListener(listener) }
    }
    // 尺寸变化（旋转/模拟器窗口）时若牌挤在一起或越界，重新分散
    LaunchedEffect(w, h) {
        if (w > 200f && h > 200f) {
            val spread = (cards.maxOf { it.x } - cards.minOf { it.x })
            if (spread < w * 0.45f || cards.any { it.x > w - 60f || it.y > h - 80f }) {
                cards.forEachIndexed { i, c ->
                    c.x = (w * (0.04f + 0.105f * i)).coerceAtMost((w - 70f).coerceAtLeast(0f))
                    c.y = h * listOf(0.10f, 0.58f, 0.24f, 0.70f, 0.14f, 0.62f, 0.30f, 0.74f, 0.18f)[i]
                    c.vx = (Random.nextFloat() - 0.5f) * 110f
                    c.vy = (Random.nextFloat() - 0.5f) * 80f
                }
            }
        }
    }
    LaunchedEffect(Unit) {
        var last = System.nanoTime()
        while (true) {
            withFrameNanos { now ->
                val dt = ((now - last) / 1e9f).coerceIn(0f, 0.05f); last = now
                cards.forEachIndexed { i, c ->
                    if (i == dragIdx) return@forEachIndexed
                    c.vx += (tiltX + (Random.nextFloat() - 0.5f) * 26f) * dt
                    c.vy += (tiltY + (Random.nextFloat() - 0.5f) * 22f) * dt
                    val sp = sqrt(c.vx * c.vx + c.vy * c.vy)
                    val target = 85f
                    if (sp > 1f) { val k = 1 + (target / sp - 1) * dt * 0.6f; c.vx *= k; c.vy *= k }
                    c.x += c.vx * dt; c.y += c.vy * dt; c.rot += c.vr * dt
                    if (abs(c.rot) > 26f) c.vr = -c.vr
                    val cw = c.width; val ch = c.width * 1.42f
                    if (c.x < 4) { c.x = 4f; c.vx = abs(c.vx) }
                    if (c.x > w - cw - 4) { c.x = w - cw - 4; c.vx = -abs(c.vx) }
                    if (c.y < 4) { c.y = 4f; c.vy = abs(c.vy) }
                    if (c.y > h - ch - 4) { c.y = h - ch - 4; c.vy = -abs(c.vy) }
                }
                // 牌间排斥不聚集
                for (i in cards.indices) for (j in i + 1 until cards.size) {
                    val a = cards[i]; val b = cards[j]
                    val dx = (b.x - a.x); val dy = (b.y - a.y)
                    val d2 = dx * dx + dy * dy
                    if (d2 < 130f * 130f) {
                        val d = sqrt(d2).coerceAtLeast(1f)
                        val ux = if (d2 > 1f) dx / d else 1f
                        val uy = if (d2 > 1f) dy / d else 0.3f
                        val push = (130f - d) * 0.55f * dt
                        if (i != dragIdx) { a.x -= ux * push; a.y -= uy * push; a.vx -= ux * 26f * dt; a.vy -= uy * 26f * dt }
                        if (j != dragIdx) { b.x += ux * push; b.y += uy * push; b.vx += ux * 26f * dt; b.vy += uy * 26f * dt }
                    }
                }
                frame++
            }
        }
    }
    val density = LocalDensity.current
    Box(Modifier.fillMaxSize()) {
        frame.let { }
        Canvas(Modifier.fillMaxSize()) {
            val nowMs = System.currentTimeMillis()
            particles.removeAll { nowMs - it.third > 650 }
            for ((px, py, born) in particles) {
                val age = (nowMs - born) / 650f
                drawCircle(Theme.gold.copy(alpha = (1 - age) * 0.85f), radius = (1 - age) * 4.5f + 1f,
                    center = Offset(px * density.density, py * density.density))
            }
        }
        cards.forEachIndexed { i, c ->
            Box(
                Modifier.offset(x = c.x.dp, y = c.y.dp).rotate(c.rot)
                    .then(if (i == dragIdx) Modifier.scale(1.12f) else Modifier)
                    .pointerInput(i) {
                        detectDragGestures(
                            onDragStart = { dragIdx = i; Sound.click(); Sound.haptic() },
                            onDragEnd = { dragIdx = -1 },
                            onDragCancel = { dragIdx = -1 }
                        ) { change, drag ->
                            change.consume()
                            c.x = (c.x + drag.x / density.density).coerceIn(0f, w - c.width)
                            c.y = (c.y + drag.y / density.density).coerceIn(0f, h - c.width * 1.42f)
                            c.vx = drag.x / density.density * 8f; c.vy = drag.y / density.density * 8f
                            repeat(3) {
                                particles += Triple(c.x + c.width / 2 + (Random.nextFloat() - 0.5f) * 30,
                                    c.y + c.width * 0.7f + (Random.nextFloat() - 0.5f) * 30, System.currentTimeMillis())
                            }
                            frame++
                        }
                    }
            ) {
                CardFace(c.rank, c.suit, c.red, joker = c.joker, width = c.width, selected = i == dragIdx)
            }
        }
    }
}

@Composable
fun FpsLabel(modifier: Modifier = Modifier) {
    var fps by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) {
        var frames = 0; var start = System.nanoTime()
        while (true) {
            withFrameNanos { now ->
                frames++
                if (now - start >= 1_000_000_000L) { fps = frames; frames = 0; start = now }
            }
        }
    }
    Box(modifier.background(Color.Black.copy(alpha = 0.38f), RoundedCornerShape(50))
        .border(0.8.dp, Theme.gold.copy(alpha = 0.45f), RoundedCornerShape(50))
        .padding(horizontal = 10.dp, vertical = 3.dp)) {
        Text("$fps FPS", color = Theme.goldLight, fontSize = 13.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
fun PanelScaffold(title: String, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.62f)).clickable { onClose() },
        contentAlignment = Alignment.Center) {
        Column(
            Modifier.fillMaxWidth(0.78f).fillMaxHeight(0.92f).consumeTaps()
                .background(Brush.verticalGradient(listOf(Color(0.07f, 0.16f, 0.34f), Color(0.03f, 0.08f, 0.19f))), RoundedCornerShape(20.dp))
                .border(2.dp, Theme.goldBorder, RoundedCornerShape(20.dp))
                .padding(22.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.rotate(-10f)) { CardFace("", "", false, joker = 1, width = 40f) }
                Spacer(Modifier.weight(1f))
                Text("◆ $title ◆", color = Theme.goldLight, fontSize = 26.sp, fontWeight = FontWeight.Black)
                Spacer(Modifier.weight(1f))
                Box(Modifier.rotate(10f)) { CardFace("", "", false, joker = 2, width = 40f) }
            }
            Spacer(Modifier.height(12.dp))
            content()
        }
    }
}

@Composable
fun AnnouncementPanel(ann: Announcement, onClose: () -> Unit) {
    var appeared by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { appeared = true }
    val scale by animateFloatAsState(if (appeared) 1f else 0.82f, spring(dampingRatio = 0.72f, stiffness = 220f), label = "ann")
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.62f)).consumeTaps(),
        contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val rnd = Random(11)
            repeat(46) {
                drawCircle(Theme.gold.copy(alpha = 0.18f + rnd.nextFloat() * 0.4f),
                    radius = 1.5f + rnd.nextFloat() * 2.5f,
                    center = Offset(rnd.nextFloat() * size.width, rnd.nextFloat() * size.height))
            }
        }
        Column(
            Modifier.fillMaxWidth(0.72f).scale(scale).consumeTaps()
                .background(Brush.verticalGradient(listOf(Color(0.07f, 0.16f, 0.34f), Color(0.03f, 0.08f, 0.19f))), RoundedCornerShape(20.dp))
                .border(2.dp, Theme.goldBorder, RoundedCornerShape(20.dp))
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.rotate(-10f)) { CardFace("", "", false, joker = 1, width = 44f) }
                Spacer(Modifier.weight(1f))
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("◆ 更新公告 ◆", color = Theme.goldLight, fontSize = 28.sp, fontWeight = FontWeight.Black)
                    Text("一起来掼蛋 · v${ann.version}", color = Theme.cream.copy(alpha = 0.85f), fontSize = 14.sp)
                }
                Spacer(Modifier.weight(1f))
                Box(Modifier.rotate(10f)) { CardFace("", "", false, joker = 2, width = 44f) }
            }
            Spacer(Modifier.height(16.dp))
            for (item in ann.items) {
                Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(38.dp).background(Theme.gold.copy(alpha = 0.16f), CircleShape)
                        .border(1.dp, Theme.gold.copy(alpha = 0.55f), CircleShape), contentAlignment = Alignment.Center) {
                        Text(item.icon, fontSize = 18.sp)
                    }
                    Spacer(Modifier.width(12.dp))
                    Column {
                        Text(item.title, color = Theme.cream, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                        if (item.desc.isNotEmpty()) Text(item.desc, color = Theme.cream.copy(alpha = 0.7f), fontSize = 13.sp)
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            Text("祝打牌愉快，头游常伴！", color = Theme.goldLight, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(16.dp))
            GoldButton("知道了", prominent = true, fontSize = 18f, modifier = Modifier.width(220.dp)) { onClose() }
        }
    }
}

@Composable
fun ChangelogPanel(onClose: () -> Unit) {
    PanelScaffold("更新日志", onClose) {
        LazyColumn(Modifier.weight(1f)) {
            items(CHANGELOG) { ann ->
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 8.dp)) {
                    Box(Modifier.background(Theme.goldGradient, RoundedCornerShape(50)).padding(horizontal = 12.dp, vertical = 3.dp)) {
                        Text("v${ann.version}", color = Color(0.25f, 0.15f, 0f), fontWeight = FontWeight.Black, fontSize = 14.sp)
                    }
                    if (ann == CHANGELOG[0]) Text("  当前版本", color = Theme.gold, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.width(10.dp))
                    Box(Modifier.weight(1f).height(1.dp).background(Theme.gold.copy(alpha = 0.4f)))
                }
                for (item in ann.items) {
                    Row(Modifier.padding(vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(36.dp).background(Theme.gold.copy(alpha = 0.16f), CircleShape)
                            .border(1.dp, Theme.gold.copy(alpha = 0.55f), CircleShape), contentAlignment = Alignment.Center) {
                            Text(item.icon, fontSize = 17.sp)
                        }
                        Spacer(Modifier.width(12.dp))
                        Column {
                            Text(item.title, color = Theme.cream, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                            if (item.desc.isNotEmpty()) Text(item.desc, color = Theme.cream.copy(alpha = 0.7f), fontSize = 13.sp)
                        }
                    }
                }
            }
        }
        GoldButton("关闭", prominent = true, fontSize = 17f, modifier = Modifier.align(Alignment.CenterHorizontally).width(220.dp)) { onClose() }
    }
}

@Composable
fun RulesPanel(onClose: () -> Unit) {
    val sections = listOf(
        "基本规则" to listOf(
            "四人两队，对家为队友。两副牌共 108 张，每人 27 张。",
            "逆时针轮流出牌，下家在右手边；先出完者为头游，其后依次二游、三游、末游。",
            "红桃级牌是逢人配，可代替除大小王外的任意牌。",
            "牌型：单张、对子、三张、三带二、顺子、连对、钢板、炸弹、同花顺、天王炸。",
            "炸弹阶梯：4 炸 < 5 炸 < 同花顺 < 6 炸 < … < 天王炸。"
        ),
        "升级与进贡" to listOf(
            "头游队友二游升 3 级、三游升 2 级、末游升 1 级；从打 2 一路升到打 A，打 A 成功赢下整场。",
            "下一局末游向头游进贡最大牌，头游还贡一张小牌；双下时三游也向二游进贡。手握两张大王可抗贡。",
            "进贡者先出牌；全抗贡则头游先出。首局红桃 3 先出。"
        ),
        "操作小贴士" to listOf(
            "点选手牌或滑动选牌，点空白处取消选中；理牌后短按组合整组选，长按选单张。",
            "按住牌桌空白处，手牌变半透明、倒计时和操作按钮隐藏，松开恢复。",
            "花色按钮一键选同花顺，有同花顺时彩色金边、没有时灰色。",
            "每回合 15 秒，超时自动不出或系统帮出最小牌；无牌可管时点空白立即过牌。",
            "托管后 AI 代打，点中央大字或托管按钮取消。"
        )
    )
    PanelScaffold("游戏规则", onClose) {
        LazyColumn(Modifier.weight(1f)) {
            items(sections) { (title, lines) ->
                Text(title, color = Theme.goldLight, fontSize = 18.sp, fontWeight = FontWeight.Black,
                    modifier = Modifier.padding(top = 12.dp, bottom = 6.dp))
                for (line in lines) {
                    Row(Modifier.padding(vertical = 3.dp)) {
                        Text("◆ ", color = Theme.gold, fontSize = 10.sp, modifier = Modifier.padding(top = 4.dp))
                        Text(line, color = Theme.cream.copy(alpha = 0.92f), fontSize = 15.sp, lineHeight = 21.sp)
                    }
                }
            }
        }
        GoldButton("关闭", prominent = true, fontSize = 17f, modifier = Modifier.align(Alignment.CenterHorizontally).width(220.dp)) { onClose() }
    }
}

val TABLE_BGS = listOf(
    "square1" to "方桌·深蓝金边", "square2" to "方桌·翡翠茶馆", "square3" to "方桌·中国红", "square4" to "方桌·紫色星空",
    "oval1" to "椭圆·深蓝金边", "oval2" to "椭圆·翡翠茶馆", "oval3" to "椭圆·中国红", "oval4" to "椭圆·紫色星空",
    "classic" to "经典深蓝"
)
fun bgAsset(id: String): String? = when (id) {
    "square1" -> "TableBgSquare1.jpg"; "square2" -> "TableBgSquare2.jpg"
    "square3" -> "TableBgSquare3.jpg"; "square4" -> "TableBgSquare4.jpg"
    "oval1" -> "TableBgOval1.jpg"; "oval2" -> "TableBgOval2.jpg"
    "oval3" -> "TableBgOval3.jpg"; "oval4" -> "TableBgOval4.jpg"
    else -> null
}

@Composable
fun SettingsPanel(game: Game, onClose: () -> Unit) {
    val s = game.settings
    // 毛玻璃仿液态玻璃：半透明深蓝 + 高光边
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f)).clickable { onClose() },
        contentAlignment = Alignment.Center) {
        Column(
            Modifier.fillMaxWidth(0.62f).fillMaxHeight(0.92f).consumeTaps()
                .background(Color(0.10f, 0.18f, 0.34f, 0.72f), RoundedCornerShape(24.dp))
                .border(1.2.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = 0.55f), Color.White.copy(alpha = 0.12f))), RoundedCornerShape(24.dp))
                .verticalScroll(rememberScrollState())
                .padding(24.dp)
        ) {
            Text("设置", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Black)
            Spacer(Modifier.height(14.dp))
            @Composable
            fun toggleRow(label: String, value: Int, onChange: (Int) -> Unit) {
                Row(Modifier.fillMaxWidth().padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(label, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.weight(1f))
                    Switch(checked = value == 1, onCheckedChange = { onChange(if (it) 1 else 0); s.save(); Sound.click() },
                        colors = SwitchDefaults.colors(checkedThumbColor = Color.White, checkedTrackColor = Theme.gold))
                }
            }
            toggleRow("背景音乐", s.bgm) { s.bgm = it; Sound.setBGM(it == 1) }
            toggleRow("音效与语音", s.sfx) { s.sfx = it }
            toggleRow("震动", s.vib) { s.vib = it }
            toggleRow("帧率显示", s.fps) { s.fps = it }
            Row(Modifier.fillMaxWidth().padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("按钮大小 ${s.scale}%", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.width(16.dp))
                Slider(value = s.scale.toFloat(), onValueChange = { s.scale = it.toInt(); s.save() },
                    valueRange = 70f..130f, modifier = Modifier.weight(1f),
                    colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Theme.gold))
            }
            Spacer(Modifier.height(10.dp))
            Text("牌桌背景", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(8.dp))
            for (row in TABLE_BGS.chunked(3)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(bottom = 10.dp)) {
                    for ((id, name) in row) {
                        val selectedBg = s.tableBg == id
                        Column(
                            Modifier.weight(1f)
                                .border(if (selectedBg) 2.4.dp else 1.dp,
                                    if (selectedBg) Theme.gold else Color.White.copy(alpha = 0.35f), RoundedCornerShape(12.dp))
                                .clip(RoundedCornerShape(12.dp))
                                .clickable { s.tableBg = id; s.save(); Sound.click(); game.bump() }
                        ) {
                            val asset = bgAsset(id)
                            if (asset != null) {
                                val img = assetImage(asset)
                                if (img != null) Image(img, null, Modifier.fillMaxWidth().height(54.dp), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
                            } else {
                                Box(Modifier.fillMaxWidth().height(54.dp).background(Theme.tableGradient))
                            }
                            Text(name, color = Color.White, fontSize = 12.sp, textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.35f)).padding(vertical = 4.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            GoldButton("关闭", prominent = true, fontSize = 17f, modifier = Modifier.align(Alignment.CenterHorizontally).width(220.dp)) { onClose() }
        }
    }
}
