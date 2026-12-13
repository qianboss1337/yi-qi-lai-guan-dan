package com.qianboss1337.yiqilaiguandan

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * 「一起来掼蛋」局域网联机传输层，与 iOS LanNet.swift 一比一同协议，
 * 安卓/iOS 可同房互通。本文件只做传输 + 发现：座位分配、准备状态、
 * 对局校验、快照生成等游戏逻辑由上层 Game 处理。
 *
 * 协议：Bonjour/NSD 服务 `_yiqilaiguandan._tcp` 自动发现（手动 IP:端口兜底），
 * TCP + JSON 行协议（一行一条 JSON，`\n` 分隔，UTF-8）。
 * Swift Codable 省略 nil 可选字段，解码端对缺失字段一律容错；
 * NetSnapshot.bubble 的键是座位号字符串（如 "0".."3"）。
 *
 * 客人 → 主机：join{nickname,token} / ready{ready} / play{cardIds} / pass /
 *             trustee{on} / leave / ping
 * 主机 → 客人：welcome{seat} / lobby{seats,mode,started} / snapshot{snapshot} /
 *             error{error} / hostClosed / pong（另主机也会发 ping 探活）
 *
 * 心跳：双方每 5 秒发 ping，收到 ping 回 pong；主机侧某客人 20 秒无任何
 * 消息则断开并回调 onGuestDisconnect；客人侧 20 秒无主机消息视为断线。
 *
 * AndroidManifest 需声明权限：INTERNET、ACCESS_NETWORK_STATE、
 * ACCESS_WIFI_STATE、CHANGE_WIFI_MULTICAST_STATE（组播锁收 mDNS 用）。
 *
 * 线程：所有回调切主线程。onGuestJoin 在主线程同步执行并等其返回值
 * （客人读线程阻塞等待，最长 10 秒），回调里应尽快返回、不要做耗时操作。
 */

// MARK: - 协议消息（JSON 行协议，一行一条）

data class NetSeatInfo(
    var seat: Int = 0,
    var nickname: String = "",
    var avatar: String = "",
    var human: Boolean = false,
    var ready: Boolean = false,
    var online: Boolean = false
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("seat", seat)
        put("nickname", nickname)
        put("avatar", avatar)
        put("human", human)
        put("ready", ready)
        put("online", online)
    }

    companion object {
        fun fromJson(o: JSONObject): NetSeatInfo = NetSeatInfo(
            seat = o.intOr("seat", 0),
            nickname = o.stringOr("nickname", ""),
            avatar = o.stringOr("avatar", ""),
            human = o.boolOr("human", false),
            ready = o.boolOr("ready", false),
            online = o.boolOr("online", false)
        )
    }
}

data class NetTablePlay(
    var seat: Int = 0,                 // 主机坐标座位
    var cardIds: List<Int> = emptyList() // 空 = 不出
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("seat", seat)
        put("cardIds", cardIds.toJsonArray())
    }

    companion object {
        fun fromJson(o: JSONObject): NetTablePlay = NetTablePlay(
            seat = o.intOr("seat", 0),
            cardIds = o.intListOrEmpty("cardIds")
        )
    }
}

data class NetEvent(
    var seq: Int = 0,
    var kind: String = "",             // play / pass
    var seat: Int = 0,                 // 主机坐标座位
    var cardIds: List<Int> = emptyList(),
    var bubble: String = ""
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("seq", seq)
        put("kind", kind)
        put("seat", seat)
        put("cardIds", cardIds.toJsonArray())
        put("bubble", bubble)
    }

    companion object {
        fun fromJson(o: JSONObject): NetEvent = NetEvent(
            seq = o.intOr("seq", 0),
            kind = o.stringOr("kind", ""),
            seat = o.intOr("seat", 0),
            cardIds = o.intListOrEmpty("cardIds"),
            bubble = o.stringOr("bubble", "")
        )
    }
}

data class NetVoice(
    var seq: Int = 0,
    var seat: Int = 0,                 // 主机坐标座位
    var key: String = ""
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("seq", seq)
        put("seat", seat)
        put("key", key)
    }

    companion object {
        fun fromJson(o: JSONObject): NetVoice = NetVoice(
            seq = o.intOr("seq", 0),
            seat = o.intOr("seat", 0),
            key = o.stringOr("key", "")
        )
    }
}

data class NetSettlement(
    var finished: List<Int> = emptyList(), // 主机坐标名次顺序
    var winTeam: Int = 0,              // 0 = 偶数座位队，1 = 奇数座位队
    var partnerRank: Int = 0,          // 2/3/4
    var up: Int = 0,
    var matchWin: Boolean = false,
    var bombCount: Int = 0,
    var roundLevelAfter: Int = 0
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("finished", finished.toJsonArray())
        put("winTeam", winTeam)
        put("partnerRank", partnerRank)
        put("up", up)
        put("matchWin", matchWin)
        put("bombCount", bombCount)
        put("roundLevelAfter", roundLevelAfter)
    }

    companion object {
        fun fromJson(o: JSONObject): NetSettlement = NetSettlement(
            finished = o.intListOrEmpty("finished"),
            winTeam = o.intOr("winTeam", 0),
            partnerRank = o.intOr("partnerRank", 0),
            up = o.intOr("up", 0),
            matchWin = o.boolOr("matchWin", false),
            bombCount = o.intOr("bombCount", 0),
            roundLevelAfter = o.intOr("roundLevelAfter", 0)
        )
    }
}

