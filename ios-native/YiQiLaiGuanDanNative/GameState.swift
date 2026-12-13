// GameState.swift
// 「一起来掼蛋」全原生 iOS 版 —— 游戏状态机（ObservableObject）
//
// 流程规则来源：网页版 index.html 的 startRound / doTribute / doPlay /
// doPass / advance / checkRoundEnd / settle / aiDecide / 倒计时 /
// 一键理 computeGroups / 花色同花顺 findSuitFlushes。要点：
//  · 4 人每人 27 张，出牌逆时针 = 座位 -1 (mod 4)，下家在右手边（座位3），上家在左手边（座位1），对家 = +2 (mod 4)；
//  · 首局红桃 3 先出（两张红桃 3 取座位号小者，与网页版一致）；
//  · 进贡（v2.1.7 修复）：单贡末游→头游；双下时两名输家各进
//    最大牌（逢人配除外），大牌给头游、小牌给二游，进大牌者
//    先出；抗贡单贡看进贡者 ≥2 张大王、双下看两家合计 ≥2 张
//    大王（合计抗贡则无人进贡、头游先出）；还贡给 ≤10 的最小
//    牌（非王非逢人配），无 ≤10 牌时兜底还最小的非王非逢人
//    配牌，保证手牌张数不失衡；
//  · 接风（v2.1.7 修复）：头游（或已走完的赢家）出完、其余
//    全不出时，由其对家接风领出（不再错给下家对手）；对家也
//    已出完才取下家领出；
//  · 升级：队友第 2 名升 3 级、第 3 名升 2 级、第 4 名升 1 级；
//    打 A（LEVELS 最高）时队友非末游整场获胜，队友末游不升级（保级）；
//  · 一队两人先走完（双下）立即结算，剩余名次按座位顺序补齐
//    （与网页版 checkRoundEnd 一致）；
//  · 每回合 15 秒倒计时，AI 真实思考约 1.2–2.5 秒（后台评估候选）；玩家超时自动不出，
//    领出超时自动出最小一手；
//  · 快速一局只打一局，结算后回首页。
//
// AI 名字池与语音性别对应（网页版 NAME_POOLS / VOICE_DATA 核实）：
// 座位 1 深沉男声 → 成熟男性昵称；座位 2（对家）温和男声 →
// 温润书卷气男性名；座位 3 轻快女声 → 女性名。三池不重叠，
// 快速一局每局重抽，完整对局整场不变。
//
// 声音统一走 SoundManager.shared（另一子任务实现），本文件只按
// 约定签名调用；语音键与网页版 VOICE_PHRASES 一致：单张 s+点数、
// 对子 p+点数、三张 t+点数（点数文本 2...10/J/Q/K/A，王为 sXW/sDW），
// 三带二 sandaier、顺子 shunzi、连对 liandui、钢板 gangban、
// 炸弹 zha+张数、同花顺 tonghuashun、天王炸 tianwangzha、
// 不出 buchu/guo、要不起 yaobuqi、接风 jiefeng、进贡 trib1、
// 还贡 trib2、抗贡 kang 等。语音排队不打断由 SoundManager 负责。

import SwiftUI
import Foundation

enum GameMode { case quick, full }

/// 发牌动画时序（v2.0.5，不可跳过，总时长约 2.8 秒）：
/// 中央牌堆逐轮逆时针连发（每轮每家 2 张、共 14 轮）→ 自己手牌
/// 理牌滑入定位 → 中央级牌提示 → 首出标记 → 进贡/开打倒计时。
/// DealAnimationView 的 Core Animation 与本状态机共用同一组常量，
/// 保证画面与状态切换严格同步。
enum DealTiming {
    static let startDelay = 0.14        // 牌堆出现后开始连发
    static let emitInterval = 0.024     // 每 24ms 发一手（2 张）
    static let flightDuration = 0.38    // 单张飞行时长
    static let emissions = 56           // 14 轮 × 4 家
    static let settleStart = 1.86       // 自己手牌开始理牌滑入
    static let settleEnd = 2.18
    static let levelStart = 2.14        // 中央级牌提示浮现
    static let firstMarkStart = 2.48    // 首出标记出现
    static let total = 2.82             // 播完自动衔接进贡/开打
}
enum Screen { case home, game }
enum NetRole { case none, host, guest }
enum Phase { case idle, dealing, tribute, playing, settlement }

struct PlayRecord: Identifiable {
    let id: Int
    let seat: Int
    let cards: [Card]
    let combo: Combo?   // nil 表示不出
}

// MARK: - 设置

final class AppSettings: ObservableObject {
    @Published var bgm: Bool { didSet { save(bgm, Key.bgm); SoundManager.shared.setBGM(bgm) } }
    @Published var sfx: Bool { didSet { save(sfx, Key.sfx) } }
    @Published var vib: Bool { didSet { save(vib, Key.vib) } }
    @Published var fps: Bool { didSet { save(fps, Key.fps) } }
    @Published var scale: Double {  // 70...130
        didSet {
            if scale < 70 { scale = 70 }
            if scale > 130 { scale = 130 }
            save(scale, Key.scale)
        }
    }
    /// 牌桌背景选项 id（v2.0.26）：默认方桌1深蓝金边，设置中可切换并记住
    @Published var tableBg: String { didSet { save(tableBg, Key.tableBg) } }

    private enum Key {
        static let bgm = "settings.bgm"
        static let sfx = "settings.sfx"
        static let vib = "settings.vib"
        static let fps = "settings.fps"
        static let scale = "settings.scale"
        static let tableBg = "settings.tableBg"
    }

    init() {
        let d = UserDefaults.standard
        // 默认值与网页版一致：音乐/音效/震动开，帧率显示关，大小 100%
        bgm = (d.object(forKey: Key.bgm) as? Bool) ?? true
        sfx = (d.object(forKey: Key.sfx) as? Bool) ?? true
        vib = (d.object(forKey: Key.vib) as? Bool) ?? true
        fps = (d.object(forKey: Key.fps) as? Bool) ?? false
        let s = (d.object(forKey: Key.scale) as? Double) ?? 100
        scale = min(130, max(70, s))
        let bg = d.string(forKey: Key.tableBg) ?? TableBackgroundOption.defaultID
        tableBg = TableBackgroundOption.option(for: bg).id
    }

