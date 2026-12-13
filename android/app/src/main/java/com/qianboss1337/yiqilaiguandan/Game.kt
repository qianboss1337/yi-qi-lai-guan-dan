package com.qianboss1337.yiqilaiguandan

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.*
import kotlin.math.min
import kotlin.math.pow
import kotlin.random.Random

enum class GameMode { QUICK, FULL }
enum class Screen { HOME, GAME }
enum class NetRole { NONE, HOST, GUEST }
enum class Phase { IDLE, DEALING, TRIBUTE, PLAYING, SETTLEMENT }

data class PlayRecord(val id: Int, val seat: Int, val cards: List<Card>, val combo: Combo?)
data class FxEvent(val id: Int, val kind: String, val text: String, val seat: Int)

object DealTiming {
    const val startDelay = 0.14; const val emitInterval = 0.024
    const val flightDuration = 0.38; const val emissions = 56
    const val settleStart = 1.86; const val settleEnd = 2.18
    const val levelStart = 2.14; const val firstMarkStart = 2.48
    const val total = 2.82
}

class Settings(ctx: Context) {
    private val p = ctx.getSharedPreferences("settings", Context.MODE_PRIVATE)
    var bgm by mutableIntStateOf(if (p.getBoolean("bgm", true)) 1 else 0)
    var sfx by mutableIntStateOf(if (p.getBoolean("sfx", true)) 1 else 0)
    var vib by mutableIntStateOf(if (p.getBoolean("vib", true)) 1 else 0)
    var fps by mutableIntStateOf(if (p.getBoolean("fps", false)) 1 else 0)
    var scale by mutableIntStateOf(p.getInt("scale", 100))
    var tableBg: String by mutableStateOf(p.getString("tableBg", "square1") ?: "square1")
    var nickname: String by mutableStateOf(p.getString("nickname", "") ?: "")
    var seenAnnouncement: String by mutableStateOf(p.getString("seenAnnouncement", "") ?: "")
    fun save() {
        p.edit().putBoolean("bgm", bgm == 1).putBoolean("sfx", sfx == 1)
            .putBoolean("vib", vib == 1).putBoolean("fps", fps == 1)
            .putInt("scale", scale).putString("tableBg", tableBg)
            .putString("nickname", nickname).putString("seenAnnouncement", seenAnnouncement).apply()
        Sound.bgmOn = bgm == 1; Sound.sfxOn = sfx == 1; Sound.vibOn = vib == 1
    }
}

class Game(ctx: Context) {
    // 只持有 applicationContext，避免 ViewModel 持有 Activity 泄漏
    val settings = Settings(ctx.applicationContext)
    var tick by mutableIntStateOf(0); private set
    fun bump() { tick++ }
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private var jobs = mutableListOf<Job>()
    /** App 切后台时冻结：倒计时/AI/发牌等定时任务暂停推进（v1.0.1）。 */
    @Volatile var paused = false
        private set
    private var pausedAtMs = 0L
    fun setPaused(on: Boolean) {
        if (paused == on) return
        paused = on
        if (on) {
            pausedAtMs = System.currentTimeMillis()
        } else {
            val delta = System.currentTimeMillis() - pausedAtMs
            if (phase == Phase.DEALING && dealStartedAt > 0) dealStartedAt += delta
            if (guestSnapAtMs > 0) guestSnapAtMs += delta
        }
    }
    private suspend fun awaitResumed() { while (paused) delay(100) }
    private fun later(ms: Long, block: () -> Unit) {
        jobs += scope.launch { delay(ms); awaitResumed(); block() }
    }
    private fun cancelJobs() { jobs.forEach { it.cancel() }; jobs.clear() }

    // screen 必须是 Compose 状态（v1.0.2 修点击进不去对局）：
    // 此前是普通 var，startGame 改了 screen 但 App 没读 tick、
    // 不触发重组，画面停在首页只有对局声音
    var screen by mutableStateOf(Screen.HOME)
    // 全部对局状态必须是 Compose 状态：强跳过模式下子组件
    // （SeatBadge/HandArea/BottomBar）参数是同一 Game 实例会被
    // 跳过重组，普通 var 变化不刷新——表现为座位牌数×0、
    // 手牌不显示、托管/一键理点了没反应（截图实测）
    var mode by mutableStateOf(GameMode.FULL)
    var phase by mutableStateOf(Phase.IDLE)
    var hands: List<List<Card>> by mutableStateOf(listOf(emptyList(), emptyList(), emptyList(), emptyList()))
    var selected: Set<Int> by mutableStateOf(emptySet())
    var currentSeat by mutableStateOf(0)
    var lastPlay: PlayRecord? by mutableStateOf(null)
    var tablePlays: Map<Int, PlayRecord> by mutableStateOf(emptyMap())
    var message by mutableStateOf("")
    var names by mutableStateOf(listOf("你", "大壮", "阿哲", "小花"))
    var avatars by mutableStateOf(listOf("AvatarSelf", "AvatarMale1", "AvatarMale2", "AvatarFemale1"))
    var teamLevelIdx by mutableStateOf(listOf(0, 0))
    var roundLevel by mutableStateOf(2)
    var finished: List<Int> by mutableStateOf(emptyList())
    var countdown by mutableStateOf(15)
    var trustee by mutableStateOf(false)
    var noBeat by mutableStateOf(false)
    var aiThinkingSeat by mutableStateOf(-1)
    var tributeNote by mutableStateOf("")
    var settlementTitle by mutableStateOf("")
    var settlementText by mutableStateOf("")
    var matchOver by mutableStateOf(false)
    var fx: FxEvent? by mutableStateOf(null)
    var bubble: Map<Int, String> by mutableStateOf(emptyMap())
    var grouped by mutableStateOf(false)
    var groupedGroups: List<List<Card>> by mutableStateOf(emptyList())
    var dealStartedAt by mutableStateOf(0L)
    var dealCounts by mutableStateOf(listOf(0, 0, 0, 0))
    var firstMarkSeat by mutableStateOf(-1)

    var netRole by mutableStateOf(NetRole.NONE)
    var netHumanSeats: Set<Int> by mutableStateOf(emptySet())
    var netTrusteeSeats: Set<Int> by mutableStateOf(emptySet())
    var netMySeat by mutableStateOf(0)
    var selfTestFast by mutableStateOf(false)
    var lan: LanManager? = null
    var onNetBroadcast: (() -> Unit)? = null
    /** 离房/解散/回首页时通知大厅层复位 hosting/started 等状态（v1.0.1）。 */
    var onRoomLeft: (() -> Unit)? = null
    private var netEventSeq = 0
    private var lastNetEvent: NetEvent? = null
    private var netVoiceSeq = 0
    private var recentNetVoices = mutableListOf<NetVoice>()
    private var guestLastEventSeq = 0
    private var guestLastVoiceSeq = 0
    private var guestDealSeq = -1
    private var dealSeqCounter = 0
    private var settlementInfo: NetSettlement? = null
    private var pendingGuestSnapshot: NetSnapshot? = null
    // 客人倒计时本地 tick 基准：最近快照的倒计时与到达时刻（v1.0.1）
    private var guestSnapCountdown = 15
    private var guestSnapAtMs = 0L
    private var guestTickJob: Job? = null

    private val levels = listOf(2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14)
    private val namePools = mapOf(
        1 to listOf("大壮", "铁牛", "老根", "大山", "石头", "虎子", "刚子", "大强", "雷子", "山哥", "老黑", "铁山", "洪亮", "大海"),
        2 to listOf("阿哲", "子轩", "明轩", "浩宇", "文博", "俊熙", "晨阳", "嘉言", "书航", "润泽", "天宇", "子睿", "景明", "怀远"),
        3 to listOf("小花", "小雪", "朵朵", "小月", "晴晴", "小雨", "甜甜", "小琳", "梦琪", "晓彤", "欣怡", "婉儿", "小桃", "灵儿")
    )
    private var lastFinish: List<Int>? = null
    private var bombCount = 0; private var passes = 0; private var jiefengSeat = -1
    private var recordSeq = 0; private var gameToken = 0; private var turnSeq = 0
    private var alarmSeats = mutableSetOf<Int>()
    private var hintIdx = 0; private var sfCycleSuit = -1; private var sfCycleIdx = 0
    private var lastPassKey = mutableMapOf<Int, String>()
    private var tributeEvents = listOf<Triple<Int, String, String>>()
    private var pendingLeader = 0; private var pendingNote = ""
    private var fxSeq = 0

