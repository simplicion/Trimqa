package com.workspace180.socialmanager.mediaengine

import android.graphics.Bitmap
import android.graphics.Color
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/**
 * Pure-Kotlin 48 kHz 16-bit Stereo PCM WAV synthesizer generating crisp studio UI SFX
 * (`pop`, `click`, `whoosh`, `snap`, `chime`) and royalty-free procedural music loops directly on-device
 * in milliseconds — zero network downloads and zero external copyright risk.
 */
object AudioSynth {
    private const val SAMPLE_RATE = 48000

    fun ensureBaseCanvasPng(cacheDir: File, width: Int, height: Int, colorInt: Int): String {
        val w = max(2, width)
        val h = max(2, height)
        val safeHex = "%08X".format(colorInt)
        val f = File(cacheDir, "canvas_2d_${w}x${h}_$safeHex.png")
        if (!f.isFile || f.length() == 0L) {
            f.parentFile?.mkdirs()
            val bmp = Bitmap.createBitmap(2, 2, Bitmap.Config.ARGB_8888)
            bmp.eraseColor(colorInt)
            FileOutputStream(f).use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bmp.recycle()
        }
        return f.absolutePath
    }

    fun synthesizeSfxPack(outDir: File): Map<String, String> {
        outDir.mkdirs()
        return mapOf(
            "pop" to writeMonoOrStereo(File(outDir, "sfx_pop.wav"), genPop()),
            "click" to writeMonoOrStereo(File(outDir, "sfx_click.wav"), genClick()),
            "whoosh" to writeMonoOrStereo(File(outDir, "sfx_whoosh.wav"), genWhoosh()),
            "snap" to writeMonoOrStereo(File(outDir, "sfx_snap.wav"), genSnap()),
            "chime" to writeMonoOrStereo(File(outDir, "sfx_chime.wav"), genChime()),
        )
    }

    fun synthesizeMusicLoop(outFile: File, mood: String = "lofi_rhodes", bpm: Int = 100, bars: Int = 4): String {
        val buf = genMusicSamples(mood, bpm, bars)
        return writeMonoOrStereo(outFile, buf)
    }

    fun genSfxSamples(type: String): FloatArray = when (type) {
        "click" -> genClick()
        "whoosh" -> genWhoosh()
        "snap" -> genSnap()
        "chime" -> genChime()
        else -> genPop()
    }

    fun genMusicSamples(mood: String = "lofi_rhodes", bpm: Int = 100, bars: Int = 4): FloatArray {
        val beatSec = 60.0 / bpm.coerceIn(70, 140)
        val totalSec = bars * 4.0 * beatSec
        val n = (totalSec * SAMPLE_RATE).roundToInt()
        val buf = FloatArray(n)
        val chords = when (mood) {
            "minimal_pulse" -> arrayOf(
                doubleArrayOf(130.81, 196.00, 233.08, 293.66),
                doubleArrayOf(116.54, 174.61, 207.65, 261.63),
                doubleArrayOf(98.00, 146.83, 174.61, 220.00),
                doubleArrayOf(110.00, 164.81, 196.00, 246.94),
            )
            "ambient_pulse" -> arrayOf(
                doubleArrayOf(146.83, 220.00, 261.63, 329.63),
                doubleArrayOf(130.81, 196.00, 246.94, 293.66),
                doubleArrayOf(110.00, 164.81, 196.00, 246.94),
                doubleArrayOf(130.81, 196.00, 246.94, 329.63),
            )
            else -> arrayOf( // lofi_rhodes
                doubleArrayOf(174.61, 220.00, 261.63, 329.63),
                doubleArrayOf(196.00, 246.94, 293.66, 329.63),
                doubleArrayOf(164.81, 196.00, 246.94, 293.66),
                doubleArrayOf(110.00, 164.81, 196.00, 261.63),
            )
        }
        val barSamples = ((4.0 * beatSec) * SAMPLE_RATE).roundToInt()
        val beatSamples = (beatSec * SAMPLE_RATE).roundToInt()
        for (i in 0 until n) {
            val t = i.toDouble() / SAMPLE_RATE
            val barIdx = (i / max(1, barSamples)) % chords.size
            val barLocalSec = (i % max(1, barSamples)).toDouble() / SAMPLE_RATE
            val chord = chords[barIdx]
            var s = 0.0
            val padEnv = min(1.0, barLocalSec / 0.04) * exp(-barLocalSec * 0.85)
            for (f in chord) {
                s += (sin(2.0 * PI * f * t) + 0.14 * sin(2.0 * PI * (f * 2.0) * t)) * 0.09
            }
            s *= padEnv
            // Sub root pulse + kick/rim groove
            val beatLocalSec = (i % max(1, beatSamples)).toDouble() / SAMPLE_RATE
            val beatIdx = (i / max(1, beatSamples)) % 4
            if (beatIdx == 0 || beatIdx == 2) {
                if (beatLocalSec < 0.14) {
                    val fKick = 115.0 * exp(-beatLocalSec * 22.0) + 46.0
                    s += sin(2.0 * PI * fKick * beatLocalSec) * exp(-beatLocalSec * 20.0) * 0.34
                }
            } else {
                if (beatLocalSec < 0.045) {
                    s += sin(2.0 * PI * 980.0 * beatLocalSec) * exp(-beatLocalSec * 75.0) * 0.12
                }
            }
            buf[i] = (s * 0.85).toFloat().coerceIn(-0.95f, 0.95f)
        }
        return buf
    }