    /// 只写变更的那一项（v2.0.37 清理：此前每次变更全量写 6 项，
    /// 拖大小滑杆时每步都全写一遍）。
    private func save<T>(_ value: T, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

// MARK: - 游戏状态

/// 发牌计数（独立观察对象，见 GameViewModel.dealCounter）。
final class DealCounter: ObservableObject {
    @Published var counts: [Int] = [0, 0, 0, 0]
}

final class GameViewModel: ObservableObject {
    @Published var screen: Screen = .home
    @Published var mode: GameMode = .full
    @Published var phase: Phase = .idle
    @Published var hands: [[Card]] = [[], [], [], []]   // 4 家，hands[0] 玩家
    @Published var selected: Set<Int> = []              // 选中 card id
    @Published var currentSeat: Int = 0
    @Published var lastPlay: PlayRecord?                // 当前桌面最大一手（领出者/赢家）
    @Published var tablePlays: [Int: PlayRecord] = [:]  // 每座位最近一手（含不出），新一轮清空
    @Published var message: String = ""
    @Published var names: [String] = ["你", "大壮", "阿哲", "小花"]
    /// 真人头像资源名（AI v2.0.29 / 己方 v2.0.30 Hayden
    /// 确认）：座位0己方固定 AvatarSelf；座位1/2 男声配男
    /// 头像、座位3 女声配女头像，与名字同批随机分配：
    /// 同局不重复、完整对局整场不变、快速一局每局随机。
    @Published var avatarResources: [String] =
        ["AvatarSelf", "AvatarMale1", "AvatarMale2", "AvatarFemale1"]
    @Published var teamLevelIdx: [Int] = [0, 0]         // [我方, 对方] LEVELS 下标
    @Published var roundLevel: Int = 2
    @Published var finished: [Int] = []                 // 已走完座位顺序
    @Published var countdown: Int = 15                  // 当前回合剩余秒，15 起
    @Published var trustee: Bool = false                // 托管
    /// 无牌可管提示（v2.0.34，Hayden 按天天爱掼蛋截图定版）：
    /// 己方跟牌回合含炸弹在内没有任何牌能大过上家时显示
    /// 透明金字提示，中央只留回合倒计时+「不出」；点击空白
    /// 立即过牌，不点则 15 秒回合倒计时走完自动不出。
    @Published var noBeat: Bool = false
    @Published var aiThinkingSeat: Int = -1             // AI 真实思考中的座位（-1=无，头像旁小点动画）
    @Published var tributeNote: String = ""
    @Published var settlementTitle: String = ""
    @Published var settlementText: String = ""
    @Published var matchOver: Bool = false
    @Published var comboFx: ComboFxEvent?              // 牌型特效事件（v2.0.15），nil=无
    private var fxSeq: Int = 0
    @Published var bubble: [Int: String] = [:]          // 每座位气泡台词文字
    @Published var grouped: Bool = false                // 理牌分组模式开关
    @Published var groupedGroups: [[Card]] = []        // 一键理分组结果（缓存，显示层直接用）
    @Published var dealStartedAt: Date = Date()         // 本局发牌动画起点
    /// 发牌中各家已落牌数：独立 ObservableObject（v2.0.11）。
    /// 以前是 vm 的 @Published，每轮更新都触发整张牌桌 body 重建，
    /// 是发牌期间主线程 hitch 的来源之一；现在只有徽章计数小标签
    /// 观察它，更新不波及牌桌其余部分。
    let dealCounter = DealCounter()
    @Published var firstMarkSeat: Int = -1              // 首出标记座位（首手出/不出后消失）

    // MARK: 局域网联机状态（v2.1.0）
    /// 联机角色：none 单机 / host 主机权威（seat0=房主）/ guest 客人镜像。
    var netRole: NetRole = .none
    /// 主机坐标下的真人座位（含房主 0）；客人侧为旋转后真人座位。
    var netHumanSeats: Set<Int> = []
    /// 远程真人托管/掉线座位（主机坐标），由 AI 代打。
    var netTrusteeSeats: Set<Int> = []
    /// 客人自己在主机坐标的座位号。
    var netMySeat: Int = 0
    /// 联机自测加速（AI 思考/发牌衔接缩短），仅自测真正运行
    /// 时才生效。v2.1.1 修复：此前自测中途离开房间时该标志
    /// 不清除，会残留到快速一局/完整对局/普通联机，导致所有
    /// 模式发牌动画只播 0.6 秒就开打、AI 抢先行动。现在普通
    /// 开局入口一律清除，且生效条件还要自测确实在运行。
    var netSelfTestFast = false
    var selfTestFastActive: Bool {
        netSelfTestFast && lan.selfTestRunning
    }
    let lan = LanManager()
    private var netEventSeq: Int = 0
    private var lastNetEvent: NetEvent? = nil
    private var netVoiceSeq: Int = 0
    private var recentNetVoices: [NetVoice] = []
    private var guestLastEventSeq: Int = 0
    private var guestLastVoiceSeq: Int = 0
    private var guestDealSeq: Int = -1
    private var dealSeqCounter: Int = 0
    private var settlementInfo: NetSettlement? = nil
    private var guestAlarmSeats: Set<Int> = []
    /// 客人本地发牌动画未播完时暂存的主机最新快照（v2.1.1）：
    /// 主机先开打的 playing/tribute 快照不能截断客人动画，
    /// 等本地动画播满 DealTiming.total 再应用，期间锁定操作、
    /// 不启动本地倒计时。
    private var pendingGuestSnapshot: NetSnapshot? = nil
    private var guestDealWork: DispatchWorkItem? = nil

    let settings: AppSettings

    // LEVELS = [2..14]，下标 12 即打 A
    private let levels = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14]

    // AI 名字池（按座位语音性别，见文件头注释）
    private let namePools: [Int: [String]] = [
        1: ["大壮", "铁牛", "老根", "大山", "石头", "虎子", "刚子", "大强", "雷子", "山哥", "老黑", "铁山", "洪亮", "大海"],
        2: ["阿哲", "子轩", "明轩", "浩宇", "文博", "俊熙", "晨阳", "嘉言", "书航", "润泽", "天宇", "子睿", "景明", "怀远"],
        3: ["小花", "小雪", "朵朵", "小月", "晴晴", "小雨", "甜甜", "小琳", "梦琪", "晓彤", "欣怡", "婉儿", "小桃", "灵儿"]
    ]

    // 内部状态
    private var lastFinish: [Int]? = nil        // 上一局名次（进贡依据）
    private var bombCount: Int = 0              // 本局炸弹类个数（倍数）
    private var passes: Int = 0                 // 本轮连续不出数
    private var jiefengSeat: Int = -1           // 待接风领出的座位
    private var recordSeq: Int = 0
    private var gameToken: Int = 0              // 使旧的延时回调失效
    private var turnSeq: Int = 0                // 使旧回合的 AI/倒计时失效
    private var countdownTimer: Timer? = nil
    private var aiWork: DispatchWorkItem? = nil
    private var dealWork: DispatchWorkItem? = nil
    private var alarmPlayedSeats: Set<Int> = []   // 本局已响过 10 张警报的座位
    private var hintIdx: Int = 0
    private var sfCycleSuit: Int = -1
    private var sfCycleIdx: Int = 0
    private var sfCycleSig: String = ""
    private var sfAvailSig: String = ""          // 花色同花顺可用性缓存签名（手牌+级牌）
    private var sfAvailCache: [Bool] = [false, false, false, false]
    private var lastPassKey: [Int: String] = [:]
    private var urgeUsedTurn: Int = -1
    private var tributeEvents: [(seat: Int, key: String, text: String)] = []
    private var pendingLeader: Int = 0
    private var pendingNote: String = ""

    init() {
        settings = AppSettings()
        SoundManager.shared.settings = settings
        SoundManager.shared.setBGM(settings.bgm)
        // 预热尽早启动（v2.0.13）：在启动动画播出前就开始后台
        // 预渲染牌面图/预加载语音/预建音效播放器池，等用户点
        // 进对局时早已就绪，不与发牌抢主线程和 CPU。
        lan.vm = self
        CardImageCache.prewarm()
        SoundManager.shared.preloadVoiceData()
        SoundManager.shared.prepareDealSounds()
    }

    deinit {
        countdownTimer?.invalidate()
        aiWork?.cancel()
        dealWork?.cancel()
    }

    // MARK: 派生状态

    var isPlayerTurn: Bool {
        return screen == .game && phase == .playing && currentSeat == 0
    }

    var canPlaySelected: Bool {
        guard isPlayerTurn, !selected.isEmpty else { return false }
        let cs = selectedCards()
        guard let info = Rules.analyze(cs, level: roundLevel) else { return false }
        if let last = lastPlay, last.seat != 0, let lastCombo = last.combo {
            return Rules.canBeat(info, lastCombo)
        }
        return true
    }

    var levelText: String {
        return "打 \(rankText(roundLevel))"
    }

    /// 级牌点数文本（2...10/J/Q/K/A），级牌提示与比分框用。
    var levelRankText: String {
        return rankText(roundLevel)
    }

    private func rankText(_ r: Int) -> String {
        switch r {
        case 11: return "J"
        case 12: return "Q"
        case 13: return "K"
        case 14: return "A"
        default: return "\(r)"
        }
    }

    private func cardName(_ c: Card) -> String {
        if c.joker == 2 { return "大王" }
        if c.joker == 1 { return "小王" }
        return c.suitText + c.rankText
    }

    // MARK: 开局 / 回合流转

    func startGame(mode: GameMode) {
        netSelfTestFast = false
        netReset()
        self.mode = mode
        teamLevelIdx = [0, 0]
        roundLevel = levels[0]
        lastFinish = nil
        matchOver = false
        trustee = false
        randomizeAINames()
        screen = .game
        SoundManager.shared.setBGM(settings.bgm)
        scheduleStartRound(first: true)
    }

    /// 重开本局：重新发牌，级别不变，名字不变；不进贡，红桃 3 先出。
    func restartRound() {
        if netRole == .guest {
            message = "只有房主可以重开本局"
            return
        }
        trustee = false
        matchOver = false
        screen = .game
        scheduleStartRound(first: true)
    }

    /// 快速一局结算「再来一局」（v2.1.3 Hayden 要求）：仅单机
    /// 快速一局可用，直接按快速一局重新开局——AI 名字/头像重新
    /// 随机、重新洗牌发牌并完整播放发牌动画。联机结算不走这里。
    func playAgainQuick() {
        guard mode == .quick, netRole == .none else { return }
        startGame(mode: .quick)
    }

    /// 结算后：快速一局回首页；整场结束则重置级别、重抽名字从打 2
    /// 重新开赛；否则下一局（带进贡）。
    func nextRound() {
        if netRole == .guest {
            message = mode == .quick ? "等待房主结束房间" : "等待房主开始下一局"
            return
        }
        if mode == .quick {
            if netRole == .host { lan.endRoomAsHost() }
            goHome()
            return
        }
        if matchOver {
            teamLevelIdx = [0, 0]
            roundLevel = levels[0]
            lastFinish = nil
            matchOver = false
            trustee = false
            randomizeAINames()
            screen = .game
            scheduleStartRound(first: true)
            return
        }
        screen = .game
        scheduleStartRound(first: false)
    }

    func goHome() {
        if netRole == .host {
            lan.endRoomAsHost()
        } else if netRole == .guest {
            lan.leaveRoom()
            return
        }
        gameToken += 1
        turnSeq += 1
        stopCountdown()
        aiWork?.cancel(); aiWork = nil
        dealWork?.cancel(); dealWork = nil
        trustee = false
        netSelfTestFast = false
        cancelPendingGuestSnapshot()
        phase = .idle
        firstMarkSeat = -1
        dealCounter.counts = [0, 0, 0, 0]
        screen = .home
        selected = []
        comboFx = nil
        bubble = [:]
        if mode == .quick && !settlementText.isEmpty {
            message = settlementText
        }
    }

    private func randomizeAINames() {
        var newNames = names
        if netRole == .none { newNames[0] = "你" }
        for seat in 1...3 {
            if netHumanSeats.contains(seat) { continue }
            let pool = namePools[seat] ?? []
            if pool.isEmpty { continue }
            // 避免与上一局同座位重名（网页版同款处理）
            var choices = pool.filter { $0 != names[seat] }
            if choices.isEmpty { choices = pool }
            newNames[seat] = choices[Int.random(in: 0..<choices.count)]
        }
        names = newNames
        // 真人头像同批分配（v2.0.29）：两位男 AI 随机分男1/男2
        // 不重复，女 AI 随机女1/女2；调用时机与名字一致
        // （开新对局/整场重开才重抽，局间不变，快速一局每局抽）。
        if netRole != .none {
            names = newNames
            return
        }
        let males = ["AvatarMale1", "AvatarMale2"].shuffled()
        let female = ["AvatarFemale1", "AvatarFemale2"]
            .randomElement() ?? "AvatarFemale1"
        avatarResources = ["AvatarSelf", males[0], males[1], female]
    }

    /// 开局分帧（v2.0.13）：先让牌桌壳子（背景/徽章/按钮）单独
    /// 完成第一帧构建，下一轮 runloop 再洗牌发牌建飞牌层。
    /// 以前点进对局的同一帧要同时拆首页、建整桌、建上百个
    /// 发牌图层，主线程一帧堵出 26–52 FPS 低点。
    private func scheduleStartRound(first: Bool) {
        if !selfTestFastActive { netSelfTestFast = false }
        phase = .idle
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.screen == .game,
                  self.phase == .idle else { return }
            self.startRound(first: first)
        }
    }