/** 主机 → 单个客人的对局快照（按收件人定制：只含本人手牌）。 */
data class NetSnapshot(
    var phase: String = "",            // dealing/tribute/playing/settlement
    var mode: String = "",             // quick/full
    var yourSeat: Int = -1,
    var handIds: List<Int> = emptyList(),
    var partnerHandIds: List<Int> = emptyList(), // 本人已出完时才下发对家手牌，否则空
    var counts: List<Int> = emptyList(),
    var names: List<String> = emptyList(),
    var avatars: List<String> = emptyList(),
    var humanSeats: List<Int> = emptyList(),
    var trusteeSeats: List<Int> = emptyList(),
    var onlineSeats: List<Int> = emptyList(),
    var currentSeat: Int = -1,
    var firstMarkSeat: Int = -1,
    var aiThinkingSeat: Int = -1,
    var lastPlaySeat: Int = -1,        // -1 = 无
    var lastPlayIds: List<Int> = emptyList(),
    var tablePlays: List<NetTablePlay> = emptyList(),
    var finished: List<Int> = emptyList(),
    var roundLevel: Int = 0,
    var teamLevelIdx: List<Int> = emptyList(),
    var countdown: Int = 0,
    var message: String = "",
    var tributeNote: String = "",
    var bubble: Map<String, String> = emptyMap(), // 主机座位字符串 -> 气泡文字
    var settlement: NetSettlement? = null,
    var matchOver: Boolean = false,
    var event: NetEvent? = null,
    var voices: List<NetVoice> = emptyList(),
    var dealSeq: Int = 0
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("phase", phase)
        put("mode", mode)
        put("yourSeat", yourSeat)
        put("handIds", handIds.toJsonArray())
        put("partnerHandIds", partnerHandIds.toJsonArray())
        put("counts", counts.toJsonArray())
        put("names", names.toJsonArray())
        put("avatars", avatars.toJsonArray())
        put("humanSeats", humanSeats.toJsonArray())
        put("trusteeSeats", trusteeSeats.toJsonArray())
        put("onlineSeats", onlineSeats.toJsonArray())
        put("currentSeat", currentSeat)
        put("firstMarkSeat", firstMarkSeat)
        put("aiThinkingSeat", aiThinkingSeat)
        put("lastPlaySeat", lastPlaySeat)
        put("lastPlayIds", lastPlayIds.toJsonArray())
        put("tablePlays", JSONArray().apply { tablePlays.forEach { put(it.toJson()) } })
        put("finished", finished.toJsonArray())
        put("roundLevel", roundLevel)
        put("teamLevelIdx", teamLevelIdx.toJsonArray())
        put("countdown", countdown)
        put("message", message)
        put("tributeNote", tributeNote)
        put("bubble", JSONObject().apply { bubble.forEach { (k, v) -> put(k, v) } })
        settlement?.let { put("settlement", it.toJson()) } // nil 省略，与 Swift Codable 一致
        put("matchOver", matchOver)
        event?.let { put("event", it.toJson()) }
        put("voices", JSONArray().apply { voices.forEach { put(it.toJson()) } })
        put("dealSeq", dealSeq)
    }

    companion object {
        fun fromJson(o: JSONObject): NetSnapshot {
            val bubbleMap = LinkedHashMap<String, String>()
            o.optJSONObject("bubble")?.let { b ->
                val keys = b.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    (b.opt(k) as? String)?.let { bubbleMap[k] = it }
                }
            }
            return NetSnapshot(
                phase = o.stringOr("phase", ""),
                mode = o.stringOr("mode", ""),
                yourSeat = o.intOr("yourSeat", -1),
                handIds = o.intListOrEmpty("handIds"),
                partnerHandIds = o.intListOrEmpty("partnerHandIds"),
                counts = o.intListOrEmpty("counts"),
                names = o.stringListOrEmpty("names"),
                avatars = o.stringListOrEmpty("avatars"),
                humanSeats = o.intListOrEmpty("humanSeats"),
                trusteeSeats = o.intListOrEmpty("trusteeSeats"),
                onlineSeats = o.intListOrEmpty("onlineSeats"),
                currentSeat = o.intOr("currentSeat", -1),
                firstMarkSeat = o.intOr("firstMarkSeat", -1),
                aiThinkingSeat = o.intOr("aiThinkingSeat", -1),
                lastPlaySeat = o.intOr("lastPlaySeat", -1),
                lastPlayIds = o.intListOrEmpty("lastPlayIds"),
                tablePlays = o.objectListOrEmpty("tablePlays").map { NetTablePlay.fromJson(it) },
                finished = o.intListOrEmpty("finished"),
                roundLevel = o.intOr("roundLevel", 0),
                teamLevelIdx = o.intListOrEmpty("teamLevelIdx"),
                countdown = o.intOr("countdown", 0),
                message = o.stringOr("message", ""),
                tributeNote = o.stringOr("tributeNote", ""),
                bubble = bubbleMap,
                settlement = o.optJSONObject("settlement")?.let { NetSettlement.fromJson(it) },
                matchOver = o.boolOr("matchOver", false),
                event = o.optJSONObject("event")?.let { NetEvent.fromJson(it) },
                voices = o.objectListOrEmpty("voices").map { NetVoice.fromJson(it) },
                dealSeq = o.intOr("dealSeq", 0)
            )
        }
    }
}

