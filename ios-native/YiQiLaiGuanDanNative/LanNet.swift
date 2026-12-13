// LanNet.swift
// 「一起来掼蛋」局域网联机（v2.1.0，M1）
//
// 架构：建房手机为主机权威（复用 GameViewModel 状态机 seat0=房主），
// 其他手机为客人，镜像主机广播的快照并把座位旋转到自己在底部
// （牌桌视觉/布局零改动）。传输 TCP + JSON 行协议（Network
// framework），Bonjour/mDNS 自动发现（_yiqilaiguandan._tcp），
// 输主机 IP:端口兜底。协议与将来互联网房间号共用（消息结构不变，
// 只换连接地址）。防作弊：快照只下发本人手牌（已出完看对家牌
// 除外，与单机功能一致），出牌由主机校验轮次/手牌/牌型/大小。
//
// 单机可验证（Hayden 只有一台设备）：
//  · 建房后不满 4 人 AI 补位，房主一人可直接开局打完；
//  · 大厅「联机自测」：本机回环 3 个虚拟客户端经 TCP 连入本机
//    房间自动打一局，逐项显示连接/加入/发牌/同步/结算结果。

import Foundation
import Network
import SwiftUI
import UIKit

// MARK: - 协议消息（JSON 行协议，一行一条）

struct NetSeatInfo: Codable, Equatable {
    var seat: Int
    var nickname: String
    var avatar: String
    var human: Bool
    var ready: Bool
    var online: Bool
}

struct NetTablePlay: Codable {
    var seat: Int          // 主机坐标座位
    var cardIds: [Int]     // 空 = 不出
}

struct NetEvent: Codable {
    var seq: Int
    var kind: String       // play / pass
    var seat: Int          // 主机坐标座位
    var cardIds: [Int]
    var bubble: String
}

struct NetVoice: Codable {
    var seq: Int
    var seat: Int          // 主机坐标座位
    var key: String
}

struct NetSettlement: Codable {
    var finished: [Int]    // 主机坐标名次顺序
    var winTeam: Int       // 0 = 偶数座位队，1 = 奇数座位队
    var partnerRank: Int   // 2/3/4
    var up: Int
    var matchWin: Bool
    var bombCount: Int
    var roundLevelAfter: Int
}

/// 主机 → 单个客人的对局快照（按收件人定制：只含本人手牌）。
struct NetSnapshot: Codable {
    var phase: String      // dealing/tribute/playing/settlement
    var mode: String       // quick/full
    var yourSeat: Int
    var handIds: [Int]
    var partnerHandIds: [Int]   // 本人已出完时才下发对家手牌，否则空
    var counts: [Int]
    var names: [String]
    var avatars: [String]
    var humanSeats: [Int]
    var trusteeSeats: [Int]
    var onlineSeats: [Int]
    var currentSeat: Int
    var firstMarkSeat: Int
    var aiThinkingSeat: Int
    var lastPlaySeat: Int       // -1 = 无
    var lastPlayIds: [Int]
    var tablePlays: [NetTablePlay]
    var finished: [Int]
    var roundLevel: Int
    var teamLevelIdx: [Int]
    var countdown: Int
    var message: String
    var tributeNote: String
    var bubble: [String: String]  // 主机座位 -> 气泡文字
    var settlement: NetSettlement?
    var matchOver: Bool
    var event: NetEvent?
    var voices: [NetVoice]
    var dealSeq: Int
}

struct NetMsg: Codable {
    var type: String
    // join / welcome
    var nickname: String? = nil
    var token: String? = nil
    var seat: Int? = nil
    // lobby
    var seats: [NetSeatInfo]? = nil
    var mode: String? = nil
    var started: Bool? = nil
    // ready / trustee
    var ready: Bool? = nil
    var on: Bool? = nil
    // play
    var cardIds: [Int]? = nil
    // snapshot / error
    var snapshot: NetSnapshot? = nil
    var error: String? = nil
}

// MARK: - 单条 TCP 连接（JSON 行协议）

final class NetConn {
    let conn: NWConnection
    var onMessage: ((NetMsg) -> Void)? = nil
    var onClose: (() -> Void)? = nil
    private var buffer = Data()
    private var closed = false
    var lastSeen = Date()
    var seat: Int = -1     // 主机侧：已分配座位（-1 未加入）