    val isPlayerTurn get() = screen == Screen.GAME && phase == Phase.PLAYING && currentSeat == 0
    fun rankText(r: Int) = when (r) { 11 -> "J"; 12 -> "Q"; 13 -> "K"; 14 -> "A"; else -> "$r" }
    val levelText get() = "打 ${rankText(roundLevel)}"
    private fun cardName(c: Card) = if (c.joker == 2) "大王" else if (c.joker == 1) "小王" else c.suitText + c.rankText
    fun selectedCards() = hands[0].filter { selected.contains(it.id) }
    val canPlaySelected: Boolean get() {
        if (!isPlayerTurn || selected.isEmpty()) return false
        val info = Rules.analyze(selectedCards(), roundLevel) ?: return false
        val last = lastPlay
        return if (last != null && last.seat != 0 && last.combo != null) Rules.canBeat(info, last.combo) else true
    }

    fun startGame(m: GameMode) {
        // 还在联机房间时先离房/解散并复位大厅状态，避免残留（v1.0.1）
        if (netRole == NetRole.HOST) lan?.closeRoom()
        else if (netRole == NetRole.GUEST) lan?.leave()
        if (netRole != NetRole.NONE) onRoomLeft?.invoke()
        selfTestFast = false; netReset(); mode = m
        teamLevelIdx = listOf(0, 0); roundLevel = levels[0]; lastFinish = null
        matchOver = false; trustee = false; randomizeAINames()
        screen = Screen.GAME; Sound.setBGM(settings.bgm == 1)
        scheduleStartRound(true); bump()
    }
    fun restartRound() {
        if (netRole == NetRole.GUEST) { message = "只有房主可以重开本局"; bump(); return }
        trustee = false; matchOver = false; screen = Screen.GAME; scheduleStartRound(true); bump()
    }
    fun playAgainQuick() { if (mode == GameMode.QUICK && netRole == NetRole.NONE) startGame(GameMode.QUICK) }
    fun nextRound() {
        if (netRole == NetRole.GUEST) { message = if (mode == GameMode.QUICK) "等待房主结束房间" else "等待房主开始下一局"; bump(); return }
        if (mode == GameMode.QUICK) { if (netRole == NetRole.HOST) lan?.closeRoom(); goHome(); return }
        if (matchOver) {
            teamLevelIdx = listOf(0, 0); roundLevel = levels[0]; lastFinish = null
            matchOver = false; trustee = false; randomizeAINames(); screen = Screen.GAME
            scheduleStartRound(true); bump(); return
        }
        screen = Screen.GAME; scheduleStartRound(false); bump()
    }
    /**
     * 回首页统一完整清理（v1.0.1）：房主解散房间、客人离开房间，
     * 本地对局状态全部复位，并通知大厅层复位 hosting/started，
     * 不再有离房后状态残留（此前客人 goHome 直接 return 不清理）。
     */
    fun goHome() {
        if (netRole == NetRole.HOST) lan?.closeRoom()
        else if (netRole == NetRole.GUEST) lan?.leave()
        resetToHome()
    }
    fun forceHome() { // 联机结束（房主解散/断线重连失败）回首页
        resetToHome()
    }
    private fun resetToHome() {
        gameToken++; turnSeq++; cancelJobs(); netReset()
        trustee = false; selfTestFast = false; pendingGuestSnapshot = null
        phase = Phase.IDLE; screen = Screen.HOME; selected = emptySet()
        fx = null; bubble = emptyMap(); noBeat = false; aiThinkingSeat = -1
        firstMarkSeat = -1; dealCounts = listOf(0, 0, 0, 0)
        grouped = false; groupedGroups = emptyList()
        hands = listOf(emptyList(), emptyList(), emptyList(), emptyList())
        tablePlays = emptyMap(); lastPlay = null; finished = emptyList()
        currentSeat = 0; countdown = 15; message = ""; tributeNote = ""
        settlementTitle = ""; settlementText = ""; matchOver = false
        settlementInfo = null; lastFinish = null
        onRoomLeft?.invoke()
        bump()
    }
    /** ViewModel 销毁时调用：离房并停掉所有定时任务。 */
    fun dispose() {
        if (netRole == NetRole.HOST) lan?.closeRoom()
        else if (netRole == NetRole.GUEST) lan?.leave()
        gameToken++; turnSeq++; cancelJobs(); guestTickJob?.cancel()
        scope.cancel()
    }
    private fun randomizeAINames() {
        val n = names.toMutableList()
        if (netRole == NetRole.NONE) n[0] = "你"
        for (seat in 1..3) {
            if (netHumanSeats.contains(seat)) continue
            val pool = namePools[seat] ?: continue
            var choices = pool.filter { it != names[seat] }; if (choices.isEmpty()) choices = pool
            n[seat] = choices.random()
        }
        names = n
        if (netRole != NetRole.NONE) return
        val males = listOf("AvatarMale1", "AvatarMale2").shuffled()
        avatars = listOf("AvatarSelf", males[0], males[1], listOf("AvatarFemale1", "AvatarFemale2").random())
    }
    private fun scheduleStartRound(first: Boolean) {
        phase = Phase.IDLE; bump()
        scope.launch { delay(16); if (screen == Screen.GAME && phase == Phase.IDLE) startRound(first) }
    }
    private fun startRound(first: Boolean) {
        gameToken++; turnSeq++; cancelJobs()
        val deck = Rules.makeDeck().shuffled() // 真随机
        val nh = MutableList(4) { mutableListOf<Card>() }
        deck.forEachIndexed { i, c -> nh[i % 4].add(c) }
        hands = nh.map { Rules.sortedHand(it, roundLevel) }
        finished = emptyList(); tablePlays = emptyMap(); lastPlay = null; selected = emptySet()
        passes = 0; jiefengSeat = -1; bombCount = 0; hintIdx = 0; sfCycleSuit = -1; sfCycleIdx = 0
        lastPassKey.clear(); grouped = false; groupedGroups = emptyList(); alarmSeats.clear()
        fx = null; bubble = emptyMap(); tributeNote = ""; tributeEvents = emptyList(); countdown = 15
        val leader: Int; val note: String
        if (first || lastFinish == null) { leader = findHearts3(); note = "红桃 3 先出" }
        else { val r = doTribute(); leader = r.first; note = r.second; tributeNote = r.second }
        dealSeqCounter++; settlementInfo = null; pendingLeader = leader; pendingNote = note
        currentSeat = leader; firstMarkSeat = leader; dealCounts = listOf(0, 0, 0, 0)
        dealStartedAt = System.currentTimeMillis(); phase = Phase.DEALING; message = "发牌中…"
        val token = gameToken
        for (emission in 0 until DealTiming.emissions step 8) {
            val emitAt = ((DealTiming.startDelay + emission * DealTiming.emitInterval) * 1000).toLong()
            later(emitAt) { if (gameToken == token && phase == Phase.DEALING) Sound.dealWhoosh() }
            later(emitAt + (DealTiming.flightDuration * 1000).toLong()) { if (gameToken == token && phase == Phase.DEALING) Sound.dealLand() }
        }
        for (round in 0 until 7) {
            val landAt = ((DealTiming.startDelay + (round * 8 + 7) * DealTiming.emitInterval + DealTiming.flightDuration) * 1000).toLong()
            val count = min(27, (round + 1) * 4)
            later(landAt) { if (gameToken == token && phase == Phase.DEALING) { dealCounts = listOf(count, count, count, count); bump() } }
        }
        later(if (selfTestFast) 600 else (DealTiming.total * 1000).toLong()) { if (gameToken == token) finishDeal() }
        bump(); netBroadcast()
    }
    private fun finishDeal() {
        if (phase != Phase.DEALING) return
        if (!selfTestFast) {
            val elapsed = (System.currentTimeMillis() - dealStartedAt) / 1000.0
            if (elapsed < DealTiming.total - 0.02) {
                val token = gameToken
                later(((DealTiming.total - elapsed) * 1000).toLong()) { if (gameToken == token) finishDeal() }
                return
            }
        }
        dealCounts = hands.map { it.size }
        val leader = pendingLeader; val note = pendingNote
        message = (if (note.isEmpty()) "" else "$note · ") + "${names[leader]} 先出牌。本局打 ${rankText(roundLevel)}，红桃 ${rankText(roundLevel)} 是逢人配。"
        if (tributeEvents.isNotEmpty()) {
            phase = Phase.TRIBUTE
            val events = tributeEvents; tributeEvents = emptyList()
            for (ev in events) speak(ev.first, ev.second)
            val token = gameToken
            later(if (selfTestFast) 300 else 1600) { if (gameToken == token && phase == Phase.TRIBUTE) beginPlaying(leader) }
            bump(); netBroadcast()
        } else beginPlaying(leader)
    }
    private fun beginPlaying(leader: Int) {
        phase = Phase.PLAYING
        val greets = listOf("greet1" to "来吧", "greet2" to "这把我赢定了", "greet3" to "手下留情", "greet4" to "我牌不错哦")
        if (Random.nextDouble() < 0.85) { val g = greets.random(); speak(leader, g.first); setBubble(leader, g.second) }
        if (Random.nextDouble() < 0.5) {
            val seat = (0..3).filter { it != leader }.random(); val g = greets.random()
            speak(seat, g.first); setBubble(seat, g.second)
        }
        beginTurn(leader)
    }
    private fun findHearts3(): Int { for (s in 0..3) if (hands[s].any { it.suit == 1 && it.rank == 3 }) return s; return 0 }
    /**
     * 进贡/还贡/抗贡（v1.0.1 规则修正，与 iOS 同步）：
     * 单贡末游贡头游；双下双贡，两张贡牌大的给头游、小的给二游，
     * 给头游进贡者先出；抗贡看进贡方合计大王数（双下两人合计
     * 2 张大王即抗贡），抗贡后头游先出。还贡优先 ≤10 的普通牌
     * （不含级牌/王/逢人配），没有则还最小的非王非逢人配牌。
     */
    private fun doTribute(): Pair<Int, String> {
        val f = lastFinish ?: return findHearts3() to "红桃 3 先出"
        if (f.size != 4) return findHearts3() to "红桃 3 先出"
        val doubleTribute = f[1] % 2 == f[0] % 2
        val givers = if (doubleTribute) listOf(f[3], f[2]) else listOf(f[3])
        val notes = mutableListOf<String>(); val events = mutableListOf<Triple<Int, String, String>>()
        val mh = hands.map { it.toMutableList() }.toMutableList()
        // 抗贡：进贡方合计持有 2 张大王（单贡看末游本人，双贡合计）
        val bigJokers = givers.sumOf { g -> mh[g].count { it.joker == 2 } }
        if (bigJokers >= 2) {
            for (g in givers) {
                notes += "${names[g]} 抗贡"; events += Triple(g, "kang", "抗贡了")
            }
            tributeEvents = events
            return f[0] to (notes.joinToString("；") + "。")
        }
        // 先定每位进贡者的贡牌（最大非逢人配），双贡按大小分配
        val gifts = givers.mapNotNull { giver ->
            mh[giver].filter { !it.isWild(roundLevel) }
                .maxByOrNull { Rules.strength(it, roundLevel) }
                ?.let { giver to it }
        }
        if (gifts.isEmpty()) return f[0] to ""
        val assignments: List<Triple<Int, Int, Card>> = if (doubleTribute && gifts.size == 2) {
            // 大的给头游、小的给二游；同大时末游的给头游
            val sorted = gifts.sortedWith(
                compareByDescending<Pair<Int, Card>> { Rules.strength(it.second, roundLevel) }
                    .thenBy { if (it.first == f[3]) 0 else 1 }
            )
            listOf(
                Triple(sorted[0].first, f[0], sorted[0].second),
                Triple(sorted[1].first, f[1], sorted[1].second)
            )
        } else {
            gifts.map { (giver, gift) -> Triple(giver, f[0], gift) }
        }
        var leader = f[0]
        for ((giver, recv, gift) in assignments) {
            mh[giver].remove(gift)
            // 还贡：在收到贡牌之前的手牌里选，不能把贡牌原样退回
            val back = mh[recv].filter {
                it.joker == 0 && !it.isWild(roundLevel) && it.rank != roundLevel && it.rank <= 10
            }.minByOrNull { Rules.strength(it, roundLevel) }
                ?: mh[recv].filter { it.joker == 0 && !it.isWild(roundLevel) }
                    .minByOrNull { Rules.strength(it, roundLevel) }
            mh[recv].add(gift); events += Triple(giver, "trib1", "进贡给你")
            if (back != null) { mh[recv].remove(back); mh[giver].add(back); events += Triple(recv, "trib2", "还贡给你") }
            mh[giver] = Rules.sortedHand(mh[giver], roundLevel).toMutableList()
            mh[recv] = Rules.sortedHand(mh[recv], roundLevel).toMutableList()
            notes += "${names[giver]} 进贡 ${cardName(gift)} 给 ${names[recv]}"
            if (recv == f[0]) leader = giver // 给头游进贡者先出
        }
        hands = mh; tributeEvents = events
        return leader to (notes.joinToString("；") + "。")
    }
    private fun aliveSeats() = (0..3).filter { !finished.contains(it) }
    private fun nextAlive(seat: Int): Int { var n = seat; do { n = (n + 3) % 4 } while (finished.contains(n)); return n } // 逆时针
    private fun beginTurn(seat: Int) {
        currentSeat = seat; turnSeq++; countdown = 15; aiThinkingSeat = -1; noBeat = false
        armCountdown()
        val remoteWaiting = netRole == NetRole.HOST && seat != 0 && netHumanSeats.contains(seat) && !netTrusteeSeats.contains(seat)
        if (!remoteWaiting && (seat != 0 || trustee)) scheduleAI(seat)
        else if (seat == 0 && !trustee) checkNoBeat()
        bump(); netBroadcast()
    }
    private fun checkNoBeat() {
        if (phase != Phase.PLAYING || currentSeat != 0 || trustee) return
        val last = lastPlay ?: return; if (last.seat == 0) return
        val combo = last.combo ?: return
        if (AI.hint(hands[0], combo, roundLevel).isEmpty()) { selected = emptySet(); noBeat = true }
    }
    fun noBeatPassNow() {
        if (!noBeat || !isPlayerTurn || trustee) return
        noBeat = false; selected = emptySet()
        if (netRole == NetRole.GUEST) { lan?.sendPass(); bump(); return }
        doPass(0)
    }
    private fun armCountdown() {
        val token = gameToken; val turn = turnSeq
        jobs += scope.launch {
            while (true) {
                // 每秒 tick，后台期间冻结不推进（v1.0.1）
                var waited = 0L
                while (waited < 1000) {
                    delay(100)
                    if (!paused) waited += 100
                    if (gameToken != token || turnSeq != turn || phase != Phase.PLAYING) return@launch
                }
                countdown--; bump(); netBroadcast()
                if (countdown == 5) maybeUrge()
                if (countdown <= 0) { onCountdownTimeout(); break }
            }
        }
    }
    /** 重置当前回合倒计时为 15 秒并重新计时（取消托管/重连时）。 */
    private fun resetCountdown() {
        countdown = 15; turnSeq++; armCountdown()
    }
    private fun maybeUrge() {
        if (Random.nextDouble() >= 0.45) return
        val others = aliveSeats().filter { it != currentSeat }; if (others.isEmpty()) return
        val seat = others.random()
        val u = listOf("urge1" to "快点呀", "urge2" to "想好了没", "urge3" to "别磨蹭了").random()
        speak(seat, u.first); setBubble(seat, u.second); bump()
    }
    /**
     * 超时领出选牌（v1.0.1）：不拆炸弹，优先最小的非炸弹散牌单张；
     * 能一手走完直接走完；没有散牌时取非炸弹组合里的最小单张；
     * 只剩炸弹时整组出最小的炸弹，不拆。
     */
    private fun timeoutLeadCards(hand: List<Card>): List<Card>? {
        if (hand.isEmpty()) return null
        if (Rules.analyze(hand, roundLevel) != null) return hand
        val groups = AI.groupHand(hand, roundLevel)
        val scatter = groups.filter { it.size == 1 }.flatten()
        if (scatter.isNotEmpty()) {
            return listOf(scatter.minByOrNull { Rules.strength(it, roundLevel) }!!)
        }
        val nonBombGroups = groups.filter {
            val info = Rules.analyze(it, roundLevel)
            info != null && !info.isBombClass
        }
        if (nonBombGroups.isNotEmpty()) {
            val card = nonBombGroups.flatten()
                .minByOrNull { Rules.strength(it, roundLevel) }!!
            return listOf(card)
        }
        // 只剩炸弹类组合：整组出最小的一组
        return groups.minByOrNull {
            val info = Rules.analyze(it, roundLevel)
            (info?.bombPower ?: 0.0) * 1000 + (info?.main ?: 0)
        }
    }
    private fun onCountdownTimeout() {
        if (phase != Phase.PLAYING || netRole == NetRole.GUEST) return
        val seat = currentSeat
        if (seat == 0 && trustee) return
        if (netRole == NetRole.HOST && seat != 0 && (!netHumanSeats.contains(seat) || netTrusteeSeats.contains(seat))) return
        val last = lastPlay
        if (last != null && last.seat != seat) {
            selected = emptySet(); doPass(seat)
            message = if (seat == 0) "考虑超时，自动不出" else "${names[seat]} 考虑超时，自动不出"
            bump(); netBroadcast()
        } else {
            val smallest = timeoutLeadCards(hands[seat])
            if (smallest != null) {
                selected = emptySet(); doPlay(seat, smallest)
                message = if (seat == 0) "考虑超时，系统帮你出了最小的牌" else "${names[seat]} 考虑超时，系统帮出最小的牌"
                bump(); netBroadcast()
            }
        }
    }
    private fun scheduleAI(seat: Int) {
        val token = gameToken; val turn = turnSeq
        val hand = hands[seat]; val partner = (seat + 2) % 4
        val partnerRemaining = if (finished.contains(partner)) 0 else hands[partner].size
        val lastSeat = lastPlay?.seat ?: -1
        val lastCombo = if (lastPlay != null && lastPlay!!.seat != seat) lastPlay!!.combo else null
        val opponents = listOf((seat + 1) % 4, (seat + 3) % 4).filter { !finished.contains(it) }
        val opponentMin = opponents.minOfOrNull { hands[it].size } ?: 27
        val level = roundLevel
        val complexity = hand.size / 27.0 + (if (lastCombo == null) 0.35 else if (lastCombo.isBombClass) 0.55 else 0.15) +
            (if (opponentMin <= 2 || partnerRemaining <= 2) 0.2 else 0.0)
        val budget = if (selfTestFast) Random.nextDouble(0.12, 0.3)
            else min(2.5, maxOf(1.2, 1.05 + complexity * 0.9 + Random.nextDouble(0.0, 0.25)))
        val deadline = System.currentTimeMillis() + (budget * 1000).toLong()
        aiThinkingSeat = seat; bump()
        jobs += scope.launch {
            val decision = withContext(Dispatchers.Default) {
                AI.decide(hand, lastCombo, level, lastSeat == partner, partnerRemaining, opponentMin, deadline)
            }
            awaitResumed()
            if (gameToken != token || turnSeq != turn || phase != Phase.PLAYING || currentSeat != seat) return@launch
            aiThinkingSeat = -1
            if (seat == 0 && !trustee) { bump(); return@launch }
            if (netRole == NetRole.HOST && seat != 0 && netHumanSeats.contains(seat) && !netTrusteeSeats.contains(seat)) { bump(); return@launch }
            if (decision.cards != null) doPlay(seat, decision.cards) else doPass(seat)
        }
    }
    private fun removeCards(seat: Int, cards: List<Card>) {
        val before = hands[seat].size; val ids = cards.map { it.id }.toSet()
        val mh = hands.toMutableList(); mh[seat] = mh[seat].filter { !ids.contains(it.id) }; hands = mh
        if (before > 10 && hands[seat].size <= 10 && hands[seat].isNotEmpty() && !alarmSeats.contains(seat)) {
            alarmSeats += seat; Sound.alarm()
        }
        if (seat == 0 && grouped) {
            groupedGroups = AI.groupHand(hands[0], roundLevel)
            val m2 = hands.toMutableList(); m2[0] = groupedGroups.flatten(); hands = m2
        }
    }
    private fun doPlay(seat: Int, cards: List<Card>) {
        if (phase != Phase.PLAYING) return
        val info = Rules.analyze(cards, roundLevel) ?: return
        aiThinkingSeat = -1; firstMarkSeat = -1; turnSeq++
        val prevLast = lastPlay; val wasBeat = prevLast != null && prevLast.seat != seat
        val remaining = hands[seat].size - cards.size
        val isFirstFinish = remaining == 0 && finished.isEmpty()
        if (info.isBombClass) bombCount++
        Sound.playCards()
        if (info.type == ComboType.bomb || info.type == ComboType.jokerBomb) Sound.bomb()
        showFx(info, cards, seat)
        var bubbleText = playSpeechText(info, cards)
        val wasJiefeng = jiefengSeat == seat && !wasBeat
        if (wasJiefeng) { speak(seat, "jiefeng"); bubbleText = "接风，$bubbleText"; jiefengSeat = -1 }
        else if (wasBeat && !info.isBombClass && Random.nextDouble() < 0.38) {
            val p = listOf("dani" to "大你", "yashang" to "压上", "guanshang" to "管上", "pressx1" to "拿下", "pressx2" to "跟上了", "pressx3" to "压死你").random()
            speak(seat, p.first); bubbleText = "${p.second}，$bubbleText"
        }
        speak(seat, voiceKey(info, cards))
        when {
            remaining == 0 -> { speak(seat, "wochuwanle"); bubbleText += "，我出完了"
                if (isFirstFinish) { speak(seat, "touyou"); bubbleText += "，头游！" } }
            remaining == 1 -> { speak(seat, "sheng1"); bubbleText += "，还剩一张" }
            remaining == 2 -> { speak(seat, "sheng2"); bubbleText += "，还剩两张" }
            remaining == 3 -> { speak(seat, "sheng3"); bubbleText += "，还剩三张" }
        }
        setBubble(seat, bubbleText)
        if (info.type == ComboType.bomb && Random.nextDouble() < 0.6) {
            val t = listOf("btaunt1" to "炸你没商量", "btaunt2" to "吃我一炸").random(); speak(seat, t.first)
        }
        if (info.type == ComboType.sflush && Random.nextDouble() < 0.6) speak(seat, "sftaunt")
        if (info.type == ComboType.jokerBomb) speak(seat, "twtaunt")
        if (info.isBombClass && prevLast != null && prevLast.seat != seat && !finished.contains(prevLast.seat) && Random.nextDouble() < 0.55) {
            val l = listOf("bombed1" to "哎哟", "bombed2" to "好大的炸弹").random(); speak(prevLast.seat, l.first)
        }
        removeCards(seat, cards); recordSeq++
        val record = PlayRecord(recordSeq, seat, cards, info)
        lastPlay = record; tablePlays = tablePlays + (seat to record); passes = 0
        if (seat == 0) selected = emptySet()
        hintIdx = 0
        if (hands[seat].isEmpty() && !finished.contains(seat)) {
            finished = finished + seat
            message = "${names[seat]} 出完牌，获得第 ${finished.size} 名！"
            val mate = (seat + 2) % 4
            if (!finished.contains(mate) && Random.nextDouble() < 0.6) {
                val l = listOf("mate1" to "干得漂亮", "mate2" to "好配合").random(); speak(mate, l.first)
            }
        } else message = "${names[seat]} 出了 ${info.name}（${cards.size} 张）"
        netEventSeq++
        lastNetEvent = NetEvent(netEventSeq, "play", seat, cards.map { it.id }, bubbleText)
        advance(seat)
    }
    private fun doPass(seat: Int) {
        if (phase != Phase.PLAYING) return
        val last = lastPlay ?: return; if (last.seat == seat) return
        aiThinkingSeat = -1; firstMarkSeat = -1; turnSeq++; recordSeq++
        tablePlays = tablePlays + (seat to PlayRecord(recordSeq, seat, emptyList(), null)); passes++
        Sound.passKnock()
        val cannotBeat = last.combo?.let { AI.hint(hands[seat], it, roundLevel).isEmpty() } ?: false
        val pool = if (cannotBeat) listOf("yaobuqi" to "要不起", "yaobuqi" to "要不起", "yaobuqi" to "要不起", "guo" to "过", "guanbushang" to "管不上", "buchu" to "不出", "passx1" to "让给你", "passx2" to "我不要")
            else listOf("buchu" to "不出", "guo" to "过", "guole" to "过了", "bugen" to "不跟", "guanbushang" to "管不上", "yaobuqi" to "要不起", "passx1" to "让给你", "passx2" to "我不要", "passx3" to "你先走")
        var pick = pool.random()
        if (pick.first == lastPassKey[seat]) { val alt = pool.filter { it.first != pick.first }; if (alt.isNotEmpty()) pick = alt.random() }
        lastPassKey[seat] = pick.first; hintIdx = 0
        speak(seat, pick.first); setBubble(seat, pick.second)
        message = "${names[seat]} 不出"
        netEventSeq++; lastNetEvent = NetEvent(netEventSeq, "pass", seat, emptyList(), pick.second)
        advance(seat)
    }
    private fun advance(fromSeat: Int) {
        if (checkRoundEnd()) { bump(); netBroadcast(); return }
        val last = lastPlay
        if (last == null) { beginTurn(nextAlive(fromSeat)); return }
        val activeCount = aliveSeats().size
        val needPasses = if (finished.contains(last.seat)) activeCount else activeCount - 1
        if (passes >= needPasses) {
            // 接风（v1.0.1）：赢家已出完且其余全不出时，由其对家
            // 接风领出（不是逆时针下一家）；对家也已出完才顺延下一家
            val partner = (last.seat + 2) % 4
            val leader = when {
                !finished.contains(last.seat) -> last.seat
                !finished.contains(partner) -> partner
                else -> nextAlive(last.seat)
            }
            if (finished.contains(last.seat) && leader == partner) jiefengSeat = leader
            tablePlays = emptyMap(); lastPlay = null; passes = 0
            message = "新的一轮，${names[leader]} 先出"
            beginTurn(leader); return
        }
        var next = nextAlive(fromSeat)
        if (next == last.seat && passes > 0) next = nextAlive(next)
        beginTurn(next)
    }
    private fun checkRoundEnd(): Boolean {
        if (finished.size >= 3) {
            aliveSeats().firstOrNull()?.let { finished = finished + it }
            settle(); return true
        }
        if (finished.size == 2 && finished[0] % 2 == finished[1] % 2) {
            finished = finished + aliveSeats(); settle(); return true
        }
        return false
    }
    private fun settle() {
        turnSeq++
        val f = finished; if (f.size != 4) return
        lastFinish = f
        val winTeam = f[0] % 2
        val partnerRank = f.indexOf((f[0] + 2) % 4) + 1
        var up = when (partnerRank) { 2 -> 3; 3 -> 2; else -> 1 }
        var matchWin = false
        if (teamLevelIdx[winTeam] >= levels.size - 1) {
            if (partnerRank != 4) matchWin = true else up = 0
        }
        if (!matchWin) {
            val t = teamLevelIdx.toMutableList()
            t[winTeam] = min(levels.size - 1, t[winTeam] + up); teamLevelIdx = t
        }
        roundLevel = levels[teamLevelIdx[winTeam]]; matchOver = matchWin
        val mult = min(32, 2.0.pow(bombCount.toDouble()).toInt())
        val rankNames = listOf("头游", "二游", "三游", "末游")
        val rankLine = f.mapIndexed { i, seat -> "${rankNames[i]} ${names[seat]}${if (seat % 2 == 0) "（我方）" else "（对方）"}" }.joinToString(" · ")
        if (matchWin) {
            settlementTitle = "🏆 ${if (winTeam == 0) "我方" else "对方"} 赢下整场！"
            settlementText = "打 A 成功，全场结束。点击下一局重新从打 2 开始。"
        } else {
            settlementTitle = if (winTeam == 0) "我方获胜" else "对方获胜"
            settlementText = "${if (winTeam == 0) "我方" else "对方"}头游，队友第 $partnerRank 名，升 $up 级。下一局打 ${rankText(roundLevel)}。"
        }
        settlementText += " 本局倍数 ×$mult（炸弹 $bombCount 个）。\n$rankLine"
        if (mode == GameMode.QUICK) {
            val ending = if (netRole == NetRole.NONE) "点「再来一局」直接重开，或回到首页。" else "点下面按钮回首页看结果。"
            settlementText = "快速一局结果：${if (winTeam == 0) "我方获胜" else "对方获胜"} · 头游 ${names[f[0]]} · ${if (winTeam == 0) "我方" else "对方"}升 $up 级。快速一局到此结束，$ending\n$rankLine"
        }
        message = settlementTitle
        settlementInfo = NetSettlement(f, winTeam, partnerRank, up, matchWin, bombCount, roundLevel)
        if (winTeam == 0) Sound.win() else Sound.lose()
        if (partnerRank == 2) { speak(f[0], "winsk"); setBubble(f[0], "双扣大胜") }
        else {
            val l = listOf("yinglapiaoliang" to "赢啦，漂亮", "womenyingla" to "我们赢啦", "win2" to "拿下这一局").random()
            speak(f[0], l.first); setBubble(f[0], l.second)
        }
        val loser = f.firstOrNull { it % 2 != winTeam }
        if (loser != null && Random.nextDouble() < 0.85) {
            val l = when {
                partnerRank == 2 -> "losesk" to "被双扣了"
                partnerRank == 4 -> "baoji" to "还好保住了"
                else -> listOf("lose1" to "这把输了", "lose2" to "下局翻盘").random()
            }
            speak(loser, l.first)
        }
        val token = gameToken
        later(if (selfTestFast) 250 else 650) {
            if (gameToken == token) { phase = Phase.SETTLEMENT; bump(); netBroadcast() }
        }
        bump(); netBroadcast()
    }
    private fun showFx(info: Combo, cards: List<Card>, seat: Int) {
        val kind: String; val word: String
        when (info.type) {
            ComboType.bomb -> { kind = "bomb"; word = playSpeechText(info, cards).replace("！", "") }
            ComboType.jokerBomb -> { kind = "jokerBomb"; word = "天王炸" }
            ComboType.sflush -> { kind = "sflush"; word = "同花顺"; Sound.sflush() }
            ComboType.straight -> { kind = "straight"; word = "顺子"; Sound.straight() }
            ComboType.trioSeq -> { kind = "trioSeq"; word = "钢板"; Sound.steel() }
            ComboType.pairSeq -> { kind = "pairSeq"; word = "三连对"; Sound.pairSeq() }
            else -> return
        }
        fxSeq++; val ev = FxEvent(fxSeq, kind, word, seat); fx = ev
        val token = gameToken
        later(1250) { if (gameToken == token && fx?.id == ev.id) { fx = null; bump() } }
    }
    private fun setBubble(seat: Int, text: String) {
        bubble = bubble + (seat to text)
        val token = gameToken
        later(2200) { if (gameToken == token && bubble[seat] == text) { bubble = bubble - seat; bump() } }
    }
    private fun speak(seat: Int, key: String) {
        Sound.speak(seat, key)
        if (netRole == NetRole.HOST) {
            netVoiceSeq++; recentNetVoices += NetVoice(netVoiceSeq, seat, key)
            if (recentNetVoices.size > 24) recentNetVoices = recentNetVoices.takeLast(24).toMutableList()
        }
    }
    private fun faceSpeak(rank: Int) = when (rank) {
        2 -> "二"; 3 -> "三"; 4 -> "四"; 5 -> "五"; 6 -> "六"; 7 -> "七"; 8 -> "八"
        9 -> "九"; 10 -> "十"; 11 -> "勾"; 12 -> "圈"; 13 -> "凯"; 14 -> "尖"; else -> "$rank"
    }
    private fun mainFaceSpeak(info: Combo) = when (info.main) {
        100 -> "大王"; 99 -> "小王"; 90 -> faceSpeak(roundLevel); else -> faceSpeak(info.main)
    }
    private fun playSpeechText(info: Combo, cards: List<Card>): String = when (info.type) {
        ComboType.single -> mainFaceSpeak(info)
        ComboType.pair -> "对" + mainFaceSpeak(info)
        ComboType.trio -> "三张" + mainFaceSpeak(info)
        ComboType.full -> "三带二"; ComboType.straight -> "顺子"
        ComboType.pairSeq -> "连对"; ComboType.trioSeq -> "钢板"
        ComboType.bomb -> (mapOf(4 to "四", 5 to "五", 6 to "六", 7 to "七", 8 to "八", 9 to "九", 10 to "十")[cards.size] ?: "${cards.size}") + "张炸弹！"
        ComboType.sflush -> "同花顺！"; ComboType.jokerBomb -> "天王炸！"
    }
    private fun voiceKey(info: Combo, cards: List<Card>): String = when (info.type) {
        ComboType.single, ComboType.pair, ComboType.trio -> {
            val prefix = when (info.type) { ComboType.single -> "s"; ComboType.pair -> "p"; else -> "t" }
            when (info.main) {
                100 -> "sDW"; 99 -> "sXW"; 90 -> prefix + rankText(roundLevel); else -> prefix + rankText(info.main)
            }
        }
        ComboType.full -> "sandaier"; ComboType.straight -> "shunzi"
        ComboType.pairSeq -> "liandui"; ComboType.trioSeq -> "gangban"
        ComboType.bomb -> if (cards.size in 4..10) "zha${cards.size}" else "zhadan"
        ComboType.sflush -> "tonghuashun"; ComboType.jokerBomb -> "tianwangzha"
    }