data class NetMsg(
    var type: String,
    // join / welcome
    var nickname: String? = null,
    var token: String? = null,
    var seat: Int? = null,
    // lobby
    var seats: List<NetSeatInfo>? = null,
    var mode: String? = null,
    var started: Boolean? = null,
    // ready / trustee
    var ready: Boolean? = null,
    var on: Boolean? = null,
    // play
    var cardIds: List<Int>? = null,
    // snapshot / error
    var snapshot: NetSnapshot? = null,
    var error: String? = null
) {
    /** 可选字段为 null 时省略，与 Swift Codable 编码完全一致。 */
    fun toJson(): JSONObject = JSONObject().apply {
        put("type", type)
        nickname?.let { put("nickname", it) }
        token?.let { put("token", it) }
        seat?.let { put("seat", it) }
        seats?.let { list -> put("seats", JSONArray().apply { list.forEach { put(it.toJson()) } }) }
        mode?.let { put("mode", it) }
        started?.let { put("started", it) }
        ready?.let { put("ready", it) }
        on?.let { put("on", it) }
        cardIds?.let { put("cardIds", it.toJsonArray()) }
        snapshot?.let { put("snapshot", it.toJson()) }
        error?.let { put("error", it) }
    }

    fun toJsonString(): String = toJson().toString()

    companion object {
        fun fromJson(o: JSONObject): NetMsg = NetMsg(
            type = o.stringOr("type", ""),
            nickname = o.stringOrNull("nickname"),
            token = o.stringOrNull("token"),
            seat = o.intOrNull("seat"),
            seats = if (o.has("seats") && !o.isNull("seats"))
                o.objectListOrEmpty("seats").map { NetSeatInfo.fromJson(it) } else null,
            mode = o.stringOrNull("mode"),
            started = o.boolOrNull("started"),
            ready = o.boolOrNull("ready"),
            on = o.boolOrNull("on"),
            cardIds = if (o.has("cardIds") && !o.isNull("cardIds"))
                o.intListOrEmpty("cardIds") else null,
            snapshot = o.optJSONObject("snapshot")?.let { NetSnapshot.fromJson(it) },
            error = o.stringOrNull("error")
        )

        /** 解析一行 JSON；解析失败返回 null（与 iOS try? decode 跳过坏行一致）。 */
        fun parse(line: String): NetMsg? = try {
            val msg = fromJson(JSONObject(line))
            if (msg.type.isEmpty()) null else msg
        } catch (e: Exception) {
            null
        }
    }
}

// MARK: - org.json 容错读取小工具

private fun JSONObject.intOrNull(key: String): Int? =
    (opt(key) as? Number)?.toInt()

private fun JSONObject.intOr(key: String, default: Int): Int =
    intOrNull(key) ?: default

private fun JSONObject.boolOrNull(key: String): Boolean? =
    opt(key) as? Boolean

private fun JSONObject.boolOr(key: String, default: Boolean): Boolean =
    boolOrNull(key) ?: default

private fun JSONObject.stringOrNull(key: String): String? =
    opt(key) as? String

private fun JSONObject.stringOr(key: String, default: String): String =
    stringOrNull(key) ?: default

private fun JSONObject.intListOrEmpty(key: String): List<Int> {
    val arr = optJSONArray(key) ?: return emptyList()
    return List(arr.length()) { arr.optInt(it, 0) }
}

private fun JSONObject.stringListOrEmpty(key: String): List<String> {
    val arr = optJSONArray(key) ?: return emptyList()
    return List(arr.length()) { arr.optString(it, "") }
}

private fun JSONObject.objectListOrEmpty(key: String): List<JSONObject> {
    val arr = optJSONArray(key) ?: return emptyList()
    val out = ArrayList<JSONObject>(arr.length())
    for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out.add(it) }
    return out
}

private fun List<Int>.toJsonArray(): JSONArray =
    JSONArray().apply { forEach { put(it) } }

@JvmName("stringListToJsonArray")
private fun List<String>.toJsonArray(): JSONArray =
    JSONArray().apply { forEach { put(it) } }

// MARK: - 发现的房间 / 回调接口

/** NSD/Bonjour 发现到的一个房间（已解析出 host:port，可直接 join）。 */
data class DiscoveredRoom(
    val name: String,
    val host: String,
    val port: Int
)

/**
 * 上层回调，全部在主线程触发。默认空实现，上层按需覆写。
 *
 * 主机侧加入流程：客人发 join → onGuestJoin(seat, nickname, token)，
 * 其中 seat 是传输层建议座位（1..3 中第一个未绑定座位，满座为 -1；
 * 同一连接重复 join 时为其当前座位）。上层按 token 判断重连/新加入并
 * 分配座位：接受则在回调内（或稍后带 token）调用 sendWelcome(实际座位)
 * 并返回 true；拒绝则可先 rejectGuest("房间已满") 给出原因，再返回
 * false，传输层随即发 error 并断开该连接。
 */
interface LanCallbacks {
    /** 发现列表变化（已按房间名排序）；stopDiscovery 后回调空列表。 */
    fun onRoomsChanged(rooms: List<DiscoveredRoom>) {}

    /** 客人侧：收到主机 lobby 广播（msg.seats/mode/started）。 */
    fun onLobby(msg: NetMsg) {}

    /** 客人侧：主机已分配座位（join 成功或重连接回）。 */
    fun onWelcome(seat: Int) {}

    /** 客人侧：收到对局快照。 */
    fun onSnapshot(snap: NetSnapshot) {}

    /**
     * 出错提示（文案可直接展示）：连接失败、加入被拒、主机 error 消息、
     * 客人侧与主机意外断开（"与主机断开连接"，上层可凭 token 重新 join 重连）、
     * NSD 发现/广播失败等。主动 leave()/closeRoom() 不触发。
     */
    fun onError(message: String) {}

    /** 客人侧：房主主动结束房间（收到 hostClosed），连接已关闭。 */
    fun onHostClosed() {}

    /** 主机侧：客人请求加入，返回是否接受（见接口说明）。默认拒绝。 */
    fun onGuestJoin(seat: Int, nickname: String, token: String): Boolean = false

    /**
     * 主机侧：已入座客人的消息（ready/play/pass/trustee 及未知类型）。
     * ping 已由传输层回 pong 不转发；leave 不转发，改走 onGuestDisconnect。
     */
    fun onGuestMsg(seat: Int, msg: NetMsg) {}

    /**
     * 主机侧：客人断开（主动 leave、掉线、20 秒心跳超时）。
     * 座位绑定已解除；对局中上层应保留座位托管、等其凭 token 重连，
     * 等待中则释放座位。被同座位新连接顶替的旧连接不触发本回调。
     */
    fun onGuestDisconnect(seat: Int) {}
}