    init(_ conn: NWConnection) {
        self.conn = conn
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .failed, .cancelled:
                self.fireClose()
            default:
                break
            }
        }
        conn.start(queue: .main)
        receive()
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, isComplete, error in
            guard let self = self, !self.closed else { return }
            if let data = data, !data.isEmpty {
                self.lastSeen = Date()
                self.buffer.append(data)
                self.drainLines()
            }
            if isComplete || error != nil {
                self.fireClose()
                return
            }
            self.receive()
        }
    }

    private func drainLines() {
        while let idx = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<idx)
            buffer.removeSubrange(buffer.startIndex...idx)
            if line.isEmpty { continue }
            if let msg = try? JSONDecoder().decode(NetMsg.self, from: line) {
                onMessage?(msg)
            }
        }
        // 防异常大包撑爆内存
        if buffer.count > 1_048_576 { buffer.removeAll() }
    }

    func send(_ msg: NetMsg) {
        guard !closed,
              let data = try? JSONEncoder().encode(msg) else { return }
        var payload = data
        payload.append(0x0A)
        conn.send(content: payload, completion: .contentProcessed { _ in })
    }

    func close() {
        if closed { return }
        closed = true
        conn.cancel()
    }

    private func fireClose() {
        if closed { return }
        closed = true
        onClose?()
    }
}

// MARK: - 局域网管理器

enum LanState {
    case idle        // 大厅未建房未加入（浏览房间）
    case hosting     // 已建房等待/对局中（主机）
    case guest       // 已加入房间等待/对局中（客人）
}

struct DiscoveredRoom: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var endpoint: NWEndpoint

    static func == (a: DiscoveredRoom, b: DiscoveredRoom) -> Bool {
        return a.name == b.name
    }
}

final class LanManager: ObservableObject {
    @Published var showLobby = false
    @Published var state: LanState = .idle
    @Published var nickname: String {
        didSet { UserDefaults.standard.set(nickname, forKey: "lan.nickname") }
    }
    @Published var rooms: [DiscoveredRoom] = []
    @Published var seats: [NetSeatInfo] = []
    @Published var mode: GameMode = .full
    @Published var mySeat: Int = -1
    @Published var myReady = false
    @Published var inGame = false
    @Published var hostAddress = ""     // 主机显示 IP:端口
    @Published var statusText = ""
    @Published var errorText = ""
    @Published var manualIP = ""
    @Published var selfTestRunning = false
    @Published var selfTestLines: [String] = []

    weak var vm: GameViewModel? = nil

    private var listener: NWListener? = nil
    private var browser: NWBrowser? = nil
    private var hostConns: [Int: NetConn] = [:]       // 主机：座位 -> 连接
    private var pendingConns: [NetConn] = []          // 主机：未发 join 的连接
    private var guestConn: NetConn? = nil             // 客人：到主机的连接
    private var seatTokens: [Int: String] = [:]
    private var seatNames: [Int: String] = [:]
    private var seatAvatars: [Int: String] = [:]
    private var seatReady: [Int: Bool] = [:]
    private var guestEndpoint: NWEndpoint? = nil
    private var guestHostPort: (String, UInt16)? = nil
    private var reconnectTries = 0
    private var heartbeat: Timer? = nil
    private var selfTest: LanSelfTest? = nil

    private let serviceType = "_yiqilaiguandan._tcp"
    private var myToken: String {
        if let t = UserDefaults.standard.string(forKey: "lan.token") {
            return t
        }
        let t = UUID().uuidString
        UserDefaults.standard.set(t, forKey: "lan.token")
        return t
    }

    init() {
        nickname = UserDefaults.standard.string(forKey: "lan.nickname")
            ?? "玩家\(Int.random(in: 100...999))"
    }

    var isHost: Bool { state == .hosting }
    var humanCount: Int { seats.filter { $0.human }.count }
    var allGuestsReady: Bool {
        seats.filter { $0.human && $0.seat != 0 && $0.online }
            .allSatisfy { $0.ready }
    }

    // MARK: 大厅开关

    func openLobby() {
        showLobby = true
        errorText = ""
        if state == .idle {
            // v2.1.6：进联机页立即主动触发本地网络权限弹窗
            // （浏览 + 临时监听双路），不等点建房才发现没权限。
            // 另一台设备曾完全不弹窗：只浏览时部分 iOS 版本/
            // 侧载签名下弹窗不触发，加 Bonjour 服务注册监听
            // 强制系统走本地网络授权流程。
            startBrowsing()
            probeLocalNetworkPermission()
            refreshSeatsPreview()
        }
    }