    private func startRound(first: Bool) {
        gameToken += 1
        turnSeq += 1
        stopCountdown()
        aiWork?.cancel(); aiWork = nil
        dealWork?.cancel(); dealWork = nil

        var deck = Rules.makeDeck()
        deck.shuffle()
        var newHands: [[Card]] = [[], [], [], []]
        for (i, c) in deck.enumerated() {
            newHands[i % 4].append(c)
        }
        // 真随机洗牌发牌（Hayden 决定不用控牌/好牌倾斜）：
        // deck.shuffle() 为系统 Fisher-Yates 均匀洗牌，轮流发牌。
        hands = newHands.map { Rules.sortedHand($0, level: roundLevel) }
        finished = []
        tablePlays = [:]
        lastPlay = nil
        selected = []
        passes = 0
        jiefengSeat = -1
        bombCount = 0
        hintIdx = 0
        sfCycleSuit = -1; sfCycleIdx = 0; sfCycleSig = ""
        lastPassKey = [:]
        grouped = false
        groupedGroups = []
        alarmPlayedSeats = []
        comboFx = nil
        bubble = [:]
        tributeNote = ""
        tributeEvents = []
        countdown = 15

        let leader: Int
        let note: String
        if first || lastFinish == nil {
            leader = findHearts3()
            note = "红桃 3 先出"
        } else {
            let res = doTribute()
            leader = res.leader
            note = res.note
            tributeNote = res.note
        }
        dealSeqCounter += 1
        settlementInfo = nil
        pendingLeader = leader
        pendingNote = note
        currentSeat = leader
        firstMarkSeat = leader
        dealCounter.counts = [0, 0, 0, 0]
        dealStartedAt = Date()
        phase = .dealing
        message = "发牌中…"

        // 发牌动画不可跳过（Hayden 明确要求）：约 2.8 秒播完自动衔接
        // 级牌提示/首出标记，之后才进贡或开打并启动倒计时。
        // 声音与各家落牌计数按同一时序表调度，与画面飞行严格对齐；
        // 音效节流到每轮一次（嗖+落桌轻响），音量克制、遵守音效开关。
        let token = gameToken
        for emission in 0..<DealTiming.emissions {
            let emitAt = DealTiming.startDelay
                + Double(emission) * DealTiming.emitInterval
            let landAt = emitAt + DealTiming.flightDuration
            // 音效节流到每 8 手一次（v2.0.14）：发牌期主线程
            // 周期性工作越少，displayLink 回调间隔越均匀
            if emission % 8 == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + emitAt) { [weak self] in
                    guard let self = self, self.gameToken == token,
                          self.phase == .dealing else { return }
                    SoundManager.shared.dealWhoosh()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + landAt) { [weak self] in
                    guard let self = self, self.gameToken == token,
                          self.phase == .dealing else { return }
                    SoundManager.shared.dealLand()
                }
            }
        }
        // 落牌计数批量更新（v2.0.14 再减半：7 次，每次 +4 张），
        // 且计数在独立 DealCounter 里，只有徽章小标签重排，
        // 整桌不重建。发牌期主线程周期性发布越少越稳。
        for round in 0..<7 {
            let lastEmission = round * 8 + 7
            let landAt = DealTiming.startDelay
                + Double(lastEmission) * DealTiming.emitInterval
                + DealTiming.flightDuration
            let count = min(27, (round + 1) * 4)
            DispatchQueue.main.asyncAfter(deadline: .now() + landAt) { [weak self] in
                guard let self = self, self.gameToken == token,
                      self.phase == .dealing else { return }
                self.dealCounter.counts = [count, count, count, count]
            }
        }
        // 理牌滑入与级牌提示各一声轻响
        for at in [DealTiming.settleStart, DealTiming.levelStart,
                   DealTiming.firstMarkStart] {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                guard let self = self, self.gameToken == token,
                      self.phase == .dealing else { return }
                SoundManager.shared.dealLand()
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.gameToken == token else { return }
            self.finishDeal()
        }
        dealWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + (selfTestFastActive ? 0.6 : DealTiming.total),
            execute: work)
        netBroadcast()
    }

    private func finishDeal() {
        guard phase == .dealing else { return }
        // 硬校验（v2.1.1）：除联机自测外，发牌动画必须播满
        // DealTiming.total（约 2.82 秒）才允许进贡/开打。任何
        // 提前触发（残留加速标志、旧定时器）都顺延到播完，
        // 保证播完前 AI 不行动、倒计时不启动、不能出牌。
        if !selfTestFastActive {
            let elapsed = Date().timeIntervalSince(dealStartedAt)
            if elapsed < DealTiming.total - 0.02 {
                let token = gameToken
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.gameToken == token else { return }
                    self.finishDeal()
                }
                dealWork = work
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + (DealTiming.total - elapsed),
                    execute: work)
                return
            }
        }
        dealCounter.counts = hands.map { $0.count }
        let leader = pendingLeader
        let note = pendingNote
        message = (note.isEmpty ? "" : note + " · ")
            + "\(names[leader]) 先出牌。本局打 \(rankText(roundLevel))，红桃 \(rankText(roundLevel)) 是逢人配。"

        if !tributeEvents.isEmpty {
            // 进贡提示阶段：播进贡/还贡/抗贡台词，约 1.6 秒后开打
            phase = .tribute
            let events = tributeEvents
            tributeEvents = []
            for ev in events {
                speak(seat: ev.seat, key: ev.key, text: ev.text)
            }
            let token = gameToken
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.gameToken == token, self.phase == .tribute else { return }
                self.beginPlaying(leader: leader)
            }
            dealWork = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + (selfTestFastActive ? 0.3 : 1.6),
                execute: work)
            netBroadcast()
        } else {
            beginPlaying(leader: leader)
        }
    }

    private func beginPlaying(leader: Int) {
        phase = .playing
        // 开局问候：领出者多半说一句，另一家约半数概率跟一句
        let greets: [(String, String)] = [("greet1", "来吧"), ("greet2", "这把我赢定了"),
                                          ("greet3", "手下留情"), ("greet4", "我牌不错哦")]
        if Double.random(in: 0..<1) < 0.85 {
            let g = greets[Int.random(in: 0..<greets.count)]
            speak(seat: leader, key: g.0, text: g.1)
        }
        if Double.random(in: 0..<1) < 0.5 {
            let others = [0, 1, 2, 3].filter { $0 != leader }
            let seat = others[Int.random(in: 0..<others.count)]
            let g = greets[Int.random(in: 0..<greets.count)]
            speak(seat: seat, key: g.0, text: g.1)
        }
        beginTurn(leader)
    }

    private func findHearts3() -> Int {
        for seat in 0..<4 {
            if hands[seat].contains(where: { $0.suit == 1 && $0.rank == 3 }) {
                return seat
            }
        }
        return 0
    }

    /// 进贡/还贡/抗贡，返回先出座位与说明文字（v2.1.7 修复，
    /// 与安卓同步、联机判定一致）：
    ///  · 单贡：末游向头游进最大牌（逢人配除外），末游先出；
    ///  · 双贡（双下）：三游、末游各进最大牌，大牌给头游、
    ///    小牌给二游（同大时末游的给头游），进大牌者先出；
    ///  · 抗贡：单贡时进贡者手里 ≥2 张大王免贡；双下时两名
    ///    输家合计 ≥2 张大王即抗贡、两家都不进。无人进贡
    ///    （抗贡）时头游先出；
    ///  · 还贡：回 ≤10 的最小牌（非王非逢人配）；无 ≤10 牌时
    ///    兜底回最小的非王非逢人配牌，避免手牌张数失衡。
    private func doTribute() -> (leader: Int, note: String) {
        guard let f = lastFinish, f.count == 4 else {
            return (findHearts3(), "红桃 3 先出")
        }
        let doubleDown = f[1] % 2 == f[0] % 2
        let givers = doubleDown ? [f[3], f[2]] : [f[3]]   // 末游在前
        var notes: [String] = []
        var events: [(seat: Int, key: String, text: String)] = []

        // 抗贡判定：双下按两家大王合计，单贡按进贡者一人
        let bigJokers = givers.reduce(0) { sum, seat in
            sum + hands[seat].filter { $0.joker == 2 }.count
        }
        if bigJokers >= 2 {
            for giver in givers {
                notes.append("\(names[giver]) 抗贡")
                events.append((seat: giver, key: "kang", text: "抗贡了"))
            }
            tributeEvents = events
            return (f[0], notes.joined(separator: "；") + "。")
        }

        // 各进贡者的贡牌：最大牌（逢人配除外）
        func giftCard(of seat: Int) -> Card? {
            var gift: Card? = nil
            for c in hands[seat] where !c.isWild(level: roundLevel) {
                if gift == nil
                    || Rules.strength(c, level: roundLevel)
                        > Rules.strength(gift!, level: roundLevel) {
                    gift = c
                }
            }
            return gift
        }
        var planned: [(giver: Int, gift: Card)] = []
        for giver in givers {
            if let gift = giftCard(of: giver) {
                planned.append((giver: giver, gift: gift))
            }
        }
        // 双贡分配：贡牌大者给头游、小者给二游；同大时末游
        // （planned 首位）优先给头游。单贡直接给头游。
        if planned.count == 2 {
            let s0 = Rules.strength(planned[0].gift, level: roundLevel)
            let s1 = Rules.strength(planned[1].gift, level: roundLevel)
            if s1 > s0 { planned.swapAt(0, 1) }
        }
        let receivers = doubleDown ? [f[0], f[1]] : [f[0]]

        var leader = f[0]
        for (idx, plan) in planned.enumerated() {
            let giver = plan.giver
            let recv = receivers[min(idx, receivers.count - 1)]
            let gift = plan.gift
            removeCards(seat: giver, cards: [gift])
            // 还贡在收到进贡牌之前选（不会把刚收到的牌又还回去）：
            // ≤10 的最小牌（非王非逢人配）；无 ≤10 时兜底最小的
            // 非王非逢人配牌（v2.1.7，避免手牌张数失衡）。
            var back: Card? = nil
            for c in hands[recv]
            where c.joker == 0 && !c.isWild(level: roundLevel)
                && c.rank <= 10 {
                if back == nil
                    || Rules.strength(c, level: roundLevel)
                        < Rules.strength(back!, level: roundLevel) {
                    back = c
                }
            }
            if back == nil {
                for c in hands[recv]
                where c.joker == 0 && !c.isWild(level: roundLevel) {
                    if back == nil
                        || Rules.strength(c, level: roundLevel)
                            < Rules.strength(back!, level: roundLevel) {
                        back = c
                    }
                }
            }
            hands[recv].append(gift)
            events.append((seat: giver, key: "trib1", text: "进贡给你"))
            if let backCard = back {
                removeCards(seat: recv, cards: [backCard])
                hands[giver].append(backCard)
                events.append((seat: recv, key: "trib2", text: "还贡给你"))
            }
            hands[giver] = Rules.sortedHand(hands[giver], level: roundLevel)
            hands[recv] = Rules.sortedHand(hands[recv], level: roundLevel)
            notes.append("\(names[giver]) 进贡 \(cardName(gift)) 给 \(names[recv])")
            if idx == 0 { leader = giver }   // 进大牌者（单贡即末游）先出
        }
        tributeEvents = events
        return (leader, notes.joined(separator: "；") + "。")
    }

    // MARK: 回合推进

    private func aliveSeats() -> [Int] {
        return [0, 1, 2, 3].filter { !finished.contains($0) }
    }

    private func nextAlive(_ seat: Int) -> Int {
        var n = seat
        repeat { n = (n + 3) % 4 } while finished.contains(n)  // 逆时针：下家在右手边
        return n
    }

    private func beginTurn(_ seat: Int) {
        currentSeat = seat
        turnSeq += 1
        countdown = 15
        armCountdown()
        aiThinkingSeat = -1
        stopNoBeat()
        let remoteHumanWaiting = netRole == .host && seat != 0
            && netHumanSeats.contains(seat)
            && !netTrusteeSeats.contains(seat)
        if remoteHumanWaiting {
            // 等远程真人出牌，主机倒计时兜底超时自动处理
        } else if seat != 0 || trustee {
            scheduleAI(seat: seat)
        } else {
            checkNoBeat()
        }
        netBroadcast()
    }

    /// 无牌可管检测（v2.0.34 按截图定版）：己方跟牌回合、
    /// 场上有牌且含炸弹在内没有任何组合能大过时，显示
    /// 「当前没有大过上家的牌（点击空白处过牌）」透明金字
    /// 提示；有炸弹可管时不触发（玩家可选择炸或不出）。
    /// 不再用旧 3 秒弹窗倒计时，沿用 15 秒回合倒计时，
    /// 走完由 onCountdownTimeout 自动不出。
    private func checkNoBeat() {
        guard phase == .playing, currentSeat == 0, !trustee,
              let last = lastPlay, last.seat != 0,
              let lastCombo = last.combo else { return }
        guard AI.hint(hand: hands[0], last: lastCombo,
                      level: roundLevel).isEmpty else { return }
        selected = []
        noBeat = true
    }

    private func stopNoBeat() {
        noBeat = false
    }

    /// 点击空白处立即过牌。
    func noBeatPassNow() {
        guard noBeat, isPlayerTurn, !trustee else { return }
        stopNoBeat()
        selected = []
        if netRole == .guest {
            lan.guestSendPass()
            return
        }
        doPass(seat: 0)
    }

    private func armCountdown() {
        stopCountdown()
        let token = gameToken
        let turn = turnSeq
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.gameToken == token, self.turnSeq == turn,
                  self.phase == .playing else { return }
            self.countdown -= 1
            if self.countdown == 5 {
                self.maybeUrge()
            }
            if self.countdown <= 0 {
                self.stopCountdown()
                self.onCountdownTimeout()
            }
        }
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
    }

    private func maybeUrge() {
        if urgeUsedTurn == turnSeq { return }
        urgeUsedTurn = turnSeq
        if Double.random(in: 0..<1) >= 0.45 { return }
        let others = aliveSeats().filter { $0 != currentSeat }
        if others.isEmpty { return }
        let seat = others[Int.random(in: 0..<others.count)]
        let urges: [(String, String)] = [("urge1", "快点呀"), ("urge2", "想好了没"), ("urge3", "别磨蹭了")]
        let u = urges[Int.random(in: 0..<urges.count)]
        speak(seat: seat, key: u.0, text: u.1)
    }

    private func onCountdownTimeout() {
        guard phase == .playing, netRole != .guest else { return }
        let seat = currentSeat
        if seat == 0 && trustee { return }
        if netRole == .host && seat != 0
            && (!netHumanSeats.contains(seat)
                || netTrusteeSeats.contains(seat)) {
            return   // AI/托管座位由 scheduleAI 出牌，不走超时
        }
        if let last = lastPlay, last.seat != seat {
            selected = []
            doPass(seat: seat)
            message = seat == 0 ? "考虑超时，自动不出"
                : "\(names[seat]) 考虑超时，自动不出"
            netBroadcast()
        } else {
            // 领出超时：自动出最小一手，但不拆炸弹/同花顺
            // （v2.1.7 修复：此前按 main 取最小会把炸弹里的
            // 小单张拆出来领出）。按理牌分组找出炸弹类整组，
            // 候选只要部分动了某个炸弹类组就排除；整组出
            // （手里只剩炸弹）不受影响。
            let hints = AI.hint(hand: hands[seat], last: nil, level: roundLevel)
            let bombGroups = AI.groupHand(hand: hands[seat],
                                          level: roundLevel)
                .filter {
                    Rules.analyze($0, level: roundLevel)?.isBombClass == true
                }
                .map { Set($0.map { $0.id }) }
            let safe = hints.filter { cards in
                let ids = Set(cards.map { $0.id })
                return bombGroups.allSatisfy { group in
                    let taken = group.intersection(ids).count
                    return taken == 0 || taken == group.count
                }
            }
            // 非炸弹类优先：整组小炸弹 main 虽小也不能超时甩出，
            // 手里只剩炸弹类时才整组出。
            let nonBomb = safe.filter {
                Rules.analyze($0, level: roundLevel)?.isBombClass == false
            }
            let pool = !nonBomb.isEmpty ? nonBomb
                : (safe.isEmpty ? hints : safe)
            let smallest = pool.min(by: { a, b in
                let ia = Rules.analyze(a, level: roundLevel)
                let ib = Rules.analyze(b, level: roundLevel)
                let ma = ia?.main ?? 0
                let mb = ib?.main ?? 0
                if ma != mb { return ma < mb }
                return a.count < b.count
            })
            if let lead = smallest {
                selected = []
                doPlay(seat: seat, cards: lead)
                message = seat == 0 ? "考虑超时，系统帮你出了最小的牌"
                    : "\(names[seat]) 考虑超时，系统帮出最小的牌"
                netBroadcast()
            }
        }
    }

    private func scheduleAI(seat: Int) {
        aiWork?.cancel()
        let token = gameToken
        let turn = turnSeq
        // AI 真实思考（v2.0.32，Hayden 要求）：不是算完假装等，
        // 思考时间内在后台真实评估候选出牌（枚举可管组合、拆
        // 组合损失、队友配合、残局封堵、前瞻剩余手牌结构、未来
        // 局面采样，见 AI.decide），算完才出牌。思考时长与局面
        // 复杂度挂钩：手牌越多、领出/桌面是炸弹类越复杂，思考
        // 越久，约 1.2–2.5 秒封顶不拖沓；简单跟牌/残局稍短。
        // 后台队列算，主线程不卡，15 秒倒计时正常走。托管代打
        // 同样节奏。思考期间头像旁小点动画指示。
        let hand = hands[seat]
        let partner = (seat + 2) % 4
        let partnerRemaining = finished.contains(partner) ? 0 : hands[partner].count
        let lastSeat = lastPlay?.seat ?? -1
        let lastCombo = (lastPlay != nil && lastPlay!.seat != seat)
            ? lastPlay!.combo : nil
        let opponents = [(seat + 1) % 4, (seat + 3) % 4]
            .filter { !finished.contains($0) }
        let opponentMin = opponents.map { hands[$0].count }.min() ?? 27
        let level = roundLevel
        let complexity = Double(hand.count) / 27.0
            + (lastCombo == nil ? 0.35
               : (lastCombo!.isBombClass ? 0.55 : 0.15))
            + (opponentMin <= 2 || partnerRemaining <= 2 ? 0.2 : 0)
        let budget = selfTestFastActive
            ? Double.random(in: 0.12...0.3)
            : min(2.5, max(1.2,
                1.05 + complexity * 0.9 + Double.random(in: 0...0.25)))
        let deadline = Date().addingTimeInterval(budget)
        aiThinkingSeat = seat
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let decision = AI.decide(
                hand: hand, last: lastCombo, level: level,
                partnerWinning: lastSeat == partner,
                partnerRemaining: partnerRemaining,
                opponentMinRemaining: opponentMin,
                deadline: deadline)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.gameToken == token,
                      self.turnSeq == turn, self.phase == .playing,
                      self.currentSeat == seat else { return }
                self.aiThinkingSeat = -1
                if seat == 0 && !self.trustee { return }
                if self.netRole == .host && seat != 0
                    && self.netHumanSeats.contains(seat)
                    && !self.netTrusteeSeats.contains(seat) { return }
                if let cs = decision.cards {
                    self.doPlay(seat: seat, cards: cs)
                } else {
                    self.doPass(seat: seat)
                }
            }
        }
    }

    // MARK: 出牌 / 不出

    private func removeCards(seat: Int, cards: [Card]) {
        let before = hands[seat].count
        let ids = Set(cards.map { $0.id })
        hands[seat] = hands[seat].filter { !ids.contains($0.id) }
        // 首次降到 10 张及以下：警报提示音（每人每局只响一次）
        if before > 10 && hands[seat].count <= 10
            && !hands[seat].isEmpty && !alarmPlayedSeats.contains(seat) {
            alarmPlayedSeats.insert(seat)
            SoundManager.shared.alarmSound()
        }
        if seat == 0 && grouped {
            groupedGroups = AI.groupHand(hand: hands[0], level: roundLevel)
            hands[0] = groupedGroups.flatMap { $0 }
        }
    }

    private func doPlay(seat: Int, cards: [Card]) {
        guard phase == .playing, let info = Rules.analyze(cards, level: roundLevel) else { return }
        aiThinkingSeat = -1
        firstMarkSeat = -1
        stopCountdown()
        aiWork?.cancel(); aiWork = nil

        let prevLast = lastPlay
        let wasBeat = prevLast != nil && prevLast!.seat != seat
        let remaining = hands[seat].count - cards.count
        let isFirstFinish = remaining == 0 && finished.isEmpty
        let bombLike = info.isBombClass
        if bombLike { bombCount += 1 }

        SoundManager.shared.playCardsSound()
        if info.type == .bomb || info.type == .jokerBomb {
            SoundManager.shared.bombSound()
            SoundManager.shared.haptic()
        }
        showFx(info: info, cards: cards, seat: seat)

        // 语音 + 气泡：接风前缀 / 压牌台词 / 本手牌型 / 余牌播报
        var bubbleText = playSpeechText(info: info, cards: cards)
        let wasJiefeng = (jiefengSeat == seat && !wasBeat)
        if wasJiefeng {
            speak(seat: seat, key: "jiefeng", text: "接风")
            bubbleText = "接风，" + bubbleText
            jiefengSeat = -1
        } else if wasBeat && !bombLike && Double.random(in: 0..<1) < 0.38 {
            let presses: [(String, String)] = [("dani", "大你"), ("yashang", "压上"), ("guanshang", "管上"),
                                               ("pressx1", "拿下"), ("pressx2", "跟上了"), ("pressx3", "压死你")]
            let p = presses[Int.random(in: 0..<presses.count)]
            speak(seat: seat, key: p.0, text: p.1)
            bubbleText = p.1 + "，" + bubbleText
        }
        speak(seat: seat, key: voiceKey(info: info, cards: cards), text: bubbleText)
        if remaining == 0 {
            speak(seat: seat, key: "wochuwanle", text: "我出完了")
            bubbleText += "，我出完了"
            if isFirstFinish {
                speak(seat: seat, key: "touyou", text: "头游")
                bubbleText += "，头游！"
            }
        } else if remaining == 1 {
            speak(seat: seat, key: "sheng1", text: "还剩一张")
            bubbleText += "，还剩一张"
        } else if remaining == 2 {
            speak(seat: seat, key: "sheng2", text: "还剩两张")
            bubbleText += "，还剩两张"
        } else if remaining == 3 {
            speak(seat: seat, key: "sheng3", text: "还剩三张")
            bubbleText += "，还剩三张"
        }
        setBubble(seat: seat, text: bubbleText)

        // 炸弹互动台词（排队播放，不打断本手播报）
        if info.type == .bomb && Double.random(in: 0..<1) < 0.6 {
            let taunts: [(String, String)] = [("btaunt1", "炸你没商量"), ("btaunt2", "吃我一炸")]
            let t = taunts[Int.random(in: 0..<taunts.count)]
            speak(seat: seat, key: t.0, text: t.1)
        }
        if info.type == .sflush && Double.random(in: 0..<1) < 0.6 {
            speak(seat: seat, key: "sftaunt", text: "同花顺服不服")
        }
        if info.type == .jokerBomb {
            speak(seat: seat, key: "twtaunt", text: "天王炸无敌了")
        }
        if bombLike, let prev = prevLast, prev.seat != seat,
           !finished.contains(prev.seat), Double.random(in: 0..<1) < 0.55 {
            let lines: [(String, String)] = [("bombed1", "哎哟"), ("bombed2", "好大的炸弹")]
            let l = lines[Int.random(in: 0..<lines.count)]
            speak(seat: prev.seat, key: l.0, text: l.1)
        }

        removeCards(seat: seat, cards: cards)
        recordSeq += 1
        let record = PlayRecord(id: recordSeq, seat: seat, cards: cards, combo: info)
        lastPlay = record
        tablePlays[seat] = record
        passes = 0
        if seat == 0 { selected = [] }
        hintIdx = 0

        if hands[seat].isEmpty && !finished.contains(seat) {
            finished.append(seat)
            message = "\(names[seat]) 出完牌，获得第 \(finished.count) 名！"
            let mate = (seat + 2) % 4
            if !finished.contains(mate) && Double.random(in: 0..<1) < 0.6 {
                let lines: [(String, String)] = [("mate1", "干得漂亮"), ("mate2", "好配合")]
                let l = lines[Int.random(in: 0..<lines.count)]
                speak(seat: mate, key: l.0, text: l.1)
            }
        } else {
            message = "\(names[seat]) 出了 \(info.name)（\(cards.count) 张）"
        }

        netEventSeq += 1
        lastNetEvent = NetEvent(seq: netEventSeq, kind: "play",
                                seat: seat,
                                cardIds: cards.map { $0.id },
                                bubble: bubbleText)
        advance(fromSeat: seat)
    }

    private func doPass(seat: Int) {
        guard phase == .playing, let last = lastPlay, last.seat != seat else { return }
        aiThinkingSeat = -1
        firstMarkSeat = -1
        stopCountdown()
        aiWork?.cancel(); aiWork = nil
        recordSeq += 1
        tablePlays[seat] = PlayRecord(id: recordSeq, seat: seat, cards: [], combo: nil)
        passes += 1
        SoundManager.shared.passSound()

        // 真要不起时多说「要不起」，否则轮换轻台词；同座位不连说同一句
        var cannotBeat = false
        if let lastCombo = last.combo {
            cannotBeat = AI.hint(hand: hands[seat], last: lastCombo, level: roundLevel).isEmpty
        }
        let pool: [(String, String)] = cannotBeat
            ? [("yaobuqi", "要不起"), ("yaobuqi", "要不起"), ("yaobuqi", "要不起"),
               ("guo", "过"), ("guanbushang", "管不上"), ("buchu", "不出"),
               ("passx1", "让给你"), ("passx2", "我不要")]
            : [("buchu", "不出"), ("guo", "过"), ("guole", "过了"), ("bugen", "不跟"),
               ("guanbushang", "管不上"), ("yaobuqi", "要不起"),
               ("passx1", "让给你"), ("passx2", "我不要"), ("passx3", "你先走")]
        var pick = pool[Int.random(in: 0..<pool.count)]
        if pick.0 == lastPassKey[seat] {
            let alt = pool.filter { $0.0 != pick.0 }
            if !alt.isEmpty { pick = alt[Int.random(in: 0..<alt.count)] }
        }
        lastPassKey[seat] = pick.0
        hintIdx = 0
        speak(seat: seat, key: pick.0, text: pick.1)
        setBubble(seat: seat, text: pick.1)
        message = "\(names[seat]) 不出"
        netEventSeq += 1
        lastNetEvent = NetEvent(seq: netEventSeq, kind: "pass",
                                seat: seat, cardIds: [],
                                bubble: pick.1)
        advance(fromSeat: seat)
    }

    private func advance(fromSeat: Int) {
        if checkRoundEnd() { return }
        guard let last = lastPlay else {
            beginTurn(nextAlive(fromSeat))
            return
        }
        let activeCount = aliveSeats().count
        let needPasses = finished.contains(last.seat) ? activeCount : activeCount - 1
        if passes >= needPasses {
            // 本轮结束：赢家重新领出；赢家已走完（头游出完、其余
            // 全不出）则由其对家接风领出（v2.1.7 修复：此前错给
            // 逆时针下家对手）；对家也已出完才取下家领出。
            let leader: Int
            if finished.contains(last.seat) {
                let partner = (last.seat + 2) % 4
                if !finished.contains(partner) {
                    leader = partner
                    jiefengSeat = leader
                } else {
                    leader = nextAlive(last.seat)
                }
            } else {
                leader = last.seat
            }
            tablePlays = [:]
            lastPlay = nil
            passes = 0
            message = "新的一轮，\(names[leader]) 先出"
            beginTurn(leader)
            return
        }
        var next = nextAlive(fromSeat)
        if next == last.seat && passes > 0 {
            next = nextAlive(next)
        }
        beginTurn(next)
    }

    private func checkRoundEnd() -> Bool {
        if finished.count >= 3 {
            if let lastSeat = aliveSeats().first {
                finished.append(lastSeat)
            }
            settle()
            return true
        }
        // 双下：一队两人先走完，立即结算
        if finished.count == 2 && finished[0] % 2 == finished[1] % 2 {
            let rest = aliveSeats()
            finished.append(contentsOf: rest)
            settle()
            return true
        }
        return false
    }

    private func settle() {
        stopCountdown()
        aiWork?.cancel(); aiWork = nil
        let f = finished
        guard f.count == 4 else { return }
        lastFinish = f
        let winTeam = f[0] % 2
        let partnerRank = (f.firstIndex(of: (f[0] + 2) % 4) ?? 3) + 1   // 2/3/4
        var up = partnerRank == 2 ? 3 : (partnerRank == 3 ? 2 : 1)
        var matchWin = false
        if teamLevelIdx[winTeam] >= levels.count - 1 {
            if partnerRank != 4 {
                matchWin = true
            } else {
                up = 0   // 打 A 队友末游：保级
            }
        }
        if !matchWin {
            teamLevelIdx[winTeam] = min(levels.count - 1, teamLevelIdx[winTeam] + up)
        }
        roundLevel = levels[teamLevelIdx[winTeam]]
        matchOver = matchWin

        let mult = min(32, Int(pow(2.0, Double(bombCount))))
        let rankNames = ["头游", "二游", "三游", "末游"]
        var rankLine = ""
        for (i, seat) in f.enumerated() {
            rankLine += "\(rankNames[i]) \(names[seat])\(seat % 2 == 0 ? "（我方）" : "（对方）")"
            if i < 3 { rankLine += " · " }
        }

        if matchWin {
            settlementTitle = "🏆 \(winTeam == 0 ? "我方" : "对方") 赢下整场！"
            settlementText = "打 A 成功，全场结束。点击下一局重新从打 2 开始。"
        } else {
            settlementTitle = winTeam == 0 ? "我方获胜" : "对方获胜"
            settlementText = "\(winTeam == 0 ? "我方" : "对方")头游，队友第 \(partnerRank) 名，升 \(up) 级。下一局打 \(rankText(roundLevel))。"
        }
        settlementText += " 本局倍数 ×\(mult)（炸弹 \(bombCount) 个）。\n" + rankLine
        if mode == .quick {
            // 单机快速一局有「再来一局」按钮（v2.1.3）；联机快速
            // 一局结算保持原样，文案仍是回首页结束房间。
            let ending = netRole == .none
                ? "点「再来一局」直接重开，或回到首页。"
                : "点下面按钮回首页看结果。"
            settlementText = "快速一局结果：\(winTeam == 0 ? "我方获胜" : "对方获胜") · 头游 \(names[f[0]]) · \(winTeam == 0 ? "我方" : "对方")升 \(up) 级。快速一局到此结束，\(ending)\n" + rankLine
        }
        message = settlementTitle
        settlementInfo = NetSettlement(
            finished: f, winTeam: winTeam, partnerRank: partnerRank,
            up: up, matchWin: matchWin, bombCount: bombCount,
            roundLevelAfter: roundLevel)

        if winTeam == 0 {
            SoundManager.shared.winSound()
        } else {
            SoundManager.shared.loseSound()
        }
        if partnerRank == 2 {
            speak(seat: f[0], key: "winsk", text: "双扣大胜")
            setBubble(seat: f[0], text: "双扣大胜")
        } else {
            let lines: [(String, String)] = [("yinglapiaoliang", "赢啦，漂亮"), ("womenyingla", "我们赢啦"), ("win2", "拿下这一局")]
            let l = lines[Int.random(in: 0..<lines.count)]
            speak(seat: f[0], key: l.0, text: l.1)
            setBubble(seat: f[0], text: l.1)
        }
        let losers = f.filter { $0 % 2 != winTeam }
        if let loser = losers.first, Double.random(in: 0..<1) < 0.85 {
            if partnerRank == 2 {
                speak(seat: loser, key: "losesk", text: "被双扣了")
            } else if partnerRank == 4 {
                speak(seat: loser, key: "baoji", text: "还好保住了")
            } else {
                let lines: [(String, String)] = [("lose1", "这把输了"), ("lose2", "下局翻盘")]
                let l = lines[Int.random(in: 0..<lines.count)]
                speak(seat: loser, key: l.0, text: l.1)
            }
        }

        // 稍停留让最后一手看清，再弹结算（网页版延时 650ms）
        let token = gameToken
        DispatchQueue.main.asyncAfter(
            deadline: .now() + (selfTestFastActive ? 0.25 : 0.65)) {
            [weak self] in
            guard let self = self, self.gameToken == token else { return }
            self.phase = .settlement
            self.netBroadcast()
        }
        netBroadcast()
    }

    // MARK: 特效 / 气泡 / 语音文本

    /// 牌型特效触发（v2.0.15）：炸弹/天王炸/同花顺/顺子/钢板/
    /// 三连对各有 distinct 的 Core Animation 特效（ComboFxView），
    /// 玩家与 AI 出这些牌型都触发；单/对/三张/三带二不触发。
    /// 特效约 1.15 秒，不挡出牌节奏；音效遵守设置开关。
    private func showFx(info: Combo, cards: [Card], seat: Int) {
        let kind: ComboFxKind
        let word: String
        switch info.type {
        case .bomb:
            kind = .bomb
            word = playSpeechText(info: info, cards: cards)
                .replacingOccurrences(of: "！", with: "")
        case .jokerBomb:
            kind = .jokerBomb; word = "天王炸"
        case .sflush:
            kind = .sflush; word = "同花顺"
            SoundManager.shared.sflushSound()
        case .straight:
            kind = .straight; word = "顺子"
            SoundManager.shared.straightSound()
        case .trioSeq:
            kind = .trioSeq; word = "钢板"
            SoundManager.shared.steelSound()
        case .pairSeq:
            kind = .pairSeq; word = "三连对"
            SoundManager.shared.pairSeqSound()
        default:
            return
        }
        let suitText = cards.first(where: { $0.suit >= 0 })?.suitText ?? ""
        fxSeq += 1
        let event = ComboFxEvent(id: fxSeq, kind: kind, text: word,
                                 count: cards.count, suitText: suitText,
                                 seat: seat)
        comboFx = event
        let token = gameToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak self] in
            guard let self = self, self.gameToken == token else { return }
            if self.comboFx?.id == event.id { self.comboFx = nil }
        }
    }

    private func setBubble(seat: Int, text: String) {
        bubble[seat] = text
        let token = gameToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self = self, self.gameToken == token else { return }
            if self.bubble[seat] == text {
                self.bubble[seat] = nil
            }
        }
    }

    /// 调 SoundManager 播语音；气泡由调用方按整句设置（排队同步由
    /// SoundManager 负责，本文件只负责发键）。
    private func speak(seat: Int, key: String, text: String) {
        _ = text   // 气泡整句由调用方 setBubble 设置，这里只发语音键
        SoundManager.shared.speak(seat: seat, key: key)
        if netRole == .host {
            netVoiceSeq += 1
            recentNetVoices.append(NetVoice(seq: netVoiceSeq,
                                            seat: seat, key: key))
            if recentNetVoices.count > 24 {
                recentNetVoices.removeFirst(recentNetVoices.count - 24)
            }
        }
    }

    /// 牌面口头叫法：A=尖 K=凯 Q=圈 J=勾，其余数字中文。
    private func faceSpeak(_ rank: Int) -> String {
        switch rank {
        case 2: return "二"
        case 3: return "三"
        case 4: return "四"
        case 5: return "五"
        case 6: return "六"
        case 7: return "七"
        case 8: return "八"
        case 9: return "九"
        case 10: return "十"
        case 11: return "勾"
        case 12: return "圈"
        case 13: return "凯"
        case 14: return "尖"
        default: return "\(rank)"
        }
    }

    private func mainFaceSpeak(info: Combo) -> String {
        if info.main == 100 { return "大王" }
        if info.main == 99 { return "小王" }
        if info.main == 90 { return faceSpeak(roundLevel) }
        return faceSpeak(info.main)
    }

    private func playSpeechText(info: Combo, cards: [Card]) -> String {
        switch info.type {
        case .single: return mainFaceSpeak(info: info)
        case .pair: return "对" + mainFaceSpeak(info: info)
        case .trio: return "三张" + mainFaceSpeak(info: info)
        case .full: return "三带二"
        case .straight: return "顺子"
        case .pairSeq: return "连对"
        case .trioSeq: return "钢板"
        case .bomb:
            let cn = [4: "四", 5: "五", 6: "六", 7: "七", 8: "八", 9: "九", 10: "十"]
            return (cn[cards.count] ?? "\(cards.count)") + "张炸弹！"
        case .sflush: return "同花顺！"
        case .jokerBomb: return "天王炸！"
        }
    }

    /// 本手牌型的语音键。单/对/三按主牌点数：s/p/t + 点数文本
    /// （2...10/J/Q/K/A），王单张 sXW/sDW，王对子无专用键、
    /// 用 sXW/sDW（网页版「对大王」实际也只播「大王」一段）。
    private func voiceKey(info: Combo, cards: [Card]) -> String {
        switch info.type {
        case .single, .pair, .trio:
            let prefix = info.type == .single ? "s" : (info.type == .pair ? "p" : "t")
            if info.main == 100 { return "sDW" }
            if info.main == 99 { return "sXW" }
            if info.main == 90 { return prefix + rankText(roundLevel) }
            return prefix + rankText(info.main)
        case .full: return "sandaier"
        case .straight: return "shunzi"
        case .pairSeq: return "liandui"
        case .trioSeq: return "gangban"
        case .bomb:
            return cards.count >= 4 && cards.count <= 10 ? "zha\(cards.count)" : "zhadan"
        case .sflush: return "tonghuashun"
        case .jokerBomb: return "tianwangzha"
        }
    }

    // MARK: 玩家操作

    private func selectedCards() -> [Card] {
        return hands[0].filter { selected.contains($0.id) }
    }

    func toggleSelect(_ card: Card) {
        // 点手牌取消托管（网页版同款）
        if trustee { setTrustee(false) }
        guard hands[0].contains(where: { $0.id == card.id }) else { return }
        SoundManager.shared.click()
        if selected.contains(card.id) {
            selected.remove(card.id)
        } else {
            selected.insert(card.id)
        }
        hintIdx = 0
    }

    /// 滑动选牌批量设置（v2.0.25）：一次手势事件划过的牌
    /// 整批选中/取消，只发布一次更新；音效+轻震动反馈一次，
    /// 避免逐张 toggle 的多次重排与双重点击音。
    func slideSelect(_ cards: [Card], select: Bool) {
        if trustee { setTrustee(false) }
        let ids = Set(cards.map { $0.id })
            .intersection(Set(hands[0].map { $0.id }))
        guard !ids.isEmpty else { return }
        if select {
            guard !ids.isSubset(of: selected) else { return }
            selected.formUnion(ids)
        } else {
            guard !ids.isDisjoint(with: selected) else { return }
            selected.subtract(ids)
        }
        SoundManager.shared.click()
        SoundManager.shared.haptic()
        hintIdx = 0
    }

    /// 整组已选中时单点组合内某张（v2.0.25，Hayden 要求）：
    /// 只保留该张选中，取消组合内其他牌，其他组合的选中
    /// 状态保持不变。
    func selectOnlyInGroup(_ group: [Card], card: Card) {
        if trustee { setTrustee(false) }
        let groupIds = Set(group.map { $0.id })
        guard groupIds.contains(card.id) else { return }
        selected.subtract(groupIds)
        selected.insert(card.id)
        SoundManager.shared.click()
        SoundManager.shared.haptic()
        hintIdx = 0
    }

    func clearSelection() {
        selected = []
        hintIdx = 0
    }

    func selectCards(_ cards: [Card]) {
        let handIds = Set(hands[0].map { $0.id })
        selected = Set(cards.map { $0.id }).intersection(handIds)
    }

    func playSelected() {
        guard isPlayerTurn else { return }
        let cs = selectedCards()
        if cs.isEmpty {
            SoundManager.shared.error()
            message = "先点选手牌，再出牌"
            return
        }
        guard let info = Rules.analyze(cs, level: roundLevel) else {
            SoundManager.shared.error()
            message = "这不是合法牌型，换一组合试试"
            return
        }
        if let last = lastPlay, last.seat != 0, let lastCombo = last.combo,
           !Rules.canBeat(info, lastCombo) {
            SoundManager.shared.error()
            message = "管不住 \(names[last.seat]) 的\(lastCombo.name)，换大一点的牌或点「不出」"
            return
        }
        SoundManager.shared.click()
        if netRole == .guest {
            lan.guestSendPlay(cardIds: cs.map { $0.id })
            selected = []
            stopNoBeat()
            message = "已出牌，等待主机确认…"
            return
        }
        doPlay(seat: 0, cards: cs)
    }

    func pass() {
        guard isPlayerTurn else { return }
        guard let last = lastPlay, last.seat != 0 else {
            SoundManager.shared.error()
            message = "这一轮由你先出，不能不出"
            return
        }
        if netRole == .guest {
            lan.guestSendPass()
            selected = []
            stopNoBeat()
            return
        }
        doPass(seat: 0)
    }

    /// 智能提示：跟牌给最小可管组合、连续点按由小到大轮换；
    /// 队友正赢建议不出、对手残局封堵、队友剩少牌送小牌、
    /// 能一手走完优先（逻辑在 AI.hintAdvice）。
    func hint() {
        guard isPlayerTurn else { return }
        SoundManager.shared.click()
        let lastCombo: Combo?
        var partnerWinning = false
        if let last = lastPlay, last.seat != 0 {
            lastCombo = last.combo
            partnerWinning = last.seat == 2
        } else {
            lastCombo = nil
        }
        let partnerRemaining = finished.contains(2) ? 0 : hands[2].count
        let opponentRemaining = [1, 3]
            .filter { !finished.contains($0) }
            .map { hands[$0].count }
        let advice = AI.hintAdvice(
            hand: hands[0], last: lastCombo, level: roundLevel,
            partnerWinning: partnerWinning,
            partnerRemaining: partnerRemaining,
            opponentMinRemaining: opponentRemaining.min() ?? 27)
        if advice.combos.isEmpty {
            SoundManager.shared.error()
            message = advice.passAdvice ?? "没有能管住的牌，建议点「不出」"
            return
        }
        let pick = advice.combos[hintIdx % advice.combos.count]
        hintIdx += 1
        selectCards(pick)
        if let info = Rules.analyze(pick, level: roundLevel) {
            var text = "提示：\(info.name)（再点一次提示换一组合）"
            if let note = advice.note, hintIdx == 1 {
                text = "\(note) 提示：\(info.name)"
            }
            message = text
        }
    }

    /// 分组模式短按整组：整组已全选则取消，否则整组选中。
    func toggleSelectGroup(_ cards: [Card]) {
        if trustee { setTrustee(false) }
        let ids = Set(cards.map { $0.id })
        SoundManager.shared.click()
        if ids.isSubset(of: selected) {
            selected.subtract(ids)
        } else {
            selected.formUnion(ids)
        }
        hintIdx = 0
    }

    /// 一键理：切换分组/普通排序。分组用 AI.groupHand 最优分组搜索
    /// （炸弹/同花顺/钢板/连对/顺子/三带二成型保留，逢人配智能分配，
    /// 组数与单张尽量少），结果缓存供显示层按列铺开；
    /// 再点一次恢复按点数排序（照网页版切换行为）。
    func sortToggle() {
        SoundManager.shared.click()
        guard screen == .game, phase != .dealing else { return }
        grouped = !grouped
        if grouped {
            groupedGroups = AI.groupHand(hand: hands[0], level: roundLevel)
            hands[0] = groupedGroups.flatMap { $0 }
            message = "已一键理牌：按牌型组合分组，短按整组选、长按选单张"
        } else {
            groupedGroups = []
            hands[0] = Rules.sortedHand(hands[0], level: roundLevel)
            message = "已恢复按点数排序"
        }
    }

    /// 花色一键选同花顺：重复点同一花色换下一组（照网页版
    /// findSuitFlushes：逢人配可补缺口，红桃时逢人配也可作本点牌）。
    func selectSuitFlush(suit: Int) {
        SoundManager.shared.click()
        guard screen == .game, phase == .playing || phase == .tribute else { return }
        let groups = findSuitFlushes(hand: hands[0], suit: suit)
        if groups.isEmpty {
            // 灰色花色点击只轻提示，不放错误音（v2.0.22）
            let suitText = ["♠", "♥", "♣", "♦"][max(0, min(3, suit))]
            message = "你手里没有 \(suitText) 的同花顺"
            return
        }
        let sig = groups.map { g in g.map { $0.id }.sorted().map { String($0) }.joined(separator: ",") }
            .joined(separator: ";")
        if sfCycleSuit == suit && sfCycleSig == sig {
            sfCycleIdx = (sfCycleIdx + 1) % groups.count
        } else {
            sfCycleSuit = suit
            sfCycleIdx = 0
            sfCycleSig = sig
        }
        selectCards(groups[sfCycleIdx])
        hintIdx = 0
        let suitText = ["♠", "♥", "♣", "♦"][max(0, min(3, suit))]
        message = "已选中 \(suitText) 同花顺（第 \(sfCycleIdx + 1)/\(groups.count) 组），点「出牌」即可打出"
            + (groups.count > 1 ? "；再点一次 \(suitText) 换下一组" : "")
    }

    /// 花色按钮配色判定（v2.0.22，Hayden 参考天天爱掼蛋）：
    /// 该花色当前手牌能组成同花顺（含逢人配补位、A2345/10JQKA）
    /// 才彩色亮起，没有则灰色。按手牌 id+级牌签名缓存，手牌
    /// 变化（出牌/进贡/新局）签名即变、自动重算；显示层每帧
    /// 调用只比签名，不重复枚举。
    func suitFlushAvailable(suit: Int) -> Bool {
        guard suit >= 0, suit < 4, hands.count > 0 else { return false }
        let sig = "\(roundLevel)|" + hands[0].map { String($0.id) }.sorted().joined(separator: ",")
        if sig != sfAvailSig {
            sfAvailSig = sig
            sfAvailCache = (0..<4).map { !findSuitFlushes(hand: hands[0], suit: $0).isEmpty }
        }
        return sfAvailCache[suit]
    }

    private func findSuitFlushes(hand: [Card], suit: Int) -> [[Card]] {
        var byRank: [Int: [Card]] = [:]
        var wilds: [Card] = []
        for c in hand {
            if c.joker != 0 { continue }
            if c.isWild(level: roundLevel) { wilds.append(c); continue }
            if c.suit == suit { byRank[c.rank, default: []].append(c) }
        }
        func faceOfVal(_ v: Int) -> Int { return (v == 1 || v == 14) ? 14 : v }
        var groups: [(cards: [Card], main: Int)] = []
        var seenSig = Set<String>()
        for s in 1...10 {
            let faces = (0..<5).map { faceOfVal(s + $0) }
            var pick: [Card] = []
            var missing = 0
            var wildAsSelf = false
            for f in faces {
                if let cs = byRank[f], !cs.isEmpty {
                    pick.append(cs[0])
                } else if suit == 1 && f == roundLevel && !wilds.isEmpty {
                    pick.append(wilds[0])
                    wildAsSelf = true
                } else {
                    missing += 1
                }
            }
            if missing > wilds.count - (wildAsSelf ? 1 : 0) { continue }
            var combo = pick
            var wi = wildAsSelf ? 1 : 0
            for _ in 0..<missing {
                combo.append(wilds[wi])
                wi += 1
            }
            if combo.count != 5 { continue }
            guard let info = Rules.analyze(combo, level: roundLevel), info.type == .sflush else { continue }
            let sig = faces.map { String($0) }.joined(separator: ",") + "|w\(missing)" + (wildAsSelf ? "s" : "")
            if seenSig.contains(sig) { continue }
            seenSig.insert(sig)
            groups.append((cards: combo, main: info.main))
        }
        groups.sort { $0.main < $1.main }
        return groups.map { $0.cards }
    }

    func setTrustee(_ on: Bool) {
        if netRole == .guest {
            if trustee == on { return }
            trustee = on
            if on { stopNoBeat() }
            SoundManager.shared.click()
            lan.guestSendTrustee(on)
            message = on ? "已开启托管，AI 替你出牌 · 点任意手牌或再点托管取消"
                         : "已取消托管，恢复手动出牌"
            return
        }
        trustee = on
        if on { stopNoBeat() }
        SoundManager.shared.click()
        if on {
            message = "已开启托管，AI 替你出牌 · 点任意手牌或再点托管取消"
            if isPlayerTurn {
                scheduleAI(seat: 0)
            }
        } else {
            if currentSeat == 0 {
                aiWork?.cancel()
                aiWork = nil
                if isPlayerTurn {
                    countdown = 15
                    armCountdown()
                    checkNoBeat()
                }
            }
            message = "已取消托管，恢复手动出牌"
        }
    }
}