    private fun genPop(): FloatArray {
        val n = (0.11 * SAMPLE_RATE).roundToInt()
        var phase = 0.0
        return FloatArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val f = 260.0 + (t / 0.11) * 560.0
            phase += 2.0 * PI * f / SAMPLE_RATE
            val env = min(1.0, t / 0.008) * exp(-t * 32.0)
            (sin(phase) * env * 0.72).toFloat()
        }
    }

    private fun genClick(): FloatArray {
        val n = (0.045 * SAMPLE_RATE).roundToInt()
        val rng = Random(42)
        return FloatArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val env = exp(-t * 95.0)
            val tone = sin(2.0 * PI * 1450.0 * t) * 0.6 + (rng.nextDouble() * 2.0 - 1.0) * 0.4
            (tone * env * 0.65).toFloat()
        }
    }

    private fun genWhoosh(): FloatArray {
        val n = (0.22 * SAMPLE_RATE).roundToInt()
        val rng = Random(7)
        var lp = 0.0
        return FloatArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val u = t / 0.22
            val env = sin(PI * u).pow(1.4)
            lp = lp * 0.88 + (rng.nextDouble() * 2.0 - 1.0) * 0.12
            val sub = sin(2.0 * PI * (95.0 - 40.0 * u) * t) * 0.25
            ((lp * 1.4 + sub) * env * 0.68).toFloat()
        }
    }

    private fun genSnap(): FloatArray {
        val n = (0.14 * SAMPLE_RATE).roundToInt()
        val rng = Random(99)
        return FloatArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val sub = sin(2.0 * PI * (150.0 * exp(-t * 25.0) + 52.0) * t) * exp(-t * 28.0) * 0.55
            val crisp = (rng.nextDouble() * 2.0 - 1.0) * exp(-t * 110.0) * 0.45
            (sub + crisp).toFloat()
        }
    }

    private fun genChime(): FloatArray {
        val n = (0.55 * SAMPLE_RATE).roundToInt()
        return FloatArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val n1 = sin(2.0 * PI * 523.25 * t) * exp(-t * 6.5) * 0.45
            val n2 = if (t >= 0.09) sin(2.0 * PI * 659.25 * (t - 0.09)) * exp(-(t - 0.09) * 5.8) * 0.45 else 0.0
            (n1 + n2).toFloat()
        }
    }

    fun encodeStereoWav(mono: FloatArray): ByteArray {
        val dataBytes = mono.size * 4 // 16-bit stereo = 4 bytes per frame
        val out = ByteArrayOutputStream(44 + dataBytes)
        fun writeIntLE(v: Int) {
            out.write(v and 0xFF); out.write((v shr 8) and 0xFF); out.write((v shr 16) and 0xFF); out.write((v shr 24) and 0xFF)
        }
        fun writeShortLE(v: Int) {
            out.write(v and 0xFF); out.write((v shr 8) and 0xFF)
        }
        out.write("RIFF".toByteArray())
        writeIntLE(36 + dataBytes)
        out.write("WAVEfmt ".toByteArray())
        writeIntLE(16)
        writeShortLE(1) // PCM
        writeShortLE(2) // Stereo
        writeIntLE(SAMPLE_RATE)
        writeIntLE(SAMPLE_RATE * 4)
        writeShortLE(4)
        writeShortLE(16)
        out.write("data".toByteArray())
        writeIntLE(dataBytes)
        for (sample in mono) {
            val s = (sample * 32767f).roundToInt().coerceIn(-32768, 32767)
            writeShortLE(s)
            writeShortLE(s)
        }
        return out.toByteArray()
    }

    private fun writeMonoOrStereo(file: File, mono: FloatArray): String {
        file.parentFile?.mkdirs()
        FileOutputStream(file).use { it.write(encodeStereoWav(mono)) }
        return file.absolutePath
    }
}