    /// 本地网络权限探测监听：注册一个临时 Bonjour 服务触发
    /// 系统「访问本地网络」弹窗，就绪后立即取消，不占房间。
    private var permissionProbe: NWListener?
    private func probeLocalNetworkPermission() {
        guard permissionProbe == nil, state == .idle else { return }
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        guard let probe = try? NWListener(using: params) else { return }
        probe.service = NWListener.Service(
            name: "一起来掼蛋权限检测", type: serviceType)
        probe.newConnectionHandler = { $0.cancel() }
        probe.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch state {
                case .ready:
                    // 权限已允许，探测完成
                    probe.cancel()
                    if self.permissionProbe === probe {
                        self.permissionProbe = nil
                    }
                case .failed, .waiting:
                    self.errorText = Self.localNetworkGuidance
                    probe.cancel()
                    if self.permissionProbe === probe {
                        self.permissionProbe = nil
                    }
                default:
                    break
                }
            }
        }
        permissionProbe = probe
        probe.start(queue: .main)
    }

    static let localNetworkGuidance =
        "没有本地网络权限：请打开 设置 → 隐私与安全性 → 本地网络 → 打开「一起来掼蛋·原生」，再回来重试"

    func closeLobby() {
        // 对局中关大厅只是回牌桌；等待中关大厅 = 离开房间
        showLobby = false
        if !inGame && state != .idle {
            leaveRoom()
        }
        if state == .idle {
            stopBrowsing()
        }
    }

    private func refreshSeatsPreview() {
        if state == .idle {
            seats = (0..<4).map {
                NetSeatInfo(seat: $0, nickname: $0 == 0 ? nickname : "",
                            avatar: $0 == 0 ? "AvatarSelf" : "",
                            human: $0 == 0, ready: $0 == 0, online: $0 == 0)
            }
        }
    }

    // MARK: 房间发现（客人浏览）

    private func startBrowsing() {
        stopBrowsing()
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: serviceType, domain: nil),
                          using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self = self else { return }
            var found: [DiscoveredRoom] = []
            for r in results {
                if case .service(let name, _, _, _) = r.endpoint,
                   name != "一起来掼蛋权限检测" {
                    found.append(DiscoveredRoom(name: name,
                                                endpoint: r.endpoint))
                }
            }
            DispatchQueue.main.async {
                self.rooms = found.sorted { $0.name < $1.name }
            }
        }
        b.stateUpdateHandler = { [weak self] s in
            if case .failed = s {
                DispatchQueue.main.async {
                    self?.errorText = Self.localNetworkGuidance
                }
            }
            if case .waiting = s {
                DispatchQueue.main.async {
                    self?.errorText = Self.localNetworkGuidance
                }
            }
        }
        browser = b
        b.start(queue: .main)
    }

    private func stopBrowsing() {
        browser?.cancel()
        browser = nil
        rooms = []
    }

    // MARK: 建房（主机）

    func createRoom() {
        guard state == .idle else { return }
        permissionProbe?.cancel()
        permissionProbe = nil
        errorText = ""
        let name = nickname.trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            errorText = "先填个昵称"
            return
        }
        nickname = name
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params)
            l.service = NWListener.Service(name: "\(name)的房间",
                                           type: serviceType)
            l.newConnectionHandler = { [weak self] conn in
                DispatchQueue.main.async { self?.accept(conn) }
            }
            l.stateUpdateHandler = { [weak self] s in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    switch s {
                    case .ready:
                        let port = l.port?.rawValue ?? 0
                        self.hostAddress = "\(Self.localIP()):\(port)"
                        self.statusText = "房间已创建，等待朋友加入（不满 4 人 AI 补位，可直接开始）"
                    case .failed:
                        self.errorText = "建房失败。" + Self.localNetworkGuidance
                        self.teardownHost()
                    default:
                        break
                    }
                }
            }
            listener = l
            state = .hosting
            mySeat = 0
            inGame = false
            seatTokens = [0: myToken]
            seatNames = [0: name]
            seatAvatars = [0: "AvatarSelf"]
            seatReady = [0: true]
            hostConns = [:]
            pendingConns = []
            stopBrowsing()
            l.start(queue: .main)
            UIApplication.shared.isIdleTimerDisabled = true
            startHeartbeat()
            publishLobby()
        } catch {
            errorText = "建房失败：\(error.localizedDescription)"
        }
    }

    private func accept(_ raw: NWConnection) {
        let c = NetConn(raw)
        pendingConns.append(c)
        c.onMessage = { [weak self, weak c] msg in
            guard let self = self, let c = c else { return }
            self.hostHandle(c, msg)
        }
        c.onClose = { [weak self, weak c] in
            guard let self = self, let c = c else { return }
            self.hostConnClosed(c)
        }
        c.start()
    }

    private func hostHandle(_ c: NetConn, _ msg: NetMsg) {
        switch msg.type {
        case "join":
            hostJoin(c, msg)
        case "ready":
            guard c.seat >= 0 else { return }
            seatReady[c.seat] = msg.ready ?? false
            publishLobby()
        case "play":
            guard c.seat >= 0, let vm = vm else { return }
            if let err = vm.netRemotePlay(seat: c.seat,
                                          cardIds: msg.cardIds ?? []) {
                c.send(NetMsg(type: "error", error: err))
            }
        case "pass":
            guard c.seat >= 0, let vm = vm else { return }
            if let err = vm.netRemotePass(seat: c.seat) {
                c.send(NetMsg(type: "error", error: err))
            }
        case "trustee":
            guard c.seat >= 0 else { return }
            vm?.netSetTrustee(seat: c.seat, on: msg.on ?? false)
        case "leave":
            hostConnClosed(c)
            c.close()
        case "ping":
            c.send(NetMsg(type: "pong"))
        default:
            break
        }
    }

    private func hostJoin(_ c: NetConn, _ msg: NetMsg) {
        let name = (msg.nickname ?? "玩家")
            .trimmingCharacters(in: .whitespaces)
        let token = msg.token ?? UUID().uuidString
        // 重连：token 对上已分配座位（掉线托管中）则接回
        if let seat = seatTokens.first(where: { $0.value == token })?.key,
           seat != 0 {
            hostConns[seat]?.close()
            hostConns[seat] = c
            c.seat = seat
            pendingConns.removeAll { $0 === c }
            seatNames[seat] = name.isEmpty ? (seatNames[seat] ?? "玩家") : name
            c.send(NetMsg(type: "welcome", seat: seat))
            publishLobby()
            if inGame {
                vm?.netSeatReconnected(seat: seat)
                sendSnapshot(to: seat)
            }
            return
        }
        if inGame {
            c.send(NetMsg(type: "error", error: "对局已开始，无法加入"))
            c.close()
            return
        }
        guard let seat = (1...3).first(where: { seatTokens[$0] == nil })
        else {
            c.send(NetMsg(type: "error", error: "房间已满"))
            c.close()
            return
        }
        seatTokens[seat] = token
        seatNames[seat] = name.isEmpty ? "玩家\(seat)" : name
        seatAvatars[seat] = Self.guestAvatar(seat: seat)
        seatReady[seat] = false
        hostConns[seat] = c
        c.seat = seat
        pendingConns.removeAll { $0 === c }
        c.send(NetMsg(type: "welcome", seat: seat))
        publishLobby()
    }

    private func hostConnClosed(_ c: NetConn) {
        pendingConns.removeAll { $0 === c }
        guard c.seat >= 0, hostConns[c.seat] === c else { return }
        let seat = c.seat
        hostConns[seat] = nil
        if inGame {
            // 对局中掉线：座位保留，AI 托管继续，可重连接回
            vm?.netSeatDisconnected(seat: seat)
        } else {
            seatTokens[seat] = nil
            seatNames[seat] = nil
            seatAvatars[seat] = nil
            seatReady[seat] = nil
        }
        publishLobby()
    }

    private static func guestAvatar(seat: Int) -> String {
        // 客人头像按座位固定分配（与语音性别池对应：1/2 男声、3 女声）
        switch seat {
        case 1: return "AvatarMale1"
        case 2: return "AvatarMale2"
        default: return "AvatarFemale1"
        }
    }

    private func publishLobby() {
        guard isHost else { return }
        seats = (0..<4).map { seat in
            if let name = seatNames[seat] {
                return NetSeatInfo(
                    seat: seat, nickname: name,
                    avatar: seatAvatars[seat] ?? "",
                    human: true, ready: seatReady[seat] ?? false,
                    online: seat == 0 || hostConns[seat] != nil)
            }
            return NetSeatInfo(seat: seat, nickname: "AI 补位",
                               avatar: "", human: false,
                               ready: true, online: true)
        }
        let msg = NetMsg(type: "lobby", seats: seats,
                         mode: mode == .quick ? "quick" : "full",
                         started: inGame)
        for (_, c) in hostConns { c.send(msg) }
    }

    func setMode(_ m: GameMode) {
        mode = m
        publishLobby()
    }

    /// 房主开始：不满 4 人 AI 补位（单人也可直接开局验证）。
    func hostStartGame() {
        guard isHost, !inGame, let vm = vm else { return }
        inGame = true
        // 自测时大厅保持打开看进度，普通开局关大厅进牌桌
        showLobby = selfTestRunning
        publishLobby()
        var names: [Int: String] = [:]
        var avatars: [Int: String] = [:]
        for (seat, name) in seatNames { names[seat] = name }
        for (seat, av) in seatAvatars { avatars[seat] = av }
        vm.startLanGame(mode: mode, humanNames: names,
                        humanAvatars: avatars,
                        selfTestFast: selfTestRunning)
    }

    /// 主机广播快照给所有客人（GameViewModel 状态变化时调用）。
    func broadcastSnapshot() {
        guard isHost, inGame, let vm = vm else { return }
        for (seat, c) in hostConns {
            c.send(NetMsg(type: "snapshot",
                          snapshot: vm.makeNetSnapshot(forSeat: seat,
                                                       onlineSeats: onlineSeatList())))
        }
    }

    private func sendSnapshot(to seat: Int) {
        guard let vm = vm, let c = hostConns[seat] else { return }
        c.send(NetMsg(type: "snapshot",
                      snapshot: vm.makeNetSnapshot(forSeat: seat,
                                                   onlineSeats: onlineSeatList())))
    }

    private func onlineSeatList() -> [Int] {
        var list = [0]
        for seat in 1...3 where hostConns[seat] != nil { list.append(seat) }
        return list
    }

    private func teardownHost() {
        listener?.cancel()
        listener = nil
        for (_, c) in hostConns { c.close() }
        for c in pendingConns { c.close() }
        hostConns = [:]
        pendingConns = []
        seatTokens = [:]
        seatNames = [:]
        seatAvatars = [:]
        seatReady = [:]
        state = .idle
        mySeat = -1
        inGame = false
        hostAddress = ""
        UIApplication.shared.isIdleTimerDisabled = false
        stopHeartbeat()
        refreshSeatsPreview()
    }

    /// 房主结束房间（回首页/快速一局结算回首页）：通知客人后拆除。
    func endRoomAsHost() {
        guard isHost else { return }
        for (_, c) in hostConns {
            c.send(NetMsg(type: "hostClosed"))
        }
        teardownHost()
        vm?.netReset()
    }

    // MARK: 加入房间（客人）

    func join(room: DiscoveredRoom) {
        guestEndpoint = room.endpoint
        guestHostPort = nil
        connectGuest(to: room.endpoint)
    }

    func joinManual() {
        let text = manualIP.trimmingCharacters(in: .whitespaces)
        let parts = text.split(separator: ":")
        guard parts.count == 2, let port = UInt16(parts[1]) else {
            errorText = "格式不对，填主机显示的 IP:端口，如 192.168.1.5:54321"
            return
        }
        let host = String(parts[0])
        guestEndpoint = nil
        guestHostPort = (host, port)
        connectGuest(to: .hostPort(host: NWEndpoint.Host(host),
                                   port: NWEndpoint.Port(rawValue: port)!))
    }

    private func connectGuest(to endpoint: NWEndpoint) {
        let name = nickname.trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            errorText = "先填个昵称"
            return
        }
        nickname = name
        errorText = ""
        statusText = "正在连接房间…"
        guestConn?.close()
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let raw = NWConnection(to: endpoint, using: params)
        let c = NetConn(raw)
        guestConn = c
        c.onMessage = { [weak self] msg in self?.guestHandle(msg) }
        c.onClose = { [weak self, weak c] in
            guard let self = self, let c = c,
                  self.guestConn === c else { return }
            self.guestDisconnected()
        }
        // NetConn.start 会设置 stateUpdateHandler，之后链式追加 join
        c.start()
        let prev = raw.stateUpdateHandler
        raw.stateUpdateHandler = { [weak self, weak c] state in
            prev?(state)
            guard let self = self, let c = c else { return }
            if case .ready = state {
                c.send(NetMsg(type: "join", nickname: name,
                              token: self.myToken))
            }
        }
        startHeartbeat()
    }

    private func guestHandle(_ msg: NetMsg) {
        switch msg.type {
        case "welcome":
            mySeat = msg.seat ?? -1
            state = .guest
            reconnectTries = 0
            statusText = inGame ? "已重连回对局" : "已加入房间，点准备等房主开始"
            stopBrowsing()
        case "lobby":
            if let s = msg.seats { seats = s }
            if let m = msg.mode { mode = m == "quick" ? .quick : .full }
            if msg.started == true && !inGame {
                inGame = true
                showLobby = false
            }
            if mySeat >= 0, let me = seats.first(where: { $0.seat == mySeat }) {
                myReady = me.ready
            }
        case "snapshot":
            guard let snap = msg.snapshot, let vm = vm else { return }
            if !inGame {
                inGame = true
                showLobby = false
            }
            vm.applyNetSnapshot(snap)
        case "error":
            errorText = msg.error ?? "操作被拒绝"
            vm?.message = msg.error ?? vm?.message ?? ""
            if state == .idle {
                statusText = ""
                guestConn?.close()
                guestConn = nil
            }
        case "hostClosed":
            guestRoomEnded(text: "房主已结束房间")
        default:
            break
        }
    }

    private func guestDisconnected() {
        guestConn = nil
        if inGame && state == .guest {
            // 对局中断线：自动重连几次（token 接回座位）
            reconnectTries += 1
            if reconnectTries <= 6 {
                vm?.message = "与主机断开，正在重连（第 \(reconnectTries) 次）…"
                let endpoint = guestEndpoint
                let hp = guestHostPort
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    [weak self] in
                    guard let self = self, self.state == .guest,
                          self.guestConn == nil else { return }
                    if let endpoint = endpoint {
                        self.connectGuest(to: endpoint)
                    } else if let hp = hp {
                        self.connectGuest(to: .hostPort(
                            host: NWEndpoint.Host(hp.0),
                            port: NWEndpoint.Port(rawValue: hp.1)!))
                    }
                }
                return
            }
            guestRoomEnded(text: "主机已断开，对局结束")
        } else if state == .guest {
            guestRoomEnded(text: "与房间断开连接")
        } else {
            statusText = ""
            if errorText.isEmpty {
                errorText = "连接失败，确认同一 WiFi 且房主已建房"
            }
        }
    }

    private func guestRoomEnded(text: String) {
        guestConn?.close()
        guestConn = nil
        state = .idle
        mySeat = -1
        myReady = false
        inGame = false
        stopHeartbeat()
        vm?.netReset()
        vm?.goHome()
        vm?.message = text
        statusText = text
        refreshSeatsPreview()
        if showLobby { startBrowsing() }
    }

    func toggleReady() {
        guard state == .guest else { return }
        myReady = !myReady
        guestConn?.send(NetMsg(type: "ready", ready: myReady))
    }

    func leaveRoom() {
        // 中途离开自测/房间必须清自测加速（v2.1.1），
        // 不能残留影响之后所有模式的发牌动画。
        if selfTestRunning {
            selfTest?.cancel()
            selfTestRunning = false
            selfTest = nil
        }
        vm?.netSelfTestFast = false
        if isHost {
            endRoomAsHost()
            statusText = "房间已解散"
            if showLobby { startBrowsing() }
        } else if state == .guest {
            guestConn?.send(NetMsg(type: "leave"))
            guestRoomEnded(text: "已离开房间")
        }
    }

    // MARK: 客人发送操作

    func guestSendPlay(cardIds: [Int]) {
        guestConn?.send(NetMsg(type: "play", cardIds: cardIds))
    }

    func guestSendPass() {
        guestConn?.send(NetMsg(type: "pass"))
    }

    func guestSendTrustee(_ on: Bool) {
        guestConn?.send(NetMsg(type: "trustee", on: on))
    }

    // MARK: 心跳

    private func startHeartbeat() {
        stopHeartbeat()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 5.0,
                                         repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.isHost {
                for (_, c) in self.hostConns {
                    c.send(NetMsg(type: "ping"))
                    if Date().timeIntervalSince(c.lastSeen) > 20 {
                        c.close()
                        self.hostConnClosed(c)
                    }
                }
            } else if self.state == .guest {
                self.guestConn?.send(NetMsg(type: "ping"))
            }
        }
    }

    private func stopHeartbeat() {
        heartbeat?.invalidate()
        heartbeat = nil
    }

    // MARK: 本机 IP

    static func localIP() -> String {
        var address = "未知IP"
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return address
        }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let flags = Int32(p.pointee.ifa_flags)
            if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0,
               let addr = p.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: p.pointee.ifa_name)
                if name == "en0" {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                                &host, socklen_t(host.count),
                                nil, 0, NI_NUMERICHOST)
                    address = String(cString: host)
                    break
                }
            }
            ptr = p.pointee.ifa_next
        }
        return address
    }

    // MARK: 联机自测（本机回环虚拟客户端）

    func runSelfTest() {
        guard !selfTestRunning, state == .idle, let vm = vm else {
            if state != .idle {
                errorText = "先离开当前房间再自测"
            }
            return
        }
        selfTestRunning = true
        selfTestLines = ["开始自测：本机建房 + 3 个虚拟客户端回环加入…"]
        let test = LanSelfTest(manager: self, vm: vm)
        selfTest = test
        test.run { [weak self] lines in
            guard let self = self else { return }
            self.selfTestLines = lines
            self.selfTestRunning = false
            self.selfTest = nil
        }
    }

    func selfTestLog(_ line: String) {
        selfTestLines.append(line)
    }

    /// 自测用：直接以指定昵称建房并返回监听端口（回环连接）。
    func createRoomForSelfTest() -> UInt16? {
        createRoom()
        return listener?.port?.rawValue
    }

    var listenerPort: UInt16? { listener?.port?.rawValue }
}