// MARK: - 局域网联机（v2.1.0）

extension GameViewModel {

    /// 房主开局：真人座位用昵称/头像，空位 AI 补位（名字按座位池随机）。
    func startLanGame(mode: GameMode, humanNames: [Int: String],
                      humanAvatars: [Int: String],
                      selfTestFast: Bool = false) {
        // 普通联机开局一律不用自测加速（v2.1.1 防残留）
        netSelfTestFast = selfTestFast
        cancelPendingGuestSnapshot()
        netRole = .host
        netHumanSeats = Set(humanNames.keys)
        netTrusteeSeats = []
        netMySeat = 0
        self.mode = mode
        teamLevelIdx = [0, 0]
        roundLevel = levels[0]
        lastFinish = nil
        matchOver = false
        trustee = false
        var newNames = names
        var newAvatars = avatarResources
        let aiAvatars = [1: "AvatarMale1", 2: "AvatarMale2",
                         3: "AvatarFemale1"]
        for seat in 0..<4 {
            if let n = humanNames[seat] {
                newNames[seat] = n
                newAvatars[seat] = humanAvatars[seat]
                    ?? (seat == 0 ? "AvatarSelf" : (aiAvatars[seat] ?? "AvatarMale1"))
            } else if seat > 0 {
                let pool = namePools[seat] ?? ["AI"]
                newNames[seat] = pool[Int.random(in: 0..<pool.count)]
                newAvatars[seat] = aiAvatars[seat] ?? "AvatarMale1"
            }
        }
        names = newNames
        avatarResources = newAvatars
        screen = .game
        SoundManager.shared.setBGM(settings.bgm)
        scheduleStartRound(first: true)
    }