// MARK: - 局域网管理器（传输 + 发现）

class LanManager(context: Context) {

    var callbacks: LanCallbacks? = null

    private val appCtx: Context = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()

    @Volatile var isHosting: Boolean = false
        private set
    @Volatile var isGuest: Boolean = false
        private set
    /** 主机监听端口，未建房为 -1。 */
    @Volatile var hostPort: Int = -1
        private set
    /** 客人侧主机分配的座位，未加入为 -1。 */
    @Volatile var mySeat: Int = -1
        private set
    /** NSD 实际注册成功的房间名（重名时系统可能改名），未注册为 null。 */
    @Volatile var registeredRoomName: String? = null
        private set

    // NSD
    private val nsdManager: NsdManager? =
        appCtx.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private val roomsByName = LinkedHashMap<String, DiscoveredRoom>()
    private val resolveQueue = ArrayDeque<NsdServiceInfo>()
    private var resolving = false

    // 组播锁（发现与建房共用，引用计数手动管理）
    private var multicastLock: WifiManager.MulticastLock? = null
    private var multicastUsers = 0

    // 主机侧
    private var serverSocket: ServerSocket? = null
    private var acceptThread: Thread? = null
    private val hostConns = HashMap<Int, Conn>()   // 座位 -> 连接
    private val pendingConns = ArrayList<Conn>()    // 已连上但未 sendWelcome 的连接
    @Volatile private var joiningConn: Conn? = null // 正在执行 onGuestJoin 的连接
    @Volatile private var joiningRejectReason: String? = null

    // 客人侧
    @Volatile private var guestConn: Conn? = null
    @Volatile private var guestIntentionalClose = false
    @Volatile private var guestGeneration = 0

    // 心跳
    private var heartbeatExec: ScheduledExecutorService? = null