// MARK: - 联机自测：3 个虚拟客户端自动打一局

/// 虚拟客户端经 127.0.0.1 TCP 连入本机房间，走与真客人完全相同
/// 的协议：join → ready → 收快照 → 轮到自己用 AI 决策出牌/不出。
/// 房主座位开托管由 AI 代打。自测加速：AI 思考与发牌衔接缩短。
final class LanSelfTest {
    private weak var manager: LanManager?
    private weak var vm: GameViewModel?
    private var clients: [NetConn] = []
    private var seatsJoined: Set<Int> = []
    private var handsOK: Set<Int> = []
    private var playEvents = 0
    private var lastEventSeq = 0
    private var settlementSeats: Set<Int> = []
    private var syncChecked = false
    private var syncOK = false
    private var finished = false
    private var completion: (([String]) -> Void)? = nil
    private var lines: [String] = []

    init(manager: LanManager, vm: GameViewModel) {
        self.manager = manager
        self.vm = vm
    }

    private func log(_ s: String) {
        lines.append(s)
        manager?.selfTestLog(s)
    }

    func run(completion: @escaping ([String]) -> Void) {
        self.completion = completion
        guard let manager = manager, let vm = vm else {
            finish(ok: false, reason: "内部错误")
            return
        }
        manager.mode = .quick
        _ = manager.createRoomForSelfTest()
        // 等监听就绪拿到端口
        waitPort(tries: 0) { [weak self] port in
            guard let self = self else { return }
            guard let port = port else {
                self.log("✗ 建房失败（监听未就绪）")
                self.finish(ok: false, reason: "建房失败")
                return
            }
            self.log("✓ 本机建房成功，端口 \(port)")
            vm.netSelfTestFast = true
            for i in 1...3 {
                self.connectVirtual(index: i, port: port)
            }
            // 超时兜底
            DispatchQueue.main.asyncAfter(deadline: .now() + 240) {
                [weak self] in
                guard let self = self, !self.finished else { return }
                self.log("✗ 自测超时（240 秒未打完）")
                self.finish(ok: false, reason: "超时")
            }
        }
    }