    // 玩家操作
    /** 手牌可操作：对局中、未托管、自己未出完（发牌/进贡期禁用，v1.0.1）。 */
    private val handOperable get() =
        phase == Phase.PLAYING && !trustee && !finished.contains(0)
    fun toggleSelect(card: Card) {
        if (!handOperable) return
        if (hands[0].none { it.id == card.id }) return
        Sound.click()
        selected = if (selected.contains(card.id)) selected - card.id else selected + card.id
        hintIdx = 0; bump()
    }
    fun slideSelect(cards: List<Card>, select: Boolean) {
        if (!handOperable) return
        val ids = cards.map { it.id }.toSet().intersect(hands[0].map { it.id }.toSet())
        if (ids.isEmpty()) return
        if (select) { if (selected.containsAll(ids)) return; selected = selected + ids }
        else { if (selected.intersect(ids).isEmpty()) return; selected = selected - ids }
        Sound.click(); Sound.haptic(); hintIdx = 0; bump()
    }
    fun selectOnlyInGroup(group: List<Card>, card: Card) {
        if (!handOperable) return
        val gids = group.map { it.id }.toSet(); if (!gids.contains(card.id)) return
        selected = (selected - gids) + card.id
        Sound.click(); Sound.haptic(); hintIdx = 0; bump()
    }
    fun toggleSelectGroup(cards: List<Card>) {
        if (!handOperable) return
        val ids = cards.map { it.id }.toSet()
        selected = if (selected.containsAll(ids)) selected - ids else selected + ids
        Sound.click(); hintIdx = 0; bump()
    }
    /** 理牌滑动选列：整组批量选中/取消（v1.0.1）。 */
    fun slideSelectGroups(groups: List<List<Card>>, select: Boolean) {
        if (!handOperable) return
        val ids = groups.flatten().map { it.id }.toSet()
            .intersect(hands[0].map { it.id }.toSet())
        if (ids.isEmpty()) return
        if (select) { if (selected.containsAll(ids)) return; selected = selected + ids }
        else { if (selected.intersect(ids).isEmpty()) return; selected = selected - ids }
        Sound.click(); Sound.haptic(); hintIdx = 0; bump()
    }
    fun clearSelection() { selected = emptySet(); hintIdx = 0; bump() }
    fun selectCards(cards: List<Card>) {
        selected = cards.map { it.id }.toSet().intersect(hands[0].map { it.id }.toSet()); bump()
    }
    fun playSelected() {
        if (!isPlayerTurn || trustee) return
        val cs = selectedCards()
        if (cs.isEmpty()) { Sound.error(); message = "先点选手牌，再出牌"; bump(); return }
        val info = Rules.analyze(cs, roundLevel)
        if (info == null) { Sound.error(); message = "这不是合法牌型，换一组合试试"; bump(); return }
        val last = lastPlay
        if (last != null && last.seat != 0 && last.combo != null && !Rules.canBeat(info, last.combo)) {
            Sound.error(); message = "管不住 ${names[last.seat]} 的${last.combo.name}，换大一点的牌或点「不出」"; bump(); return
        }
        Sound.click()
        if (netRole == NetRole.GUEST) {
            lan?.sendPlay(cs.map { it.id }); selected = emptySet(); noBeat = false
            message = "已出牌，等待主机确认…"; bump(); return
        }
        doPlay(0, cs)
    }
    fun pass() {
        if (!isPlayerTurn || trustee) return
        val last = lastPlay
        if (last == null || last.seat == 0) { Sound.error(); message = "这一轮由你先出，不能不出"; bump(); return }
        if (netRole == NetRole.GUEST) { lan?.sendPass(); selected = emptySet(); noBeat = false; bump(); return }
        doPass(0)
    }
    fun hint() {
        if (!isPlayerTurn || trustee) return
        Sound.click()
        val last = lastPlay
        val lastCombo = if (last != null && last.seat != 0) last.combo else null
        val partnerWinning = last != null && last.seat == 2
        val partnerRemaining = if (finished.contains(2)) 0 else hands[2].size
        val oppMin = listOf(1, 3).filter { !finished.contains(it) }.minOfOrNull { hands[it].size } ?: 27
        val advice = AI.hintAdvice(hands[0], lastCombo, roundLevel, partnerWinning, partnerRemaining, oppMin)
        if (advice.combos.isEmpty()) {
            Sound.error(); message = advice.passAdvice ?: "没有能管住的牌，建议点「不出」"; bump(); return
        }
        val pick = advice.combos[hintIdx % advice.combos.size]; hintIdx++
        selectCards(pick)
        val info = Rules.analyze(pick, roundLevel)
        if (info != null) {
            var text = "提示：${info.name}（再点一次提示换一组合）"
            if (advice.note != null && hintIdx == 1) text += " · ${advice.note}"
            message = text
        }
        bump()
    }
    fun sortToggle() {
        if (phase == Phase.DEALING || phase == Phase.TRIBUTE) return
        Sound.click()
        grouped = !grouped
        if (grouped) {
            groupedGroups = AI.groupHand(hands[0], roundLevel)
            val mh = hands.toMutableList(); mh[0] = groupedGroups.flatten(); hands = mh
        } else {
            groupedGroups = emptyList()
            val mh = hands.toMutableList(); mh[0] = Rules.sortedHand(hands[0], roundLevel); hands = mh
        }
        bump()
    }
    fun suitFlushAvailable(suit: Int): Boolean = findSuitFlushes(suit).isNotEmpty()
    private fun findSuitFlushes(suit: Int): List<List<Card>> {
        // 同花顺候选：该花色顺子窗口，逢人配可补
        val hand = hands[0]
        val wilds = hand.filter { it.isWild(roundLevel) }
        val byRank = hand.filter { it.joker == 0 && !it.isWild(roundLevel) && it.suit == suit }.groupBy { it.rank }
        val out = mutableListOf<List<Card>>()
        fun faceOfVal(v: Int) = if (v == 1 || v == 14) 14 else v
        for (s in 1..10) {
            val faces = (0 until 5).map { faceOfVal(s + it) }
            val pick = mutableListOf<Card>(); var missing = 0
            for (f in faces) { val c = byRank[f]?.firstOrNull(); if (c != null) pick += c else missing++ }
            if (missing <= wilds.size && pick.isNotEmpty()) {
                val cs = pick + wilds.take(missing)
                if (Rules.analyze(cs, roundLevel)?.type == ComboType.sflush) out += AI.orderedGroup(cs, roundLevel)
            }
        }
        return out
    }
    fun selectSuitFlush(suit: Int) {
        if (!handOperable) return
        val flushes = findSuitFlushes(suit)
        if (flushes.isEmpty()) { Sound.error(); message = "这门花色没有同花顺"; bump(); return }
        Sound.click()
        if (sfCycleSuit != suit) { sfCycleSuit = suit; sfCycleIdx = 0 }
        val pick = flushes[sfCycleIdx % flushes.size]; sfCycleIdx++
        selectCards(pick)
        message = "已选同花顺（再点该花色换一组）"; bump()
    }
    fun toggleTrustee(on: Boolean) {
        if (phase == Phase.DEALING || phase == Phase.TRIBUTE) return
        if (netRole == NetRole.GUEST) {
            lan?.sendTrustee(on); trustee = on
            if (on) noBeat = false
            if (!on && isPlayerTurn) {
                // 取消托管重置 15 秒（本地先重置，主机快照再确认）
                countdown = 15; guestSnapCountdown = 15
                guestSnapAtMs = System.currentTimeMillis()
                checkNoBeat()
            }
            bump(); return
        }
        trustee = on; Sound.click()
        if (on) {
            noBeat = false
            if (isPlayerTurn) scheduleAI(0)
        } else {
            aiThinkingSeat = -1
            // 取消托管重置 15 秒倒计时（v1.0.1），同时作废托管 AI 决策
            if (isPlayerTurn) resetCountdown()
            checkNoBeat()
        }
        bump(); netBroadcast()
    }

