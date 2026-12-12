import Foundation
import AVFoundation
import UIKit

/// 声音管理：音效程序合成 WAV；BGM 为斗地主风格热闹版原创曲
/// （v2.0.7，144 BPM 唢呐锣鼓，Bundle 内 BGM.b64 文本 base64 mp3，
/// 后台解码后无缝循环，资源缺失时回退程序合成旋律）；
/// 人物语音从 Bundle 的 VoiceData.json 读取 base64 mp3 排队串行播放。
/// 所有资源缺失时静默降级，绝不崩溃。
final class SoundManager: NSObject {
    static let shared = SoundManager()
    var settings: AppSettings?

    private var sfxPlayers: [AVAudioPlayer] = []
    private var bgmPlayer: AVAudioPlayer?
    private var bgmWanted = false
    private var bgmLoading = false

    // 语音队列：串行播放，不互相打断
    private var voiceQueue: [(seat: Int, key: String)] = []
    private var voicePlayer: AVAudioPlayer?
    private var voiceData: [[String: (base64: String, ms: Int)]]?
    private var voiceDataLoaded = false

    private override init() {
        super.init()
        configureSession()
        // 切后台暂停 BGM、回前台按开关恢复，不在后台偷偷播放
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @objc private func appDidEnterBackground() {
        bgmPlayer?.pause()
    }

    @objc private func appWillEnterForeground() {
        if bgmWanted, bgmPlayer?.isPlaying != true {
            bgmPlayer?.play()
        }
    }

    private var sfxOn: Bool { settings?.sfx ?? true }
    private var vibOn: Bool { settings?.vib ?? true }

    private func configureSession() {
        // .ambient：不打断其他 App 的音频，静音键下自动静音
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    // MARK: - 对外音效

    func click() {
        guard sfxOn else { return }
        playTone(freqs: [(880, 0.05)], volume: 0.25, wave: .sine)
    }

    func error() {
        guard sfxOn else { return }
        playTone(freqs: [(220, 0.10), (185, 0.14)], volume: 0.30, wave: .squareSoft)
    }

    func playCardsSound() {
        guard sfxOn else { return }
        // 纸牌落桌：短促噪声摩擦 + 轻拍
        playNoise(duration: 0.12, volume: 0.35, lowpass: 0.35)
        playTone(freqs: [(520, 0.06)], volume: 0.15, wave: .sine)
    }

    func passSound() {
        guard sfxOn else { return }
        // 敲桌声：低频短促衰减
        playTone(freqs: [(120, 0.16)], volume: 0.55, wave: .knock)
    }

    func bombSound() {
        guard sfxOn else { return }
        // 低频轰鸣 + 噪声
        playTone(freqs: [(70, 0.55)], volume: 0.65, wave: .rumble)
        playNoise(duration: 0.5, volume: 0.45, lowpass: 0.08)
        haptic()
    }

    /// 同花顺：金色琶音上行，华丽不震屏（v2.0.15 牌型特效音）。
    func sflushSound() {
        guard sfxOn else { return }
        playTone(freqs: [(659.25, 0.10), (783.99, 0.10), (987.77, 0.10),
                         (1318.5, 0.28)],
                 volume: 0.30, wave: .sine)
        playNoise(duration: 0.35, volume: 0.10, lowpass: 0.6)
    }

    /// 顺子：清风上行五音，轻量。
    func straightSound() {
        guard sfxOn else { return }
        playTone(freqs: [(523.25, 0.07), (587.33, 0.07), (659.25, 0.07),
                         (783.99, 0.07), (880.0, 0.16)],
                 volume: 0.22, wave: .sine)
    }

    /// 钢板：金属铿锵（高频方波 + 敲击低音）。
    func steelSound() {
        guard sfxOn else { return }
        playTone(freqs: [(1567.98, 0.16), (1174.66, 0.22)],
                 volume: 0.26, wave: .squareSoft)
        playTone(freqs: [(140, 0.18)], volume: 0.40, wave: .knock)
    }

    /// 三连对：三声节奏点亮。
    func pairSeqSound() {
        guard sfxOn else { return }
        playTone(freqs: [(587.33, 0.10), (0, 0.05), (739.99, 0.10),
                         (0, 0.05), (880.0, 0.20)],
                 volume: 0.26, wave: .sine)
    }

    func winSound() {
        guard sfxOn else { return }
        playTone(freqs: [(523.25, 0.14), (659.25, 0.14), (783.99, 0.14), (1046.5, 0.30)],
                 volume: 0.32, wave: .sine)
    }

    func loseSound() {
        guard sfxOn else { return }
        playTone(freqs: [(392, 0.18), (329.63, 0.18), (261.63, 0.34)],
                 volume: 0.30, wave: .sine)
    }

    private var lastAlarmAt: Date = .distantPast

    /// 剩余 10 张警报提示音：连续 3 次嘀-嘀-嘀（间隔均匀），
    /// 全局节流防多位玩家同时触发叠音，音量克制不盖人物语音，
    /// 遵守音效开关。每位玩家每局只触发一次这组三连响（状态机保证）。
    func alarmSound() {
        guard sfxOn else { return }
        let now = Date()
        guard now.timeIntervalSince(lastAlarmAt) > 1.2 else { return }
        lastAlarmAt = now
        playTone(freqs: [(988, 0.10), (0, 0.07), (988, 0.10),
                         (0, 0.07), (988, 0.13)],
                 volume: 0.26, wave: .sine)
    }

    func dealTick() {
        guard sfxOn else { return }
        playNoise(duration: 0.05, volume: 0.22, lowpass: 0.5)
    }

    // 发牌专用音效：预合成缓存，快速连发时不反复生成 WAV。
    // 嗖（牌飞出）+ 啪（落桌轻响），音量克制，遵守音效开关。
    private var dealWhooshPlayers: [AVAudioPlayer] = []
    private var dealLandPlayers: [AVAudioPlayer] = []
    private var dealWhooshIndex = 0
    private var dealLandIndex = 0

    /// 启动时预热：预合成发牌音效并预建播放器池，发牌连发时
    /// 不在主线程反复新建 AVAudioPlayer/prepareToPlay（掉帧元凶之一）。
    func prepareDealSounds() {
        if dealWhooshPlayers.isEmpty {
            let data = Self.makeNoiseData(duration: 0.11, volume: 0.13,
                                          lowpass: 0.16)
            dealWhooshPlayers = (0..<3).compactMap { _ in
                let player = try? AVAudioPlayer(data: data)
                player?.prepareToPlay()
                return player
            }
        }
        if dealLandPlayers.isEmpty {
            let data = Self.makeNoiseData(duration: 0.045, volume: 0.12,
                                          lowpass: 0.55)
            dealLandPlayers = (0..<3).compactMap { _ in
                let player = try? AVAudioPlayer(data: data)
                player?.prepareToPlay()
                return player
            }
        }
    }

    func dealWhoosh() {
        guard sfxOn else { return }
        if dealWhooshPlayers.isEmpty { prepareDealSounds() }
        guard !dealWhooshPlayers.isEmpty else { return }
        let player = dealWhooshPlayers[dealWhooshIndex % dealWhooshPlayers.count]
        dealWhooshIndex += 1
        player.currentTime = 0
        player.play()
    }

    func dealLand() {
        guard sfxOn else { return }
        if dealLandPlayers.isEmpty { prepareDealSounds() }
        guard !dealLandPlayers.isEmpty else { return }
        let player = dealLandPlayers[dealLandIndex % dealLandPlayers.count]
        dealLandIndex += 1
        player.currentTime = 0
        player.play()
    }

    private static func makeNoiseData(duration: Double, volume: Double,
                                      lowpass: Double) -> Data {
        let sampleRate = 22050.0
        let len = Int(duration * sampleRate)
        var samples = [Double](repeating: 0, count: len)
        var last = 0.0
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for n in 0..<len {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            let white = Double(Int64(bitPattern: seed % 20001) - 10000) / 10000.0
            last += lowpass * (white - last)
            let t = Double(n) / sampleRate
            let env = min(1.0, t / 0.012) * exp(-3.2 * t / duration)
            samples[n] = last * env * 2.2
        }
        return wavData(samples: samples, sampleRate: Int(sampleRate),
                       volume: volume)
    }

    func haptic() {
        guard vibOn else { return }
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.prepare()
        gen.impactOccurred()
    }

    // MARK: - 人物语音（排队串行）

    func speak(seat: Int, key: String) {
        guard sfxOn else { return }
        voiceQueue.append((seat: seat, key: key))
        if voicePlayer == nil && !voiceDecoding {
            playNextVoice()
        }
    }

    private var voiceLoading = false
    private var voiceDecoding = false

    /// 启动时后台预加载语音数据（v2.0.11）：VoiceData.json 约
    /// 1.9MB，以前首句语音时在主线程同步读文件+解析 JSON，
    /// 正压在发牌结束/开打切换帧上造成 hitch。
    func preloadVoiceData() {
        guard !voiceDataLoaded, !voiceLoading else { return }
        voiceLoading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let parsed = Self.parseVoiceData()
            DispatchQueue.main.async {
                guard let self else { return }
                self.voiceLoading = false
                self.voiceDataLoaded = true
                self.voiceData = parsed
                // 预加载期间排队的语音现在开始播
                if self.voicePlayer == nil, !self.voiceDecoding, !self.voiceQueue.isEmpty {
                    self.playNextVoice()
                }
            }
        }
    }

    private static func parseVoiceData()
        -> [[String: (base64: String, ms: Int)]]? {
        guard let url = Bundle.main.url(forResource: "VoiceData", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let groups = raw as? [Any] else {
            return nil
        }
        var parsed: [[String: (base64: String, ms: Int)]] = []
        for group in groups {
            var dict: [String: (base64: String, ms: Int)] = [:]
            if let g = group as? [String: Any] {
                for (k, v) in g {
                    if let pair = v as? [Any], pair.count >= 1,
                       let b64 = pair[0] as? String {
                        let ms = pair.count >= 2 ? (pair[1] as? NSNumber)?.intValue ?? 0 : 0
                        dict[k] = (base64: b64, ms: ms)
                    }
                }
            }
            parsed.append(dict)
        }
        return parsed
    }

    private func loadVoiceData() {
        // 同步兜底（预加载未跑时）；正常路径走 preloadVoiceData
        voiceDataLoaded = true
        voiceData = Self.parseVoiceData()
    }

    private func playNextVoice() {
        guard !voiceQueue.isEmpty, !voiceDecoding else { return }
        if !voiceDataLoaded {
            if voiceLoading { return }  // 预加载完成回调会续播
            loadVoiceData()
        }
        let item = voiceQueue.removeFirst()
        guard sfxOn,
              let groups = voiceData,
              item.seat >= 0, item.seat < groups.count,
              let entry = groups[item.seat][item.key] else {
            // 缺失：跳过这一条，继续下一条
            playNextVoice()
            return
        }
        // base64 解码 + 建播放器放后台（v2.0.13）：以前在主线程
        // 同步做，正压在 AI 出牌切换帧上。voicePlayer 先占位防
        // 队列重入，解码完回主线程播放，台词顺序不变。
        voiceDecoding = true
        let base64 = entry.base64
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let player = Data(base64Encoded: base64).flatMap {
                try? AVAudioPlayer(data: $0)
            }
            player?.prepareToPlay()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.voiceDecoding = false
                guard let player = player else {
                    self.playNextVoice()
                    return
                }
                self.voicePlayer = player
                player.delegate = self
                player.volume = 1.0
                if !player.play() {
                    self.voicePlayer = nil
                    self.playNextVoice()
                }
            }
        }
    }