    private func waitPort(tries: Int, done: @escaping (UInt16?) -> Void) {
        if let port = manager?.listenerPort, port != 0 {
            done(port)
            return
        }
        if tries > 30 {
            done(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            [weak self] in
            self?.waitPort(tries: tries + 1, done: done)
        }
    }

    private func connectVirtual(index: Int, port: UInt16) {
        let raw = NWConnection(
            to: .hostPort(host: "127.0.0.1",
                          port: NWEndpoint.Port(rawValue: port)!),
            using: .tcp)
        let c = NetConn(raw)
        clients.append(c)
        var mySeat = -1
        var lastActedKey = ""
        c.onMessage = { [weak self, weak c] msg in
            guard let self = self, let c = c else { return }
            switch msg.type {
            case "welcome":
                mySeat = msg.seat ?? -1
                c.seat = mySeat
                self.seatsJoined.insert(mySeat)
                c.send(NetMsg(type: "ready", ready: true))
                if self.seatsJoined.count == 3 {
                    self.log("✓ 3 个虚拟客户端加入成功（座位 \(self.seatsJoined.sorted())）")
                    self.startHost()
                }
            case "snapshot":
                guard let snap = msg.snapshot else { return }
                let key = "\(snap.event?.seq ?? 0)-\(snap.handIds.count)-\(snap.currentSeat)-\(snap.phase)"
                if snap.phase == "playing"
                    && snap.currentSeat == mySeat
                    && key == lastActedKey {
                    return
                }
                if snap.phase == "playing"
                    && snap.currentSeat == mySeat {
                    lastActedKey = key
                }
                self.handleSnapshot(c, snap, mySeat: mySeat)
            case "error":
                self.log("✗ 虚拟客户端被拒：\(msg.error ?? "")")
            default:
                break
            }
        }
        c.onClose = { [weak self] in
            guard let self = self, !self.finished else { return }
            self.log("✗ 虚拟客户端连接断开")
        }
        c.start()
        let prev = raw.stateUpdateHandler
        raw.stateUpdateHandler = { state in
            prev?(state)
            if case .ready = state {
                c.send(NetMsg(type: "join",
                              nickname: "自测\(index)",
                              token: "selftest-\(index)-\(UUID().uuidString)"))
            }
        }
    }

    private func startHost() {
        guard let manager = manager, let vm = vm else { return }
        log("✓ 全员准备，房主开局（快速一局，房主托管 AI 代打）")
        manager.hostStartGame()
        // 房主托管：AI 代打 seat0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            vm.setTrustee(true)
        }
    }