    func netReset() {
        netSelfTestFast = false
        cancelPendingGuestSnapshot()
        netRole = .none
        netHumanSeats = []
        netTrusteeSeats = []
        netMySeat = 0
        lastNetEvent = nil
        recentNetVoices = []
        guestLastEventSeq = 0
        guestLastVoiceSeq = 0
        guestDealSeq = -1
        settlementInfo = nil
    }

    func netBroadcast() {
        if netRole == .host {
            lan.broadcastSnapshot()
        }
    }

    // MARK: 主机：远程操作校验

    func netRemotePlay(seat: Int, cardIds: [Int]) -> String? {
        guard netRole == .host, phase == .playing else {
            return "现在不能出牌"
        }
        guard currentSeat == seat else { return "还没轮到你" }
        let handIds = Set(hands[seat].map { $0.id })
        guard Set(cardIds).isSubset(of: handIds),
              cardIds.count == Set(cardIds).count, !cardIds.isEmpty
        else { return "手牌数据不对" }
        let cards = hands[seat].filter { cardIds.contains($0.id) }
        guard let info = Rules.analyze(cards, level: roundLevel) else {
            return "这不是合法牌型"
        }
        if let last = lastPlay, last.seat != seat,
           let lastCombo = last.combo,
           !Rules.canBeat(info, lastCombo) {
            return "管不住上家的\(lastCombo.name)"
        }
        doPlay(seat: seat, cards: cards)
        return nil
    }