    // MARK: - BGM（斗地主风格热闹版，BGM.b64 后台解码无缝循环）

    func setBGM(_ on: Bool) {
        bgmWanted = on
        if on {
            if let player = bgmPlayer {
                if !player.isPlaying { player.play() }
            } else if !bgmLoading {
                // 解码 1.3MB mp3 放后台队列，不阻塞主线程、不增加掉帧
                bgmLoading = true
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let player = Self.makeBGMPlayer()
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.bgmLoading = false
                        self.bgmPlayer = player
                        // 解码期间用户可能已关音乐：按最新开关决定播不播
                        if self.bgmWanted, player?.isPlaying != true {
                            player?.play()
                        }
                    }
                }
            }
        } else {
            bgmPlayer?.pause()
        }
    }

    /// 优先 Bundle 内热闹版 BGM（BGM.b64 → mp3），缺失/解码失败
    /// 回退程序合成旋律。音量克制，不盖人物语音。
    private static func makeBGMPlayer() -> AVAudioPlayer? {
        var player: AVAudioPlayer?
        if let url = Bundle.main.url(forResource: "BGM", withExtension: "b64"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            let cleaned = text.filter { !$0.isWhitespace }
            if let mp3 = Data(base64Encoded: cleaned) {
                player = try? AVAudioPlayer(data: mp3)
            }
        }
        if player == nil {
            player = try? AVAudioPlayer(data: makeBGMData())
        }
        player?.numberOfLoops = -1
        player?.volume = 0.40
        player?.prepareToPlay()
        return player
    }

    /// 五声音阶轻快旋律 + 低音伴奏，约 16 秒循环，首尾淡入淡出防爆音。
    private static func makeBGMData() -> Data {
        let sampleRate = 22050.0
        // 宫调五声：C D E G A
        let melody: [Double] = [
            523.25, 587.33, 659.25, 783.99, 659.25, 587.33, 523.25, 587.33,
            659.25, 783.99, 880.00, 783.99, 659.25, 587.33, 659.25, 0,
            523.25, 587.33, 659.25, 783.99, 1046.50, 880.00, 783.99, 659.25,
            587.33, 659.25, 587.33, 523.25, 0, 0, 0, 0
        ]
        let bass: [Double] = [130.81, 196.00, 146.83, 196.00,
                              164.81, 196.00, 130.81, 196.00]
        let noteDur = 0.5
        let total = Double(melody.count) * noteDur
        let count = Int(total * sampleRate)
        var samples = [Double](repeating: 0, count: count)
        for (i, freq) in melody.enumerated() where freq > 0 {
            let start = Int(Double(i) * noteDur * sampleRate)
            let len = Int(noteDur * sampleRate)
            for n in 0..<len where start + n < count {
                let t = Double(n) / sampleRate
                let env = exp(-3.0 * t / noteDur) * min(1.0, t / 0.02)
                let v = sin(2 * Double.pi * freq * t) * 0.55
                    + sin(2 * Double.pi * freq * 2 * t) * 0.15
                samples[start + n] += v * env
            }
        }
        for (i, freq) in bass.enumerated() {
            let start = Int(Double(i) * noteDur * 4 * sampleRate)
            let len = Int(noteDur * 4 * sampleRate)
            for n in 0..<len where start + n < count {
                let t = Double(n) / sampleRate
                let env = exp(-1.2 * t / (noteDur * 4)) * min(1.0, t / 0.03)
                samples[start + n] += sin(2 * Double.pi * freq * t) * 0.35 * env
            }
        }
        // 首尾各 30ms 淡化，循环衔接平滑
        let fade = Int(0.03 * sampleRate)
        for n in 0..<fade where n < count {
            let k = Double(n) / Double(fade)
            samples[n] *= k
            samples[count - 1 - n] *= k
        }
        return wavData(samples: samples, sampleRate: Int(sampleRate), volume: 0.5)
    }

    // MARK: - 合成基础

    private enum Wave { case sine, squareSoft, knock, rumble }

    // 音效播放器池（v2.0.13）：以前每次出牌/点击都在主线程现合成
    // WAV + 新建 AVAudioPlayer + prepareToPlay，AI 出牌切换帧被
    // 堵出 83/104 的帧率波动。现在合成数据按参数缓存、播放器
    // 按音效种类预建轮换，出牌瞬间只做 play()。
    private var sfxDataCache: [String: Data] = [:]
    private var sfxPools: [String: [AVAudioPlayer]] = [:]
    private var sfxPoolIndex: [String: Int] = [:]

    private func playPooled(key: String, makeData: () -> Data) {
        if sfxPools[key] == nil {
            let data = sfxDataCache[key] ?? makeData()
            sfxDataCache[key] = data
            sfxPools[key] = (0..<3).compactMap { _ in
                let player = try? AVAudioPlayer(data: data)
                player?.prepareToPlay()
                return player
            }
        }
        guard let pool = sfxPools[key], !pool.isEmpty else { return }
        let idx = (sfxPoolIndex[key] ?? 0) % pool.count
        sfxPoolIndex[key] = idx + 1
        let player = pool[idx]
        player.currentTime = 0
        player.play()
    }

    private func playTone(freqs: [(Double, Double)], volume: Double, wave: Wave) {
        let key = "tone-\(freqs.map { "\($0.0)/\($0.1)" }.joined(separator: ","))-\(volume)-\(wave)"
        playPooled(key: key) {
            Self.makeToneData(freqs: freqs, volume: volume, wave: wave)
        }
    }

    private static func makeToneData(freqs: [(Double, Double)],
                                     volume: Double, wave: Wave) -> Data {
        let sampleRate = 22050.0
        var samples: [Double] = []
        for (freq, dur) in freqs {
            let len = Int(dur * sampleRate)
            for n in 0..<len {
                let t = Double(n) / sampleRate
                let attack = min(1.0, t / 0.008)
                let decay: Double
                switch wave {
                case .knock: decay = exp(-28.0 * t)
                case .rumble: decay = exp(-4.5 * t)
                default: decay = exp(-2.2 * t / dur)
                }
                let phase = 2 * Double.pi * freq * t
                let v: Double
                switch wave {
                case .sine, .knock:
                    v = sin(phase)
                case .squareSoft:
                    v = sin(phase) + 0.3 * sin(3 * phase)
                case .rumble:
                    let sweep = freq * (1.0 - 0.45 * t / dur)
                    v = sin(2 * Double.pi * sweep * t)
                        + 0.5 * sin(2 * Double.pi * sweep * 0.5 * t)
                }
                samples.append(v * attack * decay)
            }
        }
        return wavData(samples: samples, sampleRate: Int(sampleRate),
                       volume: volume)
    }

    private func playNoise(duration: Double, volume: Double, lowpass: Double) {
        let key = "noise-\(duration)-\(volume)-\(lowpass)"
        playPooled(key: key) {
            Self.makeNoiseData(duration: duration, volume: volume,
                               lowpass: lowpass)
        }
    }

    /// 16-bit PCM 单声道 WAV。
    private static func wavData(samples: [Double], sampleRate: Int,
                                volume: Double) -> Data {
        var data = Data()
        let byteCount = samples.count * 2
        func appendString(_ s: String) { data.append(s.data(using: .ascii)!) }
        func appendUInt32(_ v: UInt32) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ v: UInt16) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        appendString("RIFF")
        appendUInt32(UInt32(36 + byteCount))
        appendString("WAVE")
        appendString("fmt ")
        appendUInt32(16)
        appendUInt16(1)                       // PCM
        appendUInt16(1)                       // 单声道
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))  // byte rate
        appendUInt16(2)                       // block align
        appendUInt16(16)                      // bits
        appendString("data")
        appendUInt32(UInt32(byteCount))
        for s in samples {
            let clamped = max(-1.0, min(1.0, s * volume))
            appendUInt16(UInt16(bitPattern: Int16(clamped * 32767)))
        }
        return data
    }
}

extension SoundManager: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if player === voicePlayer {
            voicePlayer = nil
            playNextVoice()
        } else {
            sfxPlayers.removeAll { $0 === player }
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if player === voicePlayer {
            voicePlayer = nil
            playNextVoice()
        } else {
            sfxPlayers.removeAll { $0 === player }
        }
    }
}
