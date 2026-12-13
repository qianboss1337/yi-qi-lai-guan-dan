package com.qianboss1337.yiqilaiguandan

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Base64
import org.json.JSONArray
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.sin

/** 音效/语音/BGM，对照 iOS SoundManager：BGM 循环、424 条人物语音排队播、合成音效、震动。 */
object Sound {
    private var appCtx: Context? = null
    var bgmOn = true; var sfxOn = true; var vibOn = true
    private var bgmPlayer: MediaPlayer? = null
    private val exec = Executors.newSingleThreadExecutor()
    private var voiceData: List<Map<String, Pair<String, Int>>>? = null
    private val voiceQueue = ArrayDeque<Pair<Int, String>>()
    private var voicePlaying = false

    fun init(ctx: Context) {
        if (appCtx != null) return
        appCtx = ctx.applicationContext
        exec.execute {
            try {
                val text = appCtx!!.assets.open("VoiceData.json").bufferedReader().readText()
                val arr = JSONArray(text)
                voiceData = (0 until arr.length()).map { i ->
                    val obj = arr.getJSONObject(i); val m = mutableMapOf<String, Pair<String, Int>>()
                    for (k in obj.keys()) { val v = obj.getJSONArray(k); m[k] = v.getString(0) to v.optInt(1, 600) }
                    m
                }
            } catch (_: Exception) {}
        }
    }

    fun setBGM(on: Boolean) {
        bgmOn = on
        val ctx = appCtx ?: return
        if (on) {
            if (bgmPlayer == null) {
                try {
                    val afd = ctx.assets.openFd("BGM.mp3")
                    bgmPlayer = MediaPlayer().apply {
                        setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                        setDataSource(afd.fileDescriptor, afd.startOffset, afd.length); afd.close()
                        isLooping = true; setVolume(0.55f, 0.55f); prepare()
                    }
                } catch (_: Exception) {}
            }
            try { bgmPlayer?.start() } catch (_: Exception) {}
        } else try { bgmPlayer?.pause() } catch (_: Exception) {}
    }

    /** 切后台暂停 BGM（不改开关状态，回前台 setBGM(true) 恢复）。 */
    fun pauseBGM() {
        try { if (bgmPlayer?.isPlaying == true) bgmPlayer?.pause() } catch (_: Exception) {}
    }

    fun speak(seat: Int, key: String) {
        if (!sfxOn) return
        synchronized(voiceQueue) { voiceQueue.addLast(seat to key); if (voiceQueue.size > 24) voiceQueue.removeFirst() }
        pumpVoice()
    }

    private fun pumpVoice() {
        synchronized(voiceQueue) { if (voicePlaying || voiceQueue.isEmpty()) return; voicePlaying = true }
        exec.execute {
            while (true) {
                val item = synchronized(voiceQueue) { if (voiceQueue.isEmpty()) null else voiceQueue.removeFirst() } ?: break
                val entry = voiceData?.getOrNull(item.first)?.get(item.second) ?: continue
                try {
                    val bytes = Base64.decode(entry.first, Base64.DEFAULT)
                    val f = File(appCtx!!.cacheDir, "voice_${item.first}_${item.second}.mp3")
                    f.writeBytes(bytes)
                    val latch = java.util.concurrent.CountDownLatch(1)
                    val mp = MediaPlayer()
                    mp.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                    mp.setDataSource(f.absolutePath)
                    mp.setOnCompletionListener { latch.countDown() }
                    mp.setOnErrorListener { _, _, _ -> latch.countDown(); true }
                    mp.prepare(); mp.start()
                    latch.await((entry.second + 2500).toLong(), java.util.concurrent.TimeUnit.MILLISECONDS)
                    try { mp.release() } catch (_: Exception) {}
                } catch (_: Exception) {}
            }
            synchronized(voiceQueue) { voicePlaying = false }
        }
    }

    private fun tone(freq: Double, ms: Int, vol: Double = 0.5, slideTo: Double = freq, noise: Boolean = false) {
        if (!sfxOn) return
        exec.execute {
            try {
                val rate = 22050; val n = rate * ms / 1000
                val buf = ShortArray(n); val rnd = java.util.Random()
                for (i in 0 until n) {
                    val t = i.toDouble() / rate
                    val f = freq + (slideTo - freq) * i / n
                    val env = 1.0 - i.toDouble() / n
                    val v = if (noise) (rnd.nextDouble() * 2 - 1) else sin(2 * PI * f * t)
                    buf[i] = (v * env * vol * Short.MAX_VALUE).toInt().toShort()
                }
                val track = AudioTrack.Builder()
                    .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                    .setBufferSizeInBytes(buf.size * 2).setTransferMode(AudioTrack.MODE_STATIC).build()
                track.write(buf, 0, buf.size); track.play()
                Thread.sleep(ms.toLong() + 30); track.release()
            } catch (_: Exception) {}
        }
    }

    fun click() = tone(880.0, 45, 0.25)
    fun error() = tone(220.0, 160, 0.35, 160.0)
    fun playCards() = tone(520.0, 70, 0.3, 760.0)
    fun passKnock() { tone(180.0, 90, 0.55, 120.0, noise = true) }
    fun bomb() { tone(90.0, 420, 0.8, 40.0, noise = true); haptic(120) }
    fun sflush() { tone(660.0, 300, 0.4, 1320.0) }
    fun straight() = tone(520.0, 220, 0.35, 880.0)
    fun steel() = tone(340.0, 260, 0.4, 510.0)
    fun pairSeq() = tone(440.0, 240, 0.35, 700.0)
    fun dealWhoosh() = tone(900.0, 90, 0.12, 500.0, noise = true)
    fun dealLand() = tone(300.0, 50, 0.18, 200.0, noise = true)
    fun alarm() { repeat(3) { tone(1175.0, 140, 0.4) } }
    fun win() { tone(523.0, 160, 0.4); tone(659.0, 160, 0.4); tone(784.0, 320, 0.45) }
    fun lose() = tone(392.0, 420, 0.4, 262.0)

    fun haptic(ms: Long = 25) {
        if (!vibOn) return
        try {
            val v = appCtx?.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
            if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE))
            else @Suppress("DEPRECATION") v.vibrate(ms)
        } catch (_: Exception) {}
    }
}