    func netRemotePass(seat: Int) -> String? {
        guard netRole == .host, phase == .playing else {
            return "现在不能不出"
        }
        guard currentSeat == seat else { return "还没轮到你" }
        guard let last = lastPlay, last.seat != seat else {
            return "这一轮由你先出，不能不出"
        }
        doPass(seat: seat)
        return nil
    }

    func netSetTrustee(seat: Int, on: Bool) {
        guard netRole == .host else { return }
        if on {
            netTrusteeSeats.insert(seat)
            if phase == .playing && currentSeat == seat {
                scheduleAI(seat: seat)
            }
        } else {
            netTrusteeSeats.remove(seat)
            if phase == .playing && currentSeat == seat {
                aiWork?.cancel(); aiWork = nil
                aiThinkingSeat = -1
                countdown = 15
                armCountdown()
            }
        }
        netBroadcast()
    }

    func netSeatDisconnected(seat: Int) {
        guard netRole == .host else { return }
        netTrusteeSeats.insert(seat)
        message = "\(names[seat]) 掉线，AI 托管继续"
        if phase == .playing && currentSeat == seat {
            scheduleAI(seat: seat)
        }
        netBroadcast()
    }

    func netSeatReconnected(seat: Int) {
        guard netRole == .host else { return }
        netTrusteeSeats.remove(seat)
        message = "\(names[seat]) 已重连"
        if phase == .playing && currentSeat == seat {
            aiWork?.cancel(); aiWork = nil
            aiThinkingSeat = -1
            countdown = 15
            armCountdown()
        }
        netBroadcast()
    }

