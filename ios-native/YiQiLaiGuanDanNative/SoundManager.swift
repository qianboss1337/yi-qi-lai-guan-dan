import Foundation
import AVFoundation
import UIKit

/// 声音管理：音效与 BGM 全部程序合成 WAV（不依赖外部文件），
/// 人物语音从 Bundle 的 VoiceData.json 读取 base64 mp3 排队串行播放。
/// 所有资源缺失时静默降级，绝不崩溃。
final class SoundManager: NSObject {
    static let shared = SoundManager()
    var settings: AppSettings?

    private var sfxPlayers: [AVAudioPlayer] = []
    private var bgmPlayer: AVAudioPlayer?
    private var bgmWanted = false

    // 语音队列：串行播放，不互相打断
    private var voiceQueue: [(seat: Int, key: String)] = []
    private var voicePlayer: AVAudioPlayer?
    private var voiceData: [[String: (base64: String, ms: Int)]]?
    private var voiceDataLoaded = false

    private override init() {
        super.init()
        configureSession()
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
        if voicePlayer == nil {
            playNextVoice()
        }
    }

    private func loadVoiceData() {
        voiceDataLoaded = true
        guard let url = Bundle.main.url(forResource: "VoiceData", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let groups = raw as? [Any] else {
            voiceData = nil
            return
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
        voiceData = parsed
    }

    private func playNextVoice() {
        guard !voiceQueue.isEmpty else { return }
        if !voiceDataLoaded { loadVoiceData() }
        let item = voiceQueue.removeFirst()
        guard sfxOn,
              let groups = voiceData,
              item.seat >= 0, item.seat < groups.count,
              let entry = groups[item.seat][item.key],
              let mp3 = Data(base64Encoded: entry.base64),
              let player = try? AVAudioPlayer(data: mp3) else {
            // 缺失/解码失败：跳过这一条，继续下一条
            playNextVoice()
            return
        }
        voicePlayer = player
        player.delegate = self
        player.volume = 1.0
        player.prepareToPlay()
        if !player.play() {
            voicePlayer = nil
            playNextVoice()
        }
    }

    // MARK: - BGM（程序合成轻量循环旋律）

    func setBGM(_ on: Bool) {
        bgmWanted = on
        if on {
            if bgmPlayer == nil {
                let data = Self.makeBGMData()
                bgmPlayer = try? AVAudioPlayer(data: data)
                bgmPlayer?.numberOfLoops = -1
                bgmPlayer?.volume = 0.35
                bgmPlayer?.prepareToPlay()
            }
            if bgmPlayer?.isPlaying != true {
                bgmPlayer?.play()
            }
        } else {
            bgmPlayer?.pause()
        }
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

    private func playTone(freqs: [(Double, Double)], volume: Double, wave: Wave) {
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
                    // 频率下扫的轰鸣
                    let sweep = freq * (1.0 - 0.45 * t / dur)
                    v = sin(2 * Double.pi * sweep * t)
                        + 0.5 * sin(2 * Double.pi * sweep * 0.5 * t)
                }
                samples.append(v * attack * decay)
            }
        }
        play(data: Self.wavData(samples: samples,
                                sampleRate: Int(sampleRate), volume: volume))
    }

    private func playNoise(duration: Double, volume: Double, lowpass: Double) {
        let sampleRate = 22050.0
        let len = Int(duration * sampleRate)
        var samples = [Double](repeating: 0, count: len)
        var last = 0.0
        var seed: UInt64 = 0x2545F4914F6CDD1D
        for n in 0..<len {
            // xorshift 伪随机，避免系统随机开销
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            let white = Double(Int64(bitPattern: seed % 20001) - 10000) / 10000.0
            last += lowpass * (white - last)
            let t = Double(n) / sampleRate
            let env = min(1.0, t / 0.01) * exp(-3.0 * t / duration)
            samples[n] = last * env * 2.2
        }
        play(data: Self.wavData(samples: samples,
                                sampleRate: Int(sampleRate), volume: volume))
    }

    private func play(data: Data) {
        guard let player = try? AVAudioPlayer(data: data) else { return }
        player.delegate = self
        sfxPlayers.append(player)
        player.prepareToPlay()
        player.play()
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
