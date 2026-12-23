package com.ox.ox

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.locks.LockSupport
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val TAG = "OxRadialAudio"
        private const val AUDIO_CHANNEL = "com.ox.ox/radial_audio"
        private const val CHUNK_FRAMES = 192
        private const val IDLE_TIMEOUT_MS = 2200L
    }

    private var nativeRate = 48000
    private var tickSamples = ShortArray(0)
    private var streamTrack: AudioTrack? = null

    private val feederRunning = AtomicBoolean(false)
    private val streamActive = AtomicBoolean(false)
    private val pendingTicks = AtomicInteger(0)

    @Volatile
    private var lastActivityMs = 0L
    private var feederThread: Thread? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        startFeederThread()

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AUDIO_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "warmUp" -> {
                    result.success(null)
                    wakeStream()
                }
                "playTick" -> {
                    result.success(null)
                    lastActivityMs = System.currentTimeMillis()
                    pendingTicks.incrementAndGet()
                    if (!streamActive.get()) {
                        wakeStream()
                    }
                }
                "coolDown" -> {
                    result.success(null)
                    streamActive.set(false)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun wakeStream() {
        lastActivityMs = System.currentTimeMillis()
        streamActive.set(true)
        feederThread?.let { LockSupport.unpark(it) }
    }

    private fun startFeederThread() {
        if (!feederRunning.compareAndSet(false, true)) return

        feederThread = Thread({
            try {
                android.os.Process.setThreadPriority(
                    android.os.Process.THREAD_PRIORITY_URGENT_AUDIO,
                )
            } catch (_: Throwable) {
            }

            initStreamTrack()
            val silence = ShortArray(CHUNK_FRAMES)
            val mixBuf = ShortArray(CHUNK_FRAMES)
            var tickPos = -1
            var tailChunks = 0

            while (feederRunning.get()) {
                if (!streamActive.get() &&
                    pendingTicks.get() == 0 &&
                    tickPos < 0 &&
                    tailChunks == 0
                ) {
                    val track = streamTrack
                    if (track != null && track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                        try {
                            track.pause()
                            track.flush()
                        } catch (_: Throwable) {
                        }
                    }
                    LockSupport.park()
                    continue
                }

                if (pendingTicks.get() == 0 &&
                    tickPos < 0 &&
                    tailChunks == 0 &&
                    System.currentTimeMillis() - lastActivityMs > IDLE_TIMEOUT_MS
                ) {
                    streamActive.set(false)
                    continue
                }

                val track = streamTrack ?: run {
                    streamActive.set(false)
                    pendingTicks.set(0)
                    continue
                }

                if (track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                    try {
                        track.play()
                    } catch (t: Throwable) {
                        Log.w(TAG, "AudioTrack.play() failed: ${t.message}")
                        streamActive.set(false)
                        pendingTicks.set(0)
                        continue
                    }
                }

                if (pendingTicks.getAndSet(0) > 0) {
                    tickPos = 0
                }

                val out = if (tickPos >= 0) {
                    val total = tickSamples.size
                    for (i in 0 until CHUNK_FRAMES) {
                        if (pendingTicks.getAndSet(0) > 0) {
                            tickPos = 0
                        }
                        if (tickPos in 0 until total) {
                            mixBuf[i] = tickSamples[tickPos]
                            tickPos++
                        } else {
                            mixBuf[i] = 0
                            tickPos = -1
                        }
                    }
                    if (tickPos < 0) {
                        tailChunks = 4
                    }
                    mixBuf
                } else {
                    if (tailChunks > 0) {
                        tailChunks--
                    }
                    silence
                }

                try {
                    track.write(out, 0, CHUNK_FRAMES, AudioTrack.WRITE_BLOCKING)
                } catch (t: Throwable) {
                    Log.w(TAG, "AudioTrack.write() failed: ${t.message}")
                    streamActive.set(false)
                    tickPos = -1
                }
            }

            try {
                streamTrack?.release()
            } catch (_: Throwable) {
            }
            streamTrack = null
        }, "OxRadialAudioThread").apply {
            isDaemon = true
            start()
        }
    }

    private fun initStreamTrack() {
        val reportedRate = AudioTrack.getNativeOutputSampleRate(AudioManager.STREAM_MUSIC)
        nativeRate = if (reportedRate >= 44100) reportedRate else 48000
        tickSamples = buildCrispTickPcm16(nativeRate)

        val minBuf = AudioTrack.getMinBufferSize(
            nativeRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val bufBytes = if (minBuf > 0) max(minBuf, CHUNK_FRAMES * 4 * 2) else CHUNK_FRAMES * 8 * 2

        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_GAME)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(nativeRate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()

        val track = buildTrack(attrs, format, bufBytes, lowLatency = true)
            ?: buildTrack(attrs, format, bufBytes, lowLatency = false)

        if (track != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                val cap = track.bufferCapacityInFrames
                val desired = min(cap, CHUNK_FRAMES * 3)
                if (desired > 0) {
                    track.setBufferSizeInFrames(desired)
                }
            } catch (_: Throwable) {
            }
        }

        streamTrack = track
    }

    private fun buildTrack(
        attrs: AudioAttributes,
        format: AudioFormat,
        bufBytes: Int,
        lowLatency: Boolean,
    ): AudioTrack? {
        return try {
            val builder = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(bufBytes)

            if (lowLatency && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            }

            val track = builder.build()
            if (track.state == AudioTrack.STATE_INITIALIZED) {
                track.setVolume(1.0f)
                track
            } else {
                track.release()
                null
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Stream track build failed: ${t.message}")
            null
        }
    }

    private fun buildCrispTickPcm16(sampleRate: Int): ShortArray {
        val numSamples = (sampleRate * 0.018).toInt()
        return ShortArray(numSamples) { i ->
            val t = i.toDouble() / sampleRate
            val attack = min(1.0, t / 0.00015)
            val snap = 0.58 * sin(2.0 * PI * 2400.0 * t) * exp(-t * 520.0)
            val body = 0.42 * sin(2.0 * PI * 980.0 * t) * exp(-t * 260.0)
            val transient = 0.28 * sin(2.0 * PI * 4200.0 * t) * exp(-t * 1300.0)
            val raw = (attack * (snap + body + transient) * 32000.0).toInt()
            raw.coerceIn(-32767, 32767).toShort()
        }
    }

    override fun onDestroy() {
        feederRunning.set(false)
        streamActive.set(false)
        feederThread?.let { LockSupport.unpark(it) }
        feederThread = null
        super.onDestroy()
    }
}
