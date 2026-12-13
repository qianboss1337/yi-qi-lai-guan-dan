package com.qianboss1337.yiqilaiguandan

import android.content.Context
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.UUID

class LanUiState(private val ctx: Context, private val game: Game) {
    var showLobby by mutableStateOf(false)
    var rooms by mutableStateOf<List<DiscoveredRoom>>(emptyList())
    var errorText by mutableStateOf("")
    var hosting by mutableStateOf(false)
    var guest by mutableStateOf(false)
    var hostAddress by mutableStateOf("")
    var seats by mutableStateOf<List<NetSeatInfo>>(emptyList())
    var mode by mutableStateOf(GameMode.QUICK)
    var myReady by mutableStateOf(false)
    var started by mutableStateOf(false)
    private val token = UUID.randomUUID().toString()
    private val seatTokens = mutableMapOf<Int, String>()
    private val seatNames = mutableMapOf<Int, String>()
    private val readySeats = mutableSetOf<Int>()
    val lan = LanManager(ctx)

    init {
        game.lan = lan
        game.onNetBroadcast = {
            for (seat in lan.connectedGuestSeats()) {
                lan.sendSnapshot(seat, game.makeNetSnapshot(seat, lan.connectedGuestSeats() + 0))
            }
        }
        lan.callbacks = object : LanCallbacks {
            override fun onRoomsChanged(r: List<DiscoveredRoom>) { rooms = r }
            override fun onError(message: String) {
                errorText = message
                if (guest && !started) { /* 加入失败留在大厅 */ }
                if (guest && started && message.contains("断开")) {
                    // 自动重连：凭 token 重新 join（地址已存于 lan 内部不可得，提示手动）
                }
            }
            override fun onHostClosed() {
                hosting = false; guest = false; started = false; showLobby = false
                game.forceHome(); errorText = "房主已结束房间"
            }
            override fun onWelcome(seat: Int) {
                guest = true; myReady = false; errorText = ""
            }
            override fun onLobby(msg: NetMsg) {
                seats = msg.seats ?: seats
                mode = if (msg.mode == "full") GameMode.FULL else GameMode.QUICK
                started = msg.started == true
            }
            override fun onSnapshot(snap: NetSnapshot) {
                started = true; showLobby = false
                game.applyNetSnapshot(snap)
            }
            override fun onGuestJoin(seat: Int, nickname: String, tok: String): Boolean {
                // token 重连接回原座位
                val existing = seatTokens.entries.firstOrNull { it.value == tok }?.key
                if (existing != null) {
                    seatNames[existing] = nickname
                    lan.sendWelcome(existing, tok)
                    if (started) {
                        game.netSeatReconnected(existing)
                        lan.sendSnapshot(existing, game.makeNetSnapshot(existing, lan.connectedGuestSeats() + 0))
                    } else publishLobby()
                    return true
                }
                if (started) { lan.rejectGuest("对局已开始，无法加入", tok); return false }
                if (seat < 0) { lan.rejectGuest("房间已满", tok); return false }
                seatTokens[seat] = tok; seatNames[seat] = nickname
                lan.sendWelcome(seat, tok)
                publishLobby()
                return true
            }
            override fun onGuestMsg(seat: Int, msg: NetMsg) {
                when (msg.type) {
                    "ready" -> {
                        if (msg.ready == true) readySeats += seat else readySeats -= seat
                        publishLobby()
                    }
                    "play" -> game.netRemotePlay(seat, msg.cardIds ?: emptyList())?.let { lan.sendError(seat, it) }
                    "pass" -> game.netRemotePass(seat)?.let { lan.sendError(seat, it) }
                    "trustee" -> game.netSetTrustee(seat, msg.on == true)
                }
            }
            override fun onGuestDisconnect(seat: Int) {
                if (started) game.netSeatDisconnected(seat)
                else { seatTokens.remove(seat); seatNames.remove(seat); readySeats.remove(seat); publishLobby() }
            }
        }
    }