    // MARK: 主机：生成快照（只含收件人手牌）

    func makeNetSnapshot(forSeat seat: Int,
                         onlineSeats: [Int]) -> NetSnapshot {
        let partner = (seat + 2) % 4
        let partnerIds = (finished.contains(seat)
                          && !finished.contains(partner))
            ? hands[partner].map { $0.id } : []
        let phaseText: String
        switch phase {
        case .dealing: phaseText = "dealing"
        case .tribute: phaseText = "tribute"
        case .playing: phaseText = "playing"
        case .settlement: phaseText = "settlement"
        case .idle: phaseText = "playing"
        }
        var bubbleDict: [String: String] = [:]
        for (s, t) in bubble { bubbleDict[String(s)] = t }
        return NetSnapshot(
            phase: phaseText,
            mode: mode == .quick ? "quick" : "full",
            yourSeat: seat,
            handIds: hands[seat].map { $0.id },
            partnerHandIds: partnerIds,
            counts: hands.map { $0.count },
            names: names,
            avatars: avatarResources,
            humanSeats: Array(netHumanSeats).sorted(),
            trusteeSeats: Array(netTrusteeSeats).sorted(),
            onlineSeats: onlineSeats,
            currentSeat: currentSeat,
            firstMarkSeat: firstMarkSeat,
            aiThinkingSeat: aiThinkingSeat,
            lastPlaySeat: lastPlay?.seat ?? -1,
            lastPlayIds: lastPlay?.cards.map { $0.id } ?? [],
            tablePlays: tablePlays.values.map {
                NetTablePlay(seat: $0.seat,
                             cardIds: $0.cards.map { $0.id })
            },
            finished: finished,
            roundLevel: roundLevel,
            teamLevelIdx: teamLevelIdx,
            countdown: countdown,
            message: message,
            tributeNote: tributeNote,
            bubble: bubbleDict,
            settlement: settlementInfo,
            matchOver: matchOver,
            event: lastNetEvent,
            voices: recentNetVoices,
            dealSeq: dealSeqCounter)
    }

    // MARK: 客人：应用快照（座位旋转到自己在底部）

    private func cancelPendingGuestSnapshot() {
        guestDealWork?.cancel()
        guestDealWork = nil
        pendingGuestSnapshot = nil
    }

