package com.workspace180.socialmanager.mediaengine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.tanh

val SUPPORTED_AUDIO_FX = setOf("none", "radio", "telephone", "echo", "deep", "bright", "hall")

/**
 * Real-time DSP audio effect processor for main clips (`clip.audioFx`).
 * Zero external native libraries; deterministic per-sample state with flush/reset cleanup.
 */
class AudioFxProcessor(private val fx: String) : BaseAudioProcessor() {
    private var b0 = 1.0; private var b1 = 0.0; private var b2 = 0.0; private var a1 = 0.0; private var a2 = 0.0
    private var x1 = DoubleArray(0); private var x2 = DoubleArray(0); private var y1 = DoubleArray(0); private var y2 = DoubleArray(0)
    private var delayBuf = FloatArray(0)
    private var delayIdx = 0
    private var channels = 1
    private var sr = 48000

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT) {
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        }
        channels = inputAudioFormat.channelCount.coerceAtLeast(1)
        sr = inputAudioFormat.sampleRate.coerceAtLeast(8000)
        x1 = DoubleArray(channels); x2 = DoubleArray(channels); y1 = DoubleArray(channels); y2 = DoubleArray(channels)
        delayIdx = 0
        when (fx) {
            "radio" -> setBandPass(1150.0, 0.9)
            "telephone" -> setBandPass(1200.0, 1.8)
            "deep" -> setLowShelf(220.0, 8.5)
            "bright" -> setHighShelf(3200.0, 7.5)
            "echo" -> delayBuf = FloatArray((sr * 0.26).toInt() * channels)
            "hall" -> delayBuf = FloatArray((sr * 0.25).toInt() * channels)
            else -> { b0 = 1.0; b1 = 0.0; b2 = 0.0; a1 = 0.0; a2 = 0.0; delayBuf = FloatArray(0) }
        }
        return inputAudioFormat
    }

    private fun setBandPass(freq: Double, q: Double) {
        val w0 = 2.0 * PI * freq / sr
        val alpha = sin(w0) / (2.0 * q)
        val a0 = 1.0 + alpha
        b0 = alpha / a0; b1 = 0.0; b2 = -alpha / a0; a1 = (-2.0 * cos(w0)) / a0; a2 = (1.0 - alpha) / a0
    }

    private fun setLowShelf(freq: Double, gainDb: Double) {
        val a = Math.pow(10.0, gainDb / 40.0)
        val w0 = 2.0 * PI * freq / sr
        val cosw = cos(w0)
        val alpha = sin(w0) / 2.0 * Math.sqrt(2.0)
        val s2a = 2.0 * Math.sqrt(a) * alpha
        val a0 = (a + 1) + (a - 1) * cosw + s2a
        b0 = (a * ((a + 1) - (a - 1) * cosw + s2a)) / a0
        b1 = (2 * a * ((a - 1) - (a + 1) * cosw)) / a0
        b2 = (a * ((a + 1) - (a - 1) * cosw - s2a)) / a0
        a1 = (-2 * ((a - 1) + (a + 1) * cosw)) / a0
        a2 = ((a + 1) + (a - 1) * cosw - s2a) / a0
    }

    private fun setHighShelf(freq: Double, gainDb: Double) {
        val a = Math.pow(10.0, gainDb / 40.0)
        val w0 = 2.0 * PI * freq / sr
        val cosw = cos(w0)
        val alpha = sin(w0) / 2.0 * Math.sqrt(2.0)
        val s2a = 2.0 * Math.sqrt(a) * alpha
        val a0 = (a + 1) - (a - 1) * cosw + s2a
        b0 = (a * ((a + 1) + (a - 1) * cosw + s2a)) / a0
        b1 = (-2 * a * ((a - 1) + (a + 1) * cosw)) / a0
        b2 = (a * ((a + 1) + (a - 1) * cosw - s2a)) / a0
        a1 = (2 * ((a - 1) - (a + 1) * cosw)) / a0
        a2 = ((a + 1) - (a - 1) * cosw - s2a) / a0
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val fmt = inputAudioFormat
        val frames = remaining / fmt.bytesPerFrame
        val out = replaceOutputBuffer(remaining)
        val inp = inputBuffer.order(ByteOrder.nativeOrder())
        val is16 = fmt.encoding == C.ENCODING_PCM_16BIT
        val bufLen = delayBuf.size
        val taps = if (fx == "hall" && bufLen > 0) intArrayOf(
            ((sr * 0.067).toInt() * channels).coerceAtMost(bufLen - channels),
            ((sr * 0.113).toInt() * channels).coerceAtMost(bufLen - channels),
            ((sr * 0.179).toInt() * channels).coerceAtMost(bufLen - channels),
            ((sr * 0.241).toInt() * channels).coerceAtMost(bufLen - channels),
        ) else IntArray(0)

        for (f in 0 until frames) {
            for (ch in 0 until channels) {
                val raw = if (is16) inp.short / 32768.0 else inp.float.toDouble()
                var sample = raw
                when (fx) {
                    "radio", "telephone", "deep", "bright" -> {
                        val y = b0 * raw + b1 * x1[ch] + b2 * x2[ch] - a1 * y1[ch] - a2 * y2[ch]
                        x2[ch] = x1[ch]; x1[ch] = raw; y2[ch] = y1[ch]; y1[ch] = y
                        sample = if (fx == "radio") tanh(y * 1.9) * 0.92
                        else if (fx == "telephone") tanh(y * 2.2) * 0.85
                        else y
                    }
                    "echo" -> if (bufLen > 0) {
                        val idx = delayIdx + ch
                        val delayed = delayBuf[idx].toDouble()
                        sample = (raw + delayed * 0.42).coerceIn(-1.0, 1.0)
                        delayBuf[idx] = (raw + delayed * 0.36).coerceIn(-1.0, 1.0).toFloat()
                    }
                    "hall" -> if (bufLen > 0) {
                        val base = delayIdx + ch
                        var rev = 0.0
                        for (t in taps.indices) {
                            val tapIdx = (base - taps[t] + bufLen) % bufLen
                            rev += delayBuf[tapIdx] * (0.28 - t * 0.05)
                        }
                        sample = (raw * 0.78 + rev).coerceIn(-1.0, 1.0)
                        delayBuf[base] = (raw + rev * 0.42).coerceIn(-1.0, 1.0).toFloat()
                    }
                }
                val clamped = sample.coerceIn(-1.0, 1.0)
                if (is16) out.putShort((clamped * 32767.0).toInt().toShort())
                else out.putFloat(clamped.toFloat())
            }
            if (bufLen > 0) delayIdx = (delayIdx + channels) % bufLen
        }
        out.flip()
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        x1.fill(0.0); x2.fill(0.0); y1.fill(0.0); y2.fill(0.0)
        delayBuf.fill(0f); delayIdx = 0
    }

    override fun onReset() {
        x1 = DoubleArray(0); x2 = DoubleArray(0); y1 = DoubleArray(0); y2 = DoubleArray(0)
        delayBuf = FloatArray(0); delayIdx = 0
    }
}