    private fun guestAvatar(seat: Int) = when (seat) {
        1 -> "AvatarMale1"; 2 -> "AvatarMale2"; else -> "AvatarFemale1"
    }
    private fun seatList(): List<NetSeatInfo> {
        val myName = game.settings.nickname.ifBlank { "房主" }
        return (0..3).map { seat ->
            when {
                seat == 0 -> NetSeatInfo(0, myName, "AvatarSelf", true, true, true)
                seatNames.containsKey(seat) -> NetSeatInfo(seat, seatNames[seat] ?: "", guestAvatar(seat), true, readySeats.contains(seat), true)
                else -> NetSeatInfo(seat, "AI 补位", guestAvatar(seat), false, true, true)
            }
        }
    }
    private fun publishLobby() {
        seats = seatList()
        lan.broadcastLobby(seats, if (mode == GameMode.QUICK) "quick" else "full", started)
    }
    fun openLobby() {
        showLobby = true; errorText = ""
        if (!hosting && !guest) lan.startDiscovery()
    }
    fun createRoom() {
        val name = game.settings.nickname.ifBlank { "房主" }
        val port = lan.createRoom("${name}的房间")
        if (port <= 0) { errorText = "建房失败，确认已连接 WiFi"; return }
        hosting = true; hostAddress = lan.hostAddress(); errorText = ""
        seatTokens.clear(); seatNames.clear(); readySeats.clear()
        publishLobby()
    }
    fun joinRoom(room: DiscoveredRoom) {
        val name = game.settings.nickname.ifBlank { "玩家" }
        lan.join(room, name, token)
    }
    fun joinManual(ipPort: String): Boolean {
        val name = game.settings.nickname.ifBlank { "玩家" }
        return lan.joinManual(ipPort.trim(), name, token)
    }
    fun toggleReady() {
        myReady = !myReady; lan.sendReady(myReady)
    }
    fun updateMode(m: GameMode) { mode = m; if (hosting) publishLobby() }
    fun hostStart() {
        if (!hosting) return
        started = true
        val humans = mutableMapOf(0 to game.settings.nickname.ifBlank { "房主" })
        for ((seat, name) in seatNames) humans[seat] = name
        publishLobby()
        showLobby = false
        game.startLanGame(mode, humans)
    }
    fun leave() {
        if (hosting) lan.closeRoom() else lan.leave()
        hosting = false; guest = false; started = false; showLobby = false
        seatTokens.clear(); seatNames.clear(); readySeats.clear()
        if (game.screen == Screen.GAME) game.forceHome()
    }
    fun selfTest() {
        // 单机联机自测：本机建房 + AI 补位开局（协议回环由 iOS 同款逻辑覆盖）
        if (hosting || guest) { errorText = "先离开当前房间再自测"; return }
        createRoom()
        if (hosting) {
            errorText = "自测：本机建房成功，AI 补位开局…"
            hostStart()
        }
    }
}