    private func handleSnapshot(_ c: NetConn, _ snap: NetSnapshot,
                                mySeat: Int) {
        if snap.phase == "dealing" || snap.phase == "playing" {
            if snap.handIds.count == 27 && !handsOK.contains(mySeat) {
                handsOK.insert(mySeat)
                if handsOK.count == 3 {
                    log("✓ 发牌同步：3 个客户端各收到自己 27 张手牌")
                }
            }
        }
        if let ev = snap.event, ev.seq > lastEventSeq {
            lastEventSeq = ev.seq
            playEvents += 1
            if playEvents == 1 {
                log("✓ 出牌广播正常（首手事件已同步到客户端）")
            }
        }
        // 同步校验：快照各家张数与主机一致
        if !syncChecked, snap.phase == "playing", let vm = vm {
            syncChecked = true
            syncOK = snap.counts == vm.hands.map { $0.count }
            log(syncOK ? "✓ 张数同步：客户端快照与主机一致 \(snap.counts)"
                       : "✗ 张数同步不一致：快照 \(snap.counts)")
        }
        if snap.phase == "settlement" {
            settlementSeats.insert(mySeat)
            if settlementSeats.count == 3 {
                log("✓ 结算同步：3 个客户端都收到结算（共 \(playEvents) 手出牌/不出事件）")
                let ok = handsOK.count == 3 && syncOK && playEvents > 10
                finish(ok: ok, reason: ok ? "" : "部分检查未通过")
            }
            return
        }
        guard snap.phase == "playing", snap.currentSeat == mySeat
        else { return }
        // 轮到虚拟客户端：用 AI 决策（与单机 AI 同逻辑）
        let deck = Rules.makeDeck()
        let byId = Dictionary(uniqueKeysWithValues: deck.map { ($0.id, $0) })
        let hand = snap.handIds.compactMap { byId[$0] }
        let lastCombo: Combo?
        if snap.lastPlaySeat >= 0, snap.lastPlaySeat != mySeat,
           !snap.lastPlayIds.isEmpty {
            lastCombo = Rules.analyze(
                snap.lastPlayIds.compactMap { byId[$0] },
                level: snap.roundLevel)
        } else {
            lastCombo = nil
        }
        let partner = (mySeat + 2) % 4
        let decision = AI.decide(
            hand: hand, last: lastCombo, level: snap.roundLevel,
            partnerWinning: snap.lastPlaySeat == partner,
            partnerRemaining: snap.counts[partner],
            opponentMinRemaining: min(snap.counts[(mySeat + 1) % 4],
                                      snap.counts[(mySeat + 3) % 4]),
            deadline: Date().addingTimeInterval(0.05))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            [weak c] in
            guard let c = c else { return }
            if let cards = decision.cards {
                c.send(NetMsg(type: "play",
                              cardIds: cards.map { $0.id }))
            } else {
                c.send(NetMsg(type: "pass"))
            }
        }
    }

    /// 用户中途离开：关虚拟客户端并失效，避免自测加速残留。
    func cancel() {
        finished = true
        for c in clients { c.close() }
        clients = []
        vm?.netSelfTestFast = false
    }

    private func finish(ok: Bool, reason: String) {
        if finished { return }
        finished = true
        log(ok ? "✅ 联机自测通过：连接/加入/发牌/出牌同步/结算全流程正常"
               : "❌ 联机自测未通过：\(reason)")
        for c in clients { c.close() }
        clients = []
        vm?.netSelfTestFast = false
        manager?.mode = .full
        vm?.setTrustee(false)
        manager?.leaveRoom()
        vm?.goHome()
        manager?.showLobby = true
        completion?(lines)
    }
}