    // 联机
    fun startLanGame(m: GameMode, humanNames: Map<Int, String>, selfTest: Boolean = false) {
        selfTestFast = selfTest; mode = m; netRole = NetRole.HOST
        netHumanSeats = humanNames.keys.toSet(); netTrusteeSeats = emptySet(); netMySeat = 0
        teamLevelIdx = listOf(0, 0); roundLevel = levels[0]; lastFinish = null
        matchOver = false; trustee = false
        val n = names.toMutableList()
        for ((seat, name) in humanNames) n[seat] = name
        names = n; randomizeAINames()
        val n2 = names.toMutableList()
        for ((seat, name) in humanNames) n2[seat] = name
        names = n2
        avatars = listOf("AvatarSelf", "AvatarMale1", "AvatarMale2", "AvatarFemale1")
        screen = Screen.GAME; scheduleStartRound(true); bump()
    }
    fun netReset() {
        netRole = NetRole.NONE; netHumanSeats = emptySet(); netTrusteeSeats = emptySet(); netMySeat = 0
        lastNetEvent = null; recentNetVoices.clear(); guestLastEventSeq = 0; guestLastVoiceSeq = 0; guestDealSeq = -1
        guestTickJob?.cancel(); guestTickJob = null; guestSnapAtMs = 0L
    }
    /**
     * 客人倒计时本地 tick（v1.0.1）：以最近快照倒计时为基准按
     * 本地时钟递减，快照到达时校准；断线/快照中断时也能继续
     * 走字，不再冻结在主机最后一次广播的值上。
     */
    private fun ensureGuestTick() {
        if (guestTickJob?.isActive == true) return
        guestTickJob = scope.launch {
            while (netRole == NetRole.GUEST) {
                delay(250)
                if (paused || phase != Phase.PLAYING || guestSnapAtMs <= 0) continue
                val elapsed = ((System.currentTimeMillis() - guestSnapAtMs) / 1000).toInt()
                val target = (guestSnapCountdown - elapsed).coerceAtLeast(0)
                if (target != countdown) { countdown = target; bump() }
            }
        }
    }
    private fun netBroadcast() { if (netRole == NetRole.HOST) onNetBroadcast?.invoke() }
    fun netRemotePlay(seat: Int, cardIds: List<Int>): String? {
        if (netRole != NetRole.HOST || phase != Phase.PLAYING) return "对局未开始"
        if (currentSeat != seat) return "还没轮到你"
        val cs = hands[seat].filter { cardIds.contains(it.id) }
        if (cs.size != cardIds.size) return "手牌不存在"
        val info = Rules.analyze(cs, roundLevel) ?: return "不是合法牌型"
        val last = lastPlay
        if (last != null && last.seat != seat && last.combo != null && !Rules.canBeat(info, last.combo)) return "管不住桌面上的牌"
        doPlay(seat, cs); return null
    }
    fun netRemotePass(seat: Int): String? {
        if (netRole != NetRole.HOST || phase != Phase.PLAYING) return "对局未开始"
        if (currentSeat != seat) return "还没轮到你"
        val last = lastPlay ?: return "领出不能不出"
        if (last.seat == seat) return "领出不能不出"
        doPass(seat); return null
    }
    fun netSetTrustee(seat: Int, on: Boolean) {
        if (netRole != NetRole.HOST) return
        netTrusteeSeats = if (on) netTrusteeSeats + seat else netTrusteeSeats - seat
        if (on && phase == Phase.PLAYING && currentSeat == seat) scheduleAI(seat)
        // 远程客人取消托管且正轮到他：重置 15 秒（v1.0.1）
        if (!on && phase == Phase.PLAYING && currentSeat == seat) {
            aiThinkingSeat = -1; resetCountdown()
        }
        bump(); netBroadcast()
    }
    fun netSeatDisconnected(seat: Int) {
        if (netRole != NetRole.HOST) return
        netTrusteeSeats = netTrusteeSeats + seat
        message = "${names[seat]} 掉线，AI 托管中"
        if (phase == Phase.PLAYING && currentSeat == seat) scheduleAI(seat)
        bump(); netBroadcast()
    }
    fun netSeatReconnected(seat: Int) {
        if (netRole != NetRole.HOST) return
        netTrusteeSeats = netTrusteeSeats - seat
        message = "${names[seat]} 已重连"
        // 重连回来正轮到他：重置 15 秒，别让托管倒计时把他超时
        if (phase == Phase.PLAYING && currentSeat == seat) {
            aiThinkingSeat = -1; resetCountdown()
        }
        bump(); netBroadcast()
    }
    fun makeNetSnapshot(forSeat: Int, onlineSeats: List<Int>): NetSnapshot {
        val partner = (forSeat + 2) % 4
        val partnerHand = if (finished.contains(forSeat) && !finished.contains(partner)) hands[partner].map { it.id } else emptyList()
        return NetSnapshot(
            phase = when (phase) { Phase.DEALING -> "dealing"; Phase.TRIBUTE -> "tribute"; Phase.PLAYING -> "playing"; Phase.SETTLEMENT -> "settlement"; Phase.IDLE -> "dealing" },
            mode = if (mode == GameMode.QUICK) "quick" else "full",
            yourSeat = forSeat,
            handIds = hands[forSeat].map { it.id },
            partnerHandIds = partnerHand,
            counts = hands.map { it.size },
            names = names, avatars = avatars,
            humanSeats = netHumanSeats.sorted(), trusteeSeats = netTrusteeSeats.sorted(),
            onlineSeats = onlineSeats,
            currentSeat = currentSeat, firstMarkSeat = firstMarkSeat, aiThinkingSeat = aiThinkingSeat,
            lastPlaySeat = lastPlay?.seat ?: -1, lastPlayIds = lastPlay?.cards?.map { it.id } ?: emptyList(),
            tablePlays = tablePlays.values.map { NetTablePlay(it.seat, it.cards.map { c -> c.id }) },
            finished = finished, roundLevel = roundLevel, teamLevelIdx = teamLevelIdx,
            countdown = countdown, message = message, tributeNote = tributeNote,
            bubble = bubble.mapKeys { it.key.toString() },
            settlement = settlementInfo, matchOver = matchOver,
            event = lastNetEvent, voices = recentNetVoices.toList(), dealSeq = dealSeqCounter
        )
    }
    fun applyNetSnapshot(snap: NetSnapshot, bypassDealHold: Boolean = false) {
        if (!bypassDealHold) {
            val elapsed = (System.currentTimeMillis() - dealStartedAt) / 1000.0
            val localDealRunning = phase == Phase.DEALING && snap.dealSeq == guestDealSeq && elapsed < DealTiming.total - 0.02
            if (localDealRunning && snap.phase != "dealing") {
                pendingGuestSnapshot = snap
                val remain = ((DealTiming.total - elapsed) * 1000).toLong()
                later(remain) { pendingGuestSnapshot?.let { pendingGuestSnapshot = null; applyNetSnapshot(it, true) } }
                return
            }
            if (snap.dealSeq != guestDealSeq && snap.phase != "dealing") {
                val fresh = snap.finished.isEmpty() && snap.counts.all { it >= 21 } && snap.handIds.size >= 21
                if (fresh) {
                    val dealing = snap.copy(phase = "dealing", tablePlays = emptyList(), lastPlaySeat = -1,
                        lastPlayIds = emptyList(), event = null, voices = emptyList(), settlement = null,
                        aiThinkingSeat = -1, countdown = 15, message = "发牌中…")
                    applyNetSnapshot(dealing, true)
                    pendingGuestSnapshot = snap
                    later((DealTiming.total * 1000).toLong()) { pendingGuestSnapshot?.let { pendingGuestSnapshot = null; applyNetSnapshot(it, true) } }
                    return
                }
            }
            if (snap.phase == "dealing") pendingGuestSnapshot = null
        }
        netRole = NetRole.GUEST; netMySeat = snap.yourSeat
        val r = snap.yourSeat
        fun rot(seat: Int) = if (seat < 0) -1 else (seat - r + 4) % 4
        val byId = Rules.makeDeck().associateBy { it.id }
        fun cards(ids: List<Int>) = ids.mapNotNull { byId[it] }
        mode = if (snap.mode == "quick") GameMode.QUICK else GameMode.FULL
        roundLevel = snap.roundLevel
        val myTeam = r % 2
        if (snap.teamLevelIdx.size == 2) teamLevelIdx = listOf(snap.teamLevelIdx[myTeam], snap.teamLevelIdx[1 - myTeam])
        names = (0..3).map { snap.names.getOrElse((r + it) % 4) { "" } }
        avatars = (0..3).map { snap.avatars.getOrElse((r + it) % 4) { "AvatarMale1" } }.toMutableList().also { it[0] = "AvatarSelf" }
        netHumanSeats = snap.humanSeats.map { rot(it) }.toSet()
        netTrusteeSeats = snap.trusteeSeats.map { rot(it) }.toSet()
        trustee = snap.trusteeSeats.contains(r)
        matchOver = snap.matchOver; message = snap.message; tributeNote = snap.tributeNote
        finished = snap.finished.map { rot(it) }
        currentSeat = rot(snap.currentSeat); firstMarkSeat = rot(snap.firstMarkSeat)
        aiThinkingSeat = rot(snap.aiThinkingSeat); countdown = snap.countdown
        val myHand = cards(snap.handIds)
        val handChanged = myHand.map { it.id }.toSet() != hands[0].map { it.id }.toSet()
        val newHands = MutableList(4) { emptyList<Card>() }
        for (local in 0..3) {
            val hostSeat = (r + local) % 4
            val count = snap.counts.getOrElse(hostSeat) { 0 }
            newHands[local] = when {
                local == 0 -> myHand
                local == 2 && snap.partnerHandIds.isNotEmpty() -> cards(snap.partnerHandIds)
                else -> (0 until count).map { Card(-1000 - local * 100 - it, 2, 0, 0) }
            }
        }
        hands = newHands
        if (handChanged) {
            selected = selected.intersect(myHand.map { it.id }.toSet())
            if (grouped) {
                groupedGroups = AI.groupHand(hands[0], roundLevel)
                val mh = hands.toMutableList(); mh[0] = groupedGroups.flatten(); hands = mh
            }
        }
        tablePlays = snap.tablePlays.associate { tp ->
            val cs = cards(tp.cardIds)
            rot(tp.seat) to PlayRecord(tp.seat, rot(tp.seat), cs, if (cs.isEmpty()) null else Rules.analyze(cs, roundLevel))
        }
        lastPlay = if (snap.lastPlaySeat >= 0) {
            val cs = cards(snap.lastPlayIds)
            PlayRecord(0, rot(snap.lastPlaySeat), cs, if (cs.isEmpty()) null else Rules.analyze(cs, roundLevel))
        } else null
        bubble = snap.bubble.mapNotNull { (k, v) -> k.toIntOrNull()?.let { rot(it) to v } }.toMap()
        phase = when (snap.phase) {
            "dealing" -> Phase.DEALING; "tribute" -> Phase.TRIBUTE
            "settlement" -> Phase.SETTLEMENT; else -> Phase.PLAYING
        }
        if (snap.phase == "dealing" && snap.dealSeq != guestDealSeq) {
            guestDealSeq = snap.dealSeq; dealStartedAt = System.currentTimeMillis()
            dealCounts = listOf(0, 0, 0, 0)
            val token = gameToken
            for (round in 0 until 7) {
                val landAt = ((DealTiming.startDelay + (round * 8 + 7) * DealTiming.emitInterval + DealTiming.flightDuration) * 1000).toLong()
                val count = min(27, (round + 1) * 4)
                later(landAt) { if (gameToken == token && phase == Phase.DEALING) { dealCounts = listOf(count, count, count, count); bump() } }
            }
            for (emission in 0 until DealTiming.emissions step 8) {
                val emitAt = ((DealTiming.startDelay + emission * DealTiming.emitInterval) * 1000).toLong()
                later(emitAt) { if (phase == Phase.DEALING) Sound.dealWhoosh() }
            }
        }
        if (phase != Phase.DEALING) dealCounts = hands.map { it.size }
        // 事件音效/特效/语音
        val ev = snap.event
        if (ev != null && ev.seq > guestLastEventSeq) {
            guestLastEventSeq = ev.seq
            val cs = cards(ev.cardIds)
            if (ev.kind == "play") {
                Sound.playCards()
                Rules.analyze(cs, roundLevel)?.let { info ->
                    if (info.type == ComboType.bomb || info.type == ComboType.jokerBomb) Sound.bomb()
                    showFx(info, cs, rot(ev.seat))
                }
            } else Sound.passKnock()
        }
        for (v in snap.voices) if (v.seq > guestLastVoiceSeq) {
            guestLastVoiceSeq = v.seq; Sound.speak(rot(v.seat), v.key)
        }
        if (snap.phase == "settlement" && snap.settlement != null) {
            val s = snap.settlement!!
            val winLocal = if ((s.winTeam == r % 2)) 0 else 1
            settlementTitle = when {
                s.matchWin -> "🏆 ${if (winLocal == 0) "我方" else "对方"} 赢下整场！"
                winLocal == 0 -> "我方获胜"; else -> "对方获胜"
            }
            val rankNames = listOf("头游", "二游", "三游", "末游")
            val rankLine = s.finished.mapIndexed { i, seat -> "${rankNames[i]} ${snap.names.getOrElse(seat) { "" }}" }.joinToString(" · ")
            settlementText = if (mode == GameMode.QUICK)
                "快速一局结束。点下面按钮回首页看结果。\n$rankLine"
            else "${if (winLocal == 0) "我方" else "对方"}头游，队友第 ${s.partnerRank} 名，升 ${s.up} 级。下一局打 ${rankText(s.roundLevelAfter)}。\n$rankLine"
        }
        screen = Screen.GAME
        noBeat = false
        if (isPlayerTurn && !trustee) checkNoBeat()
        // 客人倒计时本地 tick 基准校准
        guestSnapCountdown = snap.countdown
        guestSnapAtMs = System.currentTimeMillis()
        ensureGuestTick()
        bump()
    }
}