@Composable
fun LanLobby(game: Game, st: LanUiState) {
    var nickname by remember { mutableStateOf(game.settings.nickname) }
    var manualIp by remember { mutableStateOf("") }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.62f)), contentAlignment = Alignment.Center) {
        Column(
            Modifier.fillMaxWidth(0.8f).fillMaxHeight(0.94f)
                .background(androidx.compose.ui.graphics.Brush.verticalGradient(
                    listOf(Color(0.07f, 0.16f, 0.34f), Color(0.03f, 0.08f, 0.19f))), RoundedCornerShape(20.dp))
                .border(2.dp, Theme.goldBorder, RoundedCornerShape(20.dp))
                .padding(22.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("📶 局域网联机", color = Theme.goldLight, fontSize = 26.sp, fontWeight = FontWeight.Black)
                Spacer(Modifier.weight(1f))
                GoldButton("关闭", fontSize = 14f) { st.showLobby = false; if (!st.hosting && !st.guest) st.lan.stopDiscovery() }
            }
            Spacer(Modifier.height(10.dp))
            if (st.errorText.isNotEmpty()) {
                Text(st.errorText, color = Color(1f, 0.62f, 0.5f), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(6.dp))
            }
            if (!st.hosting && !st.guest) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedTextField(value = nickname, onValueChange = {
                        nickname = it.take(8); game.settings.nickname = nickname; game.settings.save()
                    }, label = { Text("昵称", color = Theme.cream.copy(alpha = 0.7f)) },
                        singleLine = true, modifier = Modifier.width(220.dp),
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                            focusedBorderColor = Theme.gold, unfocusedBorderColor = Theme.gold.copy(alpha = 0.5f)))
                    GoldButton("创建房间", prominent = true, fontSize = 17f) { st.createRoom() }
                    GoldButton("联机自测", fontSize = 15f) { st.selfTest() }
                }
                Spacer(Modifier.height(14.dp))
                Text("附近房间（自动发现）", color = Theme.goldLight, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (st.rooms.isEmpty()) {
                        Text("正在搜索同一 WiFi 下的房间…发现不到可输主机 IP:端口加入",
                            color = Theme.cream.copy(alpha = 0.7f), fontSize = 14.sp)
                    }
                    for (room in st.rooms) {
                        Row(
                            Modifier.fillMaxWidth()
                                .background(Theme.navyLight.copy(alpha = 0.55f), RoundedCornerShape(12.dp))
                                .border(1.dp, Theme.gold.copy(alpha = 0.55f), RoundedCornerShape(12.dp))
                                .clickable { Sound.click(); st.joinRoom(room) }
                                .padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("🏠 ${room.name}", color = Theme.cream, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.weight(1f))
                            Text("加入 ›", color = Theme.goldLight, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedTextField(value = manualIp, onValueChange = { manualIp = it },
                        label = { Text("主机 IP:端口", color = Theme.cream.copy(alpha = 0.7f)) },
                        singleLine = true, modifier = Modifier.width(260.dp),
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                            focusedBorderColor = Theme.gold, unfocusedBorderColor = Theme.gold.copy(alpha = 0.5f)))
                    GoldButton("手动加入", fontSize = 15f) {
                        if (!st.joinManual(manualIp)) st.errorText = "格式不对，填主机显示的 IP:端口"
                    }
                }
            } else {
                // 房间大厅
                Text(
                    if (st.hosting) "你是房主 · ${st.hostAddress}" else "已加入房间，等待房主开始",
                    color = Theme.cream, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), modifier = Modifier.fillMaxWidth()) {
                    for (seat in 0..3) {
                        val info = st.seats.getOrNull(seat)
                        Column(
                            Modifier.weight(1f)
                                .background(Theme.navyLight.copy(alpha = 0.5f), RoundedCornerShape(14.dp))
                                .border(1.dp, Theme.gold.copy(alpha = 0.55f), RoundedCornerShape(14.dp))
                                .padding(vertical = 14.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            AvatarView(info?.avatar ?: "AvatarMale1", 56f)
                            Spacer(Modifier.height(8.dp))
                            Text(info?.nickname?.ifBlank { "等待加入" } ?: "等待加入",
                                color = Theme.cream, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                            Text(
                                when {
                                    info == null -> "空位"
                                    !info.human -> "AI 补位"
                                    info.ready -> "已准备 ✓"
                                    else -> "未准备"
                                },
                                color = if (info?.ready == true) Color(0.55f, 0.95f, 0.6f) else Theme.cream.copy(alpha = 0.65f),
                                fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                            Text(when (seat) { 0 -> "房主"; 1 -> "上家"; 2 -> "对家"; else -> "下家" },
                                color = Theme.gold.copy(alpha = 0.8f), fontSize = 12.sp)
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
                if (st.hosting) {
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        GoldButton("快速一局", prominent = st.mode == GameMode.QUICK, fontSize = 15f) { st.updateMode(GameMode.QUICK) }
                        GoldButton("完整对局", prominent = st.mode == GameMode.FULL, fontSize = 15f) { st.updateMode(GameMode.FULL) }
                        Spacer(Modifier.weight(1f))
                        val humanCount = st.seats.count { it.human }
                        GoldButton("开始游戏（$humanCount 人 + AI 补位）", prominent = true, fontSize = 17f) { st.hostStart() }
                    }
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(if (st.mode == GameMode.QUICK) "模式：快速一局" else "模式：完整对局",
                            color = Theme.cream, fontSize = 15.sp)
                        Spacer(Modifier.weight(1f))
                        GoldButton(if (st.myReady) "取消准备" else "准备", prominent = !st.myReady, fontSize = 17f) { st.toggleReady() }
                    }
                }
                Spacer(Modifier.weight(1f))
                GoldButton(if (st.hosting) "解散房间" else "离开房间", fontSize = 15f,
                    modifier = Modifier.align(Alignment.CenterHorizontally)) { st.leave() }
            }
        }
    }
}