    /// 客人本地发牌动画播完后应用暂存快照。
    private func schedulePendingGuestSnapshot() {
        guestDealWork?.cancel()
        guard let pending = pendingGuestSnapshot else { return }
        let seq = pending.dealSeq
        let remain = max(0.01, DealTiming.total
            - Date().timeIntervalSince(dealStartedAt))
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  let snap = self.pendingGuestSnapshot,
                  snap.dealSeq == seq else { return }
            self.pendingGuestSnapshot = nil
            self.guestDealWork = nil
            self.applyNetSnapshot(snap, bypassDealHold: true)
        }
        guestDealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remain,
                                      execute: work)
    }

    func applyNetSnapshot(_ snap: NetSnapshot,
                          bypassDealHold: Bool = false) {
        if !bypassDealHold {
            let elapsed = Date().timeIntervalSince(dealStartedAt)
            let localDealRunning = phase == .dealing
                && snap.dealSeq == guestDealSeq
                && elapsed < DealTiming.total - 0.02
            if localDealRunning && snap.phase != "dealing" {
                // 主机已进贡/开打，但客人动画还没播完：暂存
                // 最新快照，动画播满再应用（v2.1.1 同步等待）。
                pendingGuestSnapshot = snap
                schedulePendingGuestSnapshot()
                return
            }
            if snap.dealSeq != guestDealSeq && snap.phase != "dealing" {
                // 没收到 dealing 快照就直接收到新局 playing/
                // tribute（丢包/重连恰逢开局）：若确是刚发完
                // 的新局（四家接近 27 张、无人走完），先在
                // 本地完整播一遍发牌动画，再应用该快照；
                // 中途重连（已打多手）不重播，直接同步。
                let freshDeal = snap.finished.isEmpty
                    && snap.counts.allSatisfy { $0 >= 21 }
                    && snap.handIds.count >= 21
                if freshDeal {
                    var dealingSnap = snap
                    dealingSnap.phase = "dealing"
                    dealingSnap.tablePlays = []
                    dealingSnap.lastPlaySeat = -1
                    dealingSnap.lastPlayIds = []
                    dealingSnap.event = nil
                    dealingSnap.voices = []
                    dealingSnap.settlement = nil
                    dealingSnap.aiThinkingSeat = -1
                    dealingSnap.countdown = 15
                    dealingSnap.message = "发牌中…"
                    applyNetSnapshot(dealingSnap, bypassDealHold: true)
                    pendingGuestSnapshot = snap
                    schedulePendingGuestSnapshot()
                    return
                }
            }
            if snap.phase == "dealing" {
                cancelPendingGuestSnapshot()
            }
        }
        netRole = .guest
        netMySeat = snap.yourSeat
        let r = snap.yourSeat
        func rot(_ seat: Int) -> Int {
            return seat < 0 ? -1 : (seat - r + 4) % 4
        }
        let deck = Rules.makeDeck()
        let byId = Dictionary(uniqueKeysWithValues: deck.map { ($0.id, $0) })
        func cards(_ ids: [Int]) -> [Card] {
            return ids.compactMap { byId[$0] }
        }

        mode = snap.mode == "quick" ? .quick : .full
        roundLevel = snap.roundLevel
        let myTeam = r % 2
        if snap.teamLevelIdx.count == 2 {
            teamLevelIdx = [snap.teamLevelIdx[myTeam],
                            snap.teamLevelIdx[1 - myTeam]]
        }
        names = (0..<4).map { snap.names[(r + $0) % 4] }
        avatarResources = (0..<4).map { snap.avatars[(r + $0) % 4] }
        avatarResources[0] = "AvatarSelf"
        netHumanSeats = Set(snap.humanSeats.map { rot($0) })
        matchOver = snap.matchOver
        message = snap.message
        tributeNote = snap.tributeNote
        finished = snap.finished.map { rot($0) }
        currentSeat = rot(snap.currentSeat)
        firstMarkSeat = rot(snap.firstMarkSeat)
        aiThinkingSeat = rot(snap.aiThinkingSeat)
        countdown = snap.countdown

        // 手牌：本人真实手牌；对家已出完可见时真实牌；其余占位计数
        let myHand = cards(snap.handIds)
        let handChanged = Set(myHand.map { $0.id })
            != Set(hands[0].map { $0.id })
        var newHands: [[Card]] = [[], [], [], []]
        for local in 0..<4 {
            let hostSeat = (r + local) % 4
            let count = local < snap.counts.count
                ? snap.counts[hostSeat] : 0
            if local == 0 {
                newHands[0] = myHand
            } else if local == 2 && !snap.partnerHandIds.isEmpty {
                newHands[2] = cards(snap.partnerHandIds)
            } else {
                newHands[local] = (0..<count).map { i in
                    Card(id: -1000 - local * 100 - i,
                         rank: 2, suit: 0, joker: 0)
                }
            }
        }
        hands = newHands
        if handChanged {
            selected = selected.intersection(Set(myHand.map { $0.id }))
            if grouped {
                groupedGroups = AI.groupHand(hand: hands[0],
                                             level: roundLevel)
                hands[0] = groupedGroups.flatMap { $0 }
            } else {
                hands[0] = Rules.sortedHand(hands[0], level: roundLevel)
            }
        }

        // 桌面出牌
        var plays: [Int: PlayRecord] = [:]
        for tp in snap.tablePlays {
            let cs = cards(tp.cardIds)
            plays[rot(tp.seat)] = PlayRecord(
                id: tp.seat + 1, seat: rot(tp.seat), cards: cs,
                combo: cs.isEmpty ? nil
                    : Rules.analyze(cs, level: roundLevel))
        }
        tablePlays = plays
        if snap.lastPlaySeat >= 0, !snap.lastPlayIds.isEmpty {
            let cs = cards(snap.lastPlayIds)
            lastPlay = PlayRecord(
                id: 999, seat: rot(snap.lastPlaySeat), cards: cs,
                combo: Rules.analyze(cs, level: roundLevel))
        } else {
            lastPlay = nil
        }

        // 阶段与发牌动画
        let newPhase: Phase
        switch snap.phase {
        case "dealing": newPhase = .dealing
        case "tribute": newPhase = .tribute
        case "settlement": newPhase = .settlement
        default: newPhase = .playing
        }
        if snap.dealSeq != guestDealSeq {
            guestDealSeq = snap.dealSeq
            grouped = false
            groupedGroups = []
            selected = []
            trustee = false
            guestAlarmSeats = []
            dealStartedAt = Date()
            dealCounter.counts = [0, 0, 0, 0]
            let seq = snap.dealSeq
            for round in 0..<7 {
                let count = min(27, (round + 1) * 4)
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.5 + Double(round) * 0.24) {
                    [weak self] in
                    guard let self = self,
                          self.guestDealSeq == seq,
                          self.phase == .dealing else { return }
                    self.dealCounter.counts = [count, count, count, count]
                }
            }
        }
        phase = newPhase
        trustee = snap.trusteeSeats.contains(r)
        if phase != .dealing {
            dealCounter.counts = snap.counts.map { min($0, 27) }
            // 旋转计数顺序与本地座位对齐
            dealCounter.counts = (0..<4).map {
                snap.counts[(r + $0) % 4]
            }
        }
        screen = .game

        // 结算文案按客人视角重建（我方/对方）
        if let info = snap.settlement {
            let strings = settlementStrings(info: info, viewerSeat: r)
            settlementTitle = strings.title
            settlementText = strings.text
        }

        // 气泡（变化才刷新过期计时）
        for (key, text) in snap.bubble {
            if let hostSeat = Int(key) {
                let local = rot(hostSeat)
                if bubble[local] != text {
                    setBubble(seat: local, text: text)
                }
            }
        }

        // 语音（按序号去重，座位旋转后音色跟相对位置）
        for v in snap.voices.sorted(by: { $0.seq < $1.seq })
        where v.seq > guestLastVoiceSeq {
            guestLastVoiceSeq = v.seq
            SoundManager.shared.speak(seat: rot(v.seat), key: v.key)
        }

        // 出牌/不出事件：音效 + 特效
        if let ev = snap.event, ev.seq > guestLastEventSeq {
            guestLastEventSeq = ev.seq
            let local = rot(ev.seat)
            if ev.kind == "play" {
                let cs = cards(ev.cardIds)
                SoundManager.shared.playCardsSound()
                if let info = Rules.analyze(cs, level: roundLevel) {
                    if info.type == .bomb || info.type == .jokerBomb {
                        SoundManager.shared.bombSound()
                        SoundManager.shared.haptic()
                    }
                    showFx(info: info, cards: cs, seat: local)
                }
            } else {
                SoundManager.shared.passSound()
            }
        }

        // 剩 10 张警报（每座位每局一次，与单机一致）
        for local in 0..<4 {
            let count = hands[local].count
            if count <= 10 && count > 0 && phase == .playing
                && !guestAlarmSeats.contains(local)
                && snap.dealSeq == guestDealSeq {
                // 只在从 >10 降下来时响：用已记录集合防重复，
                // 首帧 27 张不会误触发
                if count == 10 {
                    guestAlarmSeats.insert(local)
                    SoundManager.shared.alarmSound()
                }
            }
        }

        // 本地倒计时显示（主机权威超时，客人只显示）
        if phase == .playing {
            turnSeq += 1
            armCountdown()
            if currentSeat == 0 && !trustee {
                checkNoBeat()
            } else {
                stopNoBeat()
            }
        } else {
            stopCountdown()
            stopNoBeat()
        }
    }

    /// 结算标题/正文按观看者座位生成（我方=观看者所在队）。
    private func settlementStrings(info: NetSettlement,
                                   viewerSeat: Int)
        -> (title: String, text: String) {
        let r = viewerSeat
        let rotatedNames = (0..<4).map { names[$0] }
        _ = rotatedNames
        let viewerTeam = viewerSeat % 2
        let win = info.winTeam == viewerTeam
        let rankNames = ["头游", "二游", "三游", "末游"]
        var rankLine = ""
        for (i, hostSeat) in info.finished.enumerated() {
            let local = (hostSeat - r + 4) % 4
            rankLine += "\(rankNames[i]) \(names[local])\(local % 2 == 0 ? "（我方）" : "（对方）")"
            if i < 3 { rankLine += " · " }
        }
        let mult = min(32, Int(pow(2.0, Double(info.bombCount))))
        let title: String
        var text: String
        if info.matchWin {
            title = "🏆 \(win ? "我方" : "对方") 赢下整场！"
            text = "打 A 成功，全场结束。点击下一局重新从打 2 开始。"
        } else {
            title = win ? "我方获胜" : "对方获胜"
            text = "\(win ? "我方" : "对方")头游，队友第 \(info.partnerRank) 名，升 \(info.up) 级。下一局打 \(rankText(info.roundLevelAfter))。"
        }
        text += " 本局倍数 ×\(mult)（炸弹 \(info.bombCount) 个）。\n" + rankLine
        if mode == .quick {
            let firstLocal = (info.finished.first.map {
                ($0 - r + 4) % 4
            } ?? 0)
            text = "快速一局结果：\(win ? "我方获胜" : "对方获胜") · 头游 \(names[firstLocal]) · \(win ? "我方" : "对方")升 \(info.up) 级。快速一局到此结束，点下面按钮回首页看结果。\n" + rankLine
        }
        return (title, text)
    }
}