    companion object {
        const val SERVICE_TYPE = "_yiqilaiguandan._tcp"
        private const val PERMISSION_PROBE_NAME = "一起来掼蛋权限检测" // iOS 权限探测服务，过滤
        private const val HEARTBEAT_SEC = 5L
        private const val TIMEOUT_MS = 20_000L
        private const val CONNECT_TIMEOUT_MS = 5_000
        private const val JOIN_CALLBACK_TIMEOUT_SEC = 10L
        private const val MAX_LINE_CHARS = 1_048_576

        /** 本机局域网 IPv4（优先 wlan0），取不到返回 "未知IP"，与 iOS 显示一致。 */
        fun localIp(): String {
            var fallback: String? = null
            try {
                val ifaces = NetworkInterface.getNetworkInterfaces() ?: return "未知IP"
                while (ifaces.hasMoreElements()) {
                    val iface = ifaces.nextElement()
                    if (!iface.isUp || iface.isLoopback) continue
                    val addrs = iface.inetAddresses
                    while (addrs.hasMoreElements()) {
                        val addr = addrs.nextElement()
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            val ip = addr.hostAddress ?: continue
                            if (iface.name == "wlan0") return ip
                            if (fallback == null && addr.isSiteLocalAddress) fallback = ip
                        }
                    }
                }
            } catch (e: Exception) {
                // 取不到 IP 不影响 NSD 发现，仅手动加入显示受影响
            }
            return fallback ?: "未知IP"
        }
    }

    /** 主机显示地址 "IP:端口"（手动加入兜底），未建房为空串。 */
    fun hostAddress(): String = if (isHosting && hostPort > 0) "${localIp()}:$hostPort" else ""

    /** 当前已绑定座位（有客人连接）的座位号列表，升序。 */
    fun connectedGuestSeats(): List<Int> = synchronized(lock) { hostConns.keys.sorted() }

    // MARK: 房间发现（客人浏览）

    fun startDiscovery() {
        synchronized(lock) {
            if (discoveryListener != null) return
        }
        val nsd = nsdManager
        if (nsd == null) {
            postError("房间搜索失败，请确认 WiFi 已连接，或手动输入 IP:端口加入")
            return
        }
        acquireMulticastLock()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                val wasCurrent = synchronized(lock) {
                    if (discoveryListener === this) {
                        discoveryListener = null
                        true
                    } else false
                }
                if (wasCurrent) {
                    releaseMulticastLock()
                    postError("房间搜索失败，请确认 WiFi 已连接，或手动输入 IP:端口加入")
                }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                val name = serviceInfo.serviceName ?: return
                if (name == PERMISSION_PROBE_NAME) return
                if (isHosting && name == registeredRoomName) return // 不列自己建的房
                // Android NSD 同时 resolve 多个服务易失败，串行排队解析
                synchronized(lock) {
                    if (resolveQueue.none { it.serviceName == name }) {
                        resolveQueue.addLast(serviceInfo)
                    }
                }
                pumpResolveQueue()
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                val name = serviceInfo.serviceName ?: return
                val changed = synchronized(lock) {
                    resolveQueue.removeAll { it.serviceName == name }
                    roomsByName.remove(name) != null
                }
                if (changed) postRoomsChanged()
            }
        }
        synchronized(lock) { discoveryListener = listener }
        try {
            nsd.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            synchronized(lock) { if (discoveryListener === listener) discoveryListener = null }
            releaseMulticastLock()
            postError("房间搜索失败，请确认 WiFi 已连接，或手动输入 IP:端口加入")
        }
    }

    fun stopDiscovery() {
        val listener = synchronized(lock) {
            val l = discoveryListener
            discoveryListener = null
            roomsByName.clear()
            resolveQueue.clear()
            l
        } ?: return
        try {
            nsdManager?.stopServiceDiscovery(listener)
        } catch (e: Exception) {
            // 未成功启动的 listener 停止时可能抛错，忽略
        }
        releaseMulticastLock()
        postRoomsChanged()
    }

    private fun pumpResolveQueue() {
        val next = synchronized(lock) {
            if (resolving) null
            else resolveQueue.removeFirstOrNull()?.also { resolving = true }
        } ?: return
        val nsd = nsdManager
        if (nsd == null) {
            synchronized(lock) { resolving = false }
            return
        }
        @Suppress("DEPRECATION") // resolveService 在 API 34 标记弃用但仍可用，兼容旧机型
        nsd.resolveService(next, object : NsdManager.ResolveListener {
            override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                synchronized(lock) { resolving = false }
                pumpResolveQueue()
            }

            override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                synchronized(lock) { resolving = false }
                @Suppress("DEPRECATION")
                val host = serviceInfo.host?.hostAddress
                val name = serviceInfo.serviceName
                if (host != null && name != null && name != PERMISSION_PROBE_NAME &&
                    serviceInfo.port > 0
                ) {
                    synchronized(lock) {
                        // 发现已停止则不再回填列表
                        if (discoveryListener != null) {
                            roomsByName[name] = DiscoveredRoom(name, host, serviceInfo.port)
                        }
                    }
                    postRoomsChanged()
                }
                pumpResolveQueue()
            }
        })
    }

    private fun postRoomsChanged() {
        val rooms = synchronized(lock) { roomsByName.values.sortedBy { it.name } }
        postMain { callbacks?.onRoomsChanged(rooms) }
    }

    // MARK: 建房（主机）

    /**
     * 建房：开 TCP 监听（系统分配端口）并以 roomName 注册 NSD 服务
     * （与 iOS 一致建议传 "昵称的房间"）。返回监听端口，失败返回 -1 并回调 onError。
     * 已在建房时直接返回现有端口；客人状态下不能建房。
     * NSD 注册失败不拆房：手动 IP:端口仍可加入，仅回调 onError 提示。
     */
    fun createRoom(roomName: String): Int {
        synchronized(lock) {
            if (isHosting) return hostPort
            if (isGuest || guestConn != null) {
                postError("已加入房间，不能同时建房")
                return -1
            }
        }
        stopDiscovery()
        val server = try {
            ServerSocket().apply {
                reuseAddress = true
                bind(InetSocketAddress(0), 8)
            }
        } catch (e: Exception) {
            postError("建房失败：${e.message ?: "无法监听端口"}")
            return -1
        }
        synchronized(lock) {
            serverSocket = server
            hostPort = server.localPort
            isHosting = true
            hostConns.clear()
            pendingConns.clear()
        }
        acquireMulticastLock()
        registerService(roomName.trim().ifEmpty { "一起来掼蛋房间" }, server.localPort)
        acceptThread = Thread({
            while (true) {
                val socket = try {
                    server.accept()
                } catch (e: Exception) {
                    break // closeRoom 关闭监听后退出
                }
                acceptGuest(socket)
            }
        }, "lan-accept").apply { isDaemon = true; start() }
        startHeartbeat()
        return server.localPort
    }

    private fun registerService(roomName: String, port: Int) {
        val nsd = nsdManager ?: run {
            postError("房间广播失败：朋友可手动输入 ${hostAddress()} 加入")
            return
        }
        val info = NsdServiceInfo().apply {
            serviceName = roomName
            serviceType = SERVICE_TYPE
            setPort(port)
        }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {
                registeredRoomName = serviceInfo.serviceName
            }

            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                synchronized(lock) { if (registrationListener === this) registrationListener = null }
                if (isHosting) postError("房间广播失败：朋友可手动输入 ${hostAddress()} 加入")
            }

            override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
        }
        synchronized(lock) { registrationListener = listener }
        try {
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            synchronized(lock) { if (registrationListener === listener) registrationListener = null }
            postError("房间广播失败：朋友可手动输入 ${hostAddress()} 加入")
        }
    }

    private fun acceptGuest(socket: Socket) {
        val conn = Conn(socket)
        conn.onMessage = { msg -> hostHandle(conn, msg) }
        conn.onClose = { hostConnClosed(conn) }
        synchronized(lock) {
            if (!isHosting) {
                conn.close()
                return
            }
            pendingConns.add(conn)
        }
        conn.start()
    }

    private fun hostHandle(conn: Conn, msg: NetMsg) {
        when (msg.type) {
            "join" -> hostJoin(conn, msg)
            "ping" -> conn.send(NetMsg(type = "pong"))
            "pong" -> Unit // lastSeen 已在收行时更新
            "leave" -> conn.close() // onClose 统一走 onGuestDisconnect
            else -> {
                val seat = conn.seat
                if (seat >= 0) postMain { callbacks?.onGuestMsg(seat, msg) }
                // 未入座连接的 ready/play/pass/trustee 直接忽略（与 iOS 一致）
            }
        }
    }

    private fun hostJoin(conn: Conn, msg: NetMsg) {
        val nickname = (msg.nickname ?: "玩家").trim().ifEmpty { "玩家" }
        val token = msg.token ?: UUID.randomUUID().toString()
        conn.nickname = nickname
        conn.token = token
        val suggestedSeat = synchronized(lock) {
            if (conn.seat >= 0) conn.seat
            else (1..3).firstOrNull { !hostConns.containsKey(it) } ?: -1
        }
        val (accepted, rejectReason) =
            callGuestJoinOnMain(conn, suggestedSeat, nickname, token)
        if (!accepted && !conn.closed) {
            // 上层已用 rejectGuest 给原因则用其文案；已在回调里发过 error 的连接此处已关闭
            conn.send(
                NetMsg(
                    type = "error",
                    error = rejectReason ?: "房间已满或对局已开始"
                )
            )
            conn.close()
        }
    }

    /**
     * onGuestJoin 必须在主线程执行且要拿到返回值：读线程投递后阻塞等待。
     * joiningConn 只在主线程回调执行期间设置，多客人同时 join 也不会串扰
     * sendWelcome/rejectGuest 的目标连接。返回 (是否接受, rejectGuest 原因)。
     */
    private fun callGuestJoinOnMain(
        conn: Conn,
        seat: Int,
        nickname: String,
        token: String
    ): Pair<Boolean, String?> {
        fun invoke(): Pair<Boolean, String?> {
            joiningConn = conn
            joiningRejectReason = null
            return try {
                val accepted = callbacks?.onGuestJoin(seat, nickname, token) ?: false
                accepted to joiningRejectReason
            } catch (e: Exception) {
                false to joiningRejectReason
            } finally {
                if (joiningConn === conn) joiningConn = null
                joiningRejectReason = null
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) return invoke()
        var result: Pair<Boolean, String?> = false to null
        val latch = CountDownLatch(1)
        mainHandler.post {
            try {
                result = invoke()
            } finally {
                latch.countDown()
            }
        }
        return try {
            if (latch.await(JOIN_CALLBACK_TIMEOUT_SEC, TimeUnit.SECONDS)) result
            else false to null
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            false to null
        }
    }

    /**
     * 主机接受客人并绑定座位，随即发送 welcome{seat}。
     * 在 onGuestJoin 回调内调用时自动作用于正在加入的连接；
     * 回调外（异步分配座位）调用时传 token 精确定位待加入连接，
     * 不传 token 且只有一个待加入连接时作用于它。
     * 同座位已有旧连接（重连顶替）时旧连接被关闭且不触发 onGuestDisconnect。
     * 返回是否成功绑定并发 welcome。
     */
    fun sendWelcome(seat: Int, token: String? = null): Boolean {
        val conn = synchronized(lock) {
            val target = when {
                joiningConn != null && (token == null || joiningConn?.token == token) ->
                    joiningConn
                token != null -> pendingConns.firstOrNull { it.token == token }
                    ?: hostConns.values.firstOrNull { it.token == token }
                pendingConns.size == 1 -> pendingConns[0]
                else -> null
            } ?: return false
            // 解绑该连接原座位
            if (target.seat >= 0 && hostConns[target.seat] === target) {
                hostConns.remove(target.seat)
            }
            // 顶替同座位旧连接
            val old = hostConns[seat]
            if (old != null && old !== target) {
                old.seat = -1
                old.superseded = true
                old.close()
            }
            target.seat = seat
            target.superseded = false
            hostConns[seat] = target
            pendingConns.remove(target)
            target
        }
        conn.send(NetMsg(type = "welcome", seat = seat))
        return true
    }

    /**
     * 主机拒绝正在加入的客人并给出原因（在 onGuestJoin 内、返回 false 前调用；
     * 也可回调外带 token 调用，立即发 error 并断开）。返回是否定位到连接。
     */
    fun rejectGuest(error: String, token: String? = null): Boolean {
        val joining = joiningConn
        if (joining != null && (token == null || joining.token == token)) {
            joiningRejectReason = error // 由 hostJoin 在回调返回 false 后发送并断开
            return true
        }
        val conn = synchronized(lock) {
            when {
                token != null -> pendingConns.firstOrNull { it.token == token }
                pendingConns.size == 1 -> pendingConns[0]
                else -> null
            }
        } ?: return false
        conn.send(NetMsg(type = "error", error = error))
        conn.close()
        return true
    }

    private fun hostConnClosed(conn: Conn) {
        var disconnectSeat = -1
        synchronized(lock) {
            pendingConns.remove(conn)
            val seat = conn.seat
            if (seat >= 0 && hostConns[seat] === conn) {
                hostConns.remove(seat)
                if (!conn.superseded) disconnectSeat = seat
            }
            conn.seat = -1
        }
        if (disconnectSeat >= 0 && isHosting) {
            postMain { callbacks?.onGuestDisconnect(disconnectSeat) }
        }
    }

    /** 主机发消息给指定座位客人；座位无连接返回 false。 */
    fun sendTo(seat: Int, msg: NetMsg): Boolean {
        val conn = synchronized(lock) { hostConns[seat] } ?: return false
        conn.send(msg)
        return true
    }

    /** 主机广播同一条消息给所有已入座客人。 */
    fun broadcast(msg: NetMsg) {
        val conns = synchronized(lock) { hostConns.values.toList() }
        conns.forEach { it.send(msg) }
    }

    /** 主机广播大厅状态 lobby{seats,mode,started} 给所有已入座客人。 */
    fun broadcastLobby(seats: List<NetSeatInfo>, mode: String, started: Boolean) {
        broadcast(NetMsg(type = "lobby", seats = seats, mode = mode, started = started))
    }

    /** 主机给指定座位发对局快照（快照按收件人定制，逐个 sendTo）。 */
    fun sendSnapshot(seat: Int, snapshot: NetSnapshot): Boolean =
        sendTo(seat, NetMsg(type = "snapshot", snapshot = snapshot))

    /** 主机给指定座位发 error（如出牌被拒原因）。 */
    fun sendError(seat: Int, error: String): Boolean =
        sendTo(seat, NetMsg(type = "error", error = error))

    /**
     * 房主结束房间：给所有客人发 hostClosed 后拆除监听、注销 NSD、断开全部连接。
     * 不触发 onGuestDisconnect。
     */
    fun closeRoom() {
        val (conns, listener) = synchronized(lock) {
            if (!isHosting) return
            isHosting = false
            val all = hostConns.values.toList() + pendingConns.toList()
            hostConns.clear()
            pendingConns.clear()
            val l = registrationListener
            registrationListener = null
            registeredRoomName = null
            hostPort = -1
            all to l
        }
        conns.forEach { conn ->
            if (conn.seat >= 0) conn.send(NetMsg(type = "hostClosed"))
            conn.seat = -1
            conn.superseded = true // 主动拆房不走断线回调
            conn.close()
        }
        try {
            serverSocket?.close()
        } catch (e: Exception) {
        }
        serverSocket = null
        acceptThread = null
        if (listener != null) {
            try {
                nsdManager?.unregisterService(listener)
            } catch (e: Exception) {
            }
        }
        releaseMulticastLock()
        stopHeartbeatIfIdle()
    }

    // MARK: 加入房间（客人）

    /** 加入发现到的房间。 */
    fun join(room: DiscoveredRoom, nickname: String, token: String) {
        join(room.host, room.port, nickname, token)
    }

    /**
     * 连接主机并发送 join{nickname,token}（token 由上层持久化，
     * 重连时传同一 token 即可接回原座位）。结果走 onWelcome/onError。
     * 已有客人连接时先断开旧连接再连新的；建房状态下拒绝并回调 onError。
     */
    fun join(host: String, port: Int, nickname: String, token: String) {
        if (isHosting) {
            postError("已建房，不能同时加入房间")
            return
        }
        val name = nickname.trim()
        if (name.isEmpty()) {
            postError("先填个昵称")
            return
        }
        val generation = ++guestGeneration
        guestIntentionalClose = true
        guestConn?.close()
        guestConn = null
        mySeat = -1
        isGuest = false
        guestIntentionalClose = false
        Thread({
            val socket = Socket()
            try {
                socket.tcpNoDelay = true
                socket.keepAlive = true
                socket.connect(InetSocketAddress(host, port), CONNECT_TIMEOUT_MS)
            } catch (e: Exception) {
                try {
                    socket.close()
                } catch (ignored: Exception) {
                }
                if (generation == guestGeneration && !guestIntentionalClose) {
                    postError("连接失败，确认同一 WiFi 且房主已建房")
                }
                return@Thread
            }
            if (generation != guestGeneration) {
                try {
                    socket.close()
                } catch (ignored: Exception) {
                }
                return@Thread
            }
            val conn = Conn(socket)
            conn.onMessage = { msg -> guestHandle(conn, msg) }
            conn.onClose = { guestConnClosed(conn) }
            guestConn = conn
            conn.start()
            conn.send(NetMsg(type = "join", nickname = name, token = token))
            startHeartbeat()
        }, "lan-join").apply { isDaemon = true; start() }
    }

    /**
     * 手动输入 "IP:端口" 加入（NSD 发现不到时兜底）。
     * 格式不对回调 onError 并返回 false；格式正确开始连接返回 true。
     */
    fun joinManual(ipPort: String, nickname: String, token: String): Boolean {
        val parts = ipPort.trim().split(":")
        val port = if (parts.size == 2) parts[1].trim().toIntOrNull() else null
        if (parts.size != 2 || parts[0].trim().isEmpty() || port == null || port !in 1..65535) {
            postError("格式不对，填主机显示的 IP:端口，如 192.168.1.5:54321")
            return false
        }
        join(parts[0].trim(), port, nickname, token)
        return true
    }

    private fun guestHandle(conn: Conn, msg: NetMsg) {
        when (msg.type) {
            "welcome" -> {
                mySeat = msg.seat ?: -1
                isGuest = true
                stopDiscovery() // 与 iOS 一致：入房后停浏览
                val seat = mySeat
                postMain { callbacks?.onWelcome(seat) }
            }
            "lobby" -> postMain { callbacks?.onLobby(msg) }
            "snapshot" -> msg.snapshot?.let { snap ->
                postMain { callbacks?.onSnapshot(snap) }
            }
            "error" -> {
                val text = msg.error ?: "操作被拒绝"
                postMain { callbacks?.onError(text) }
                if (mySeat < 0) {
                    // 加入阶段被拒（满座/已开局）：主机随后断开，本端也主动关
                    guestIntentionalClose = true
                    conn.close()
                }
            }
            "hostClosed" -> {
                guestIntentionalClose = true
                postMain { callbacks?.onHostClosed() }
                conn.close()
            }
            "ping" -> conn.send(NetMsg(type = "pong"))
            "pong" -> Unit
            else -> Unit
        }
    }

    private fun guestConnClosed(conn: Conn) {
        if (guestConn !== conn) return
        guestConn = null
        val wasGuest = isGuest
        isGuest = false
        mySeat = -1
        stopHeartbeatIfIdle()
        if (!guestIntentionalClose) {
            // 意外断线：上层凭同一 token 重新 join 即可重连接回座位
            postError(if (wasGuest) "与主机断开连接" else "连接失败，确认同一 WiFi 且房主已建房")
        }
        guestIntentionalClose = false
    }

    /** 客人发消息给主机；未连接返回 false。 */
    fun send(msg: NetMsg): Boolean {
        val conn = guestConn ?: return false
        conn.send(msg)
        return true
    }

    fun sendReady(ready: Boolean): Boolean = send(NetMsg(type = "ready", ready = ready))

    fun sendPlay(cardIds: List<Int>): Boolean = send(NetMsg(type = "play", cardIds = cardIds))

    fun sendPass(): Boolean = send(NetMsg(type = "pass"))

    fun sendTrustee(on: Boolean): Boolean = send(NetMsg(type = "trustee", on = on))

    /**
     * 离开：客人发 leave 后断开；主机则等同 closeRoom() 解散房间。
     * 主动离开不触发 onError/onHostClosed/onGuestDisconnect。
     */
    fun leave() {
        if (isHosting) {
            closeRoom()
            return
        }
        guestGeneration++
        guestIntentionalClose = true
        val conn = guestConn
        guestConn = null
        isGuest = false
        mySeat = -1
        if (conn != null) {
            conn.send(NetMsg(type = "leave"))
            conn.close()
        }
        stopHeartbeatIfIdle()
    }

    // MARK: 心跳（5 秒 ping，20 秒无消息判死，与 iOS 一致）

    private fun startHeartbeat() {
        synchronized(lock) {
            if (heartbeatExec != null) return
            val exec = Executors.newSingleThreadScheduledExecutor { r ->
                Thread(r, "lan-heartbeat").apply { isDaemon = true }
            }
            heartbeatExec = exec
            exec.scheduleWithFixedDelay({
                try {
                    heartbeatTick()
                } catch (e: Exception) {
                    // 单次心跳异常不终止后续调度
                }
            }, HEARTBEAT_SEC, HEARTBEAT_SEC, TimeUnit.SECONDS)
        }
    }

    private fun stopHeartbeatIfIdle() {
        if (isHosting || guestConn != null) return
        val exec = synchronized(lock) {
            val e = heartbeatExec
            heartbeatExec = null
            e
        }
        exec?.shutdownNow()
    }

    private fun heartbeatTick() {
        val now = System.currentTimeMillis()
        if (isHosting) {
            val bound = synchronized(lock) { hostConns.values.toList() }
            for (conn in bound) {
                if (now - conn.lastSeenMs > TIMEOUT_MS) conn.close() // 走 onGuestDisconnect
                else conn.send(NetMsg(type = "ping"))
            }
            val pending = synchronized(lock) { pendingConns.toList() }
            for (conn in pending) {
                if (conn !== joiningConn && now - conn.lastSeenMs > TIMEOUT_MS) conn.close()
            }
        }
        val guest = guestConn
        if (guest != null && !isHosting) {
            if (now - guest.lastSeenMs > TIMEOUT_MS) guest.close() // 走断线 onError
            else guest.send(NetMsg(type = "ping"))
        }
    }

    // MARK: 组播锁 / 主线程投递

    private fun acquireMulticastLock() {
        synchronized(lock) {
            multicastUsers++
            if (multicastLock == null) {
                try {
                    val wifi = appCtx.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                    multicastLock = wifi?.createMulticastLock("yiqilaiguandan-lan")?.apply {
                        setReferenceCounted(false)
                    }
                } catch (e: Exception) {
                    multicastLock = null
                }
            }
            try {
                if (multicastLock?.isHeld != true) multicastLock?.acquire()
            } catch (e: Exception) {
                // 无组播锁时部分机型收不到 mDNS，手动 IP 仍可用
            }
        }
    }

    private fun releaseMulticastLock() {
        synchronized(lock) {
            if (multicastUsers > 0) multicastUsers--
            if (multicastUsers == 0) {
                try {
                    if (multicastLock?.isHeld == true) multicastLock?.release()
                } catch (e: Exception) {
                }
            }
        }
    }

    private fun postMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block()
        else mainHandler.post { block() }
    }

    private fun postError(message: String) {
        postMain { callbacks?.onError(message) }
    }

    // MARK: - 单条 TCP 连接（JSON 行协议）

    private inner class Conn(private val socket: Socket) {
        var onMessage: ((NetMsg) -> Unit)? = null
        var onClose: (() -> Unit)? = null
        @Volatile var seat: Int = -1          // 主机侧已分配座位（-1 未加入）
        @Volatile var nickname: String = ""
        @Volatile var token: String = ""
        @Volatile var superseded: Boolean = false // 被同座位新连接顶替/拆房，不报断线
        @Volatile var closed: Boolean = false
            private set
        @Volatile var lastSeenMs: Long = System.currentTimeMillis()
            private set

        private val writeExec = Executors.newSingleThreadExecutor { r ->
            Thread(r, "lan-write").apply { isDaemon = true }
        }
        private var closeFired = false

        fun start() {
            try {
                socket.tcpNoDelay = true
                socket.keepAlive = true
            } catch (e: Exception) {
            }
            Thread({
                try {
                    val reader = BufferedReader(
                        InputStreamReader(socket.getInputStream(), Charsets.UTF_8)
                    )
                    while (true) {
                        val line = reader.readLine() ?: break
                        lastSeenMs = System.currentTimeMillis()
                        if (line.isEmpty() || line.length > MAX_LINE_CHARS) continue
                        val msg = NetMsg.parse(line) ?: continue // 坏行跳过
                        onMessage?.invoke(msg)
                        if (closed) break
                    }
                } catch (e: Exception) {
                    // 断开/被 close() 关闭都走统一关闭流程
                } finally {
                    fireClose()
                }
            }, "lan-read").apply { isDaemon = true; start() }
        }

        /** 任意线程可调用：入队串行写出，保证行协议顺序不交错。 */
        fun send(msg: NetMsg) {
            if (closed) return
            val bytes = (msg.toJsonString() + "\n").toByteArray(Charsets.UTF_8)
            try {
                writeExec.execute {
                    try {
                        val out: OutputStream = socket.getOutputStream()
                        out.write(bytes)
                        out.flush()
                    } catch (e: Exception) {
                        close()
                    }
                }
            } catch (e: Exception) {
                // 写线程已关闭
            }
        }

        fun close() {
            if (closed) {
                fireClose()
                return
            }
            closed = true
            // 给已排队的消息（如 hostClosed/error/leave）留一瞬写出机会再关 socket：
            // 写队列串行执行，排一个关 socket 任务在其后即可保证先写后关。
            try {
                writeExec.execute {
                    try {
                        socket.close()
                    } catch (e: Exception) {
                    }
                }
            } catch (e: Exception) {
                try {
                    socket.close()
                } catch (ignored: Exception) {
                }
            }
            writeExec.shutdown()
            fireClose()
        }

        private fun fireClose() {
            val shouldFire = synchronized(this) {
                if (closeFired) false else {
                    closeFired = true
                    closed = true
                    true
                }
            }
            if (shouldFire) onClose?.invoke()
        }
    }
}
