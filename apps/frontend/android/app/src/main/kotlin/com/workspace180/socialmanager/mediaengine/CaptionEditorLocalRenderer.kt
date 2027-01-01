package com.workspace180.socialmanager.mediaengine

import android.content.Context
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.CanvasOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.RgbMatrix
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Pure on-device Kalakar-style Caption Editor exporter using AndroidX Media3 Transformer.
 * Runs 100% locally on device GPU + hardware H.264/AAC encoders with zero cloud upload or server render cost.
 */
@UnstableApi
object CaptionEditorLocalRenderer {

    internal data class WordSpan(
        val word: String,
        val startMs: Long,
        val endMs: Long,
    )

    internal data class CaptionSeg(
        val text: String,
        val startMs: Long,
        val endMs: Long,
        val words: List<WordSpan>,
    )

    internal data class SilenceWindow(val startMs: Long, val endMs: Long)

    private data class TextOverlaySpec(
        val text: String,
        val fontSize: Float,
        val color: Int,
        val bgColor: Int?,
        val x: Float,
        val y: Float,
        val startMs: Long,
        val endMs: Long,
    )

    private data class FaceSample(val tMs: Long, val x: Float, val y: Float, val w: Float, val h: Float)

    private data class StrokeSpec(val color: Int, val widthPx: Float)

    private data class WordBoxSpec(val color: Int, val paddingPx: Float, val radiusPx: Float)

    private data class WordStateSpec(
        val color: Int? = null,
        val scale: Float = 1f,
        val opacity: Float = 1f,
        val yOffsetPx: Float = 0f,
        val background: WordBoxSpec? = null,
    )

    private data class EasingSpec(
        val type: String = "cubic",
        val mode: String = "out",
        val overshoot: Double = 1.70158,
        val stiffness: Double = 300.0,
        val damping: Double = 18.0,
    )

    private data class StyleV2Spec(
        val fontFamily: String,
        val fontWeight: Int,
        val sizePx: Float,
        val textCase: String,
        val letterSpacingEm: Float,
        val lineHeight: Float,
        val fillColor: Int,
        val gradientTop: Int?,
        val gradientBottom: Int?,
        val strokes: List<StrokeSpec>,
        val shadowX: Float,
        val shadowY: Float,
        val shadowBlur: Float,
        val shadowColor: Int?,
        val glowRadius: Float,
        val glowColor: Int?,
        val glowStrength: Float,
        val bgMode: String,
        val bgColor: Int,
        val bgPaddingPx: Float,
        val bgRadiusPx: Float,
        val bgOpacity: Float,
        val resting: WordStateSpec,
        val active: WordStateSpec,
        val spoken: WordStateSpec,
        val emphasisColor: Int,
        val groupEnterType: String,
        val groupEnterMs: Long,
        val groupEnterEasing: EasingSpec,
        val groupExitType: String,
        val groupExitMs: Long,
        val wordEnterType: String,
        val wordEnterStaggerMs: Long,
        val wordEnterMs: Long,
        val activeWordType: String,
        val activeWordMs: Long,
        val activeWordEasing: EasingSpec,
        val motionIntensity: Float,
        val position: String,
        val posX: Float,
        val posY: Float,
        val maxWidthFraction: Float,
        val maxLines: Int,
        val align: String,
        val safeZone: String,
        val faceAvoid: Boolean,
        val underlineOverride: Boolean,
        val autoEmoji: Boolean,
        val keywordEmphasis: Boolean,
    )

    private val typefaceCache = ConcurrentHashMap<String, Typeface>()

    internal fun resolveFontAssetPath(family: String?, weight: Int): String? {
        val f = family?.lowercase(Locale.ROOT)?.trim()?.replace(Regex("\\s+"), " ") ?: return "fonts/Inter-800.ttf"
        return when (f) {
            "anton" -> "fonts/Anton-400.ttf"
            "archivo black", "archivoblack" -> "fonts/ArchivoBlack-400.ttf"
            "baloo 2", "baloo2", "baloo" -> if (weight >= 700) "fonts/Baloo2-800.ttf" else "fonts/Baloo2-600.ttf"
            "bebas neue", "bebasneue", "bebas" -> "fonts/BebasNeue-400.ttf"
            "courier prime", "courierprime", "courier", "monospace" -> "fonts/CourierPrime-700.ttf"
            "inter" -> when {
                weight <= 450 -> "fonts/Inter-400.ttf"
                weight <= 650 -> "fonts/Inter-600.ttf"
                else -> "fonts/Inter-800.ttf"
            }
            "montserrat" -> if (weight <= 750) "fonts/Montserrat-700.ttf" else "fonts/Montserrat-900.ttf"
            "noto sans", "notosans", "noto" -> if (weight <= 500) "fonts/NotoSans-400.ttf" else "fonts/NotoSans-700.ttf"
            "outfit" -> if (weight <= 650) "fonts/Outfit-600.ttf" else "fonts/Outfit-800.ttf"
            "playfair display", "playfairdisplay", "playfair", "serif" ->
                if (weight <= 650) "fonts/PlayfairDisplay-600.ttf" else "fonts/PlayfairDisplay-800.ttf"
            "poppins" -> if (weight <= 650) "fonts/Poppins-600.ttf" else "fonts/Poppins-800.ttf"
            "roboto" -> if (weight <= 500) "fonts/Roboto-400.ttf" else "fonts/Roboto-700.ttf"
            "space grotesk", "spacegrotesk" -> "fonts/SpaceGrotesk-700.ttf"
            "syne" -> if (weight <= 750) "fonts/Syne-700.ttf" else "fonts/Syne-800.ttf"
            else -> if (weight >= 700) "fonts/Inter-800.ttf" else "fonts/Inter-600.ttf"
        }
    }

    private fun loadTypeface(context: Context, family: String?, weight: Int): Typeface {
        val assetPath = resolveFontAssetPath(family, weight) ?: return Typeface.DEFAULT_BOLD
        return typefaceCache.getOrPut(assetPath) {
            runCatching { Typeface.createFromAsset(context.assets, assetPath) }.getOrElse {
                Typeface.create(Typeface.SANS_SERIF, if (weight >= 600) Typeface.BOLD else Typeface.NORMAL)
            }
        }
    }

    private fun containsDevanagari(s: String): Boolean {
        for (ch in s) {
            if (ch in '\u0900'..'\u097F') return true
        }
        return false
    }

    private fun parseColorSafe(raw: String?, fallback: Int): Int {
        if (raw.isNullOrBlank()) return fallback
        val h = raw.trim().removePrefix("#")
        val parsed = h.toLongOrNull(16) ?: return fallback
        return when (h.length) {
            6 -> (0xFF000000L or parsed).toInt()
            8 -> (((parsed and 0xFFL) shl 24) or (parsed ushr 8)).toInt() // #RRGGBBAA -> ARGB
            else -> fallback
        }
    }

    private fun withAlphaFactor(argb: Int, alpha: Float): Int {
        val clamped = alpha.coerceIn(0f, 1f)
        val baseA = (argb ushr 24) and 0xFF
        val outA = (baseA * clamped).roundToInt().coerceIn(0, 255)
        return (outA shl 24) or (argb and 0x00FFFFFF)
    }

    internal fun springValue(stiffness: Double, damping: Double, sec: Double): Double {
        val w0 = sqrt(stiffness)
        val zeta = damping / (2.0 * w0)
        return when {
            zeta < 1.0 -> {
                val wd = w0 * sqrt(1.0 - zeta * zeta)
                1.0 - exp(-zeta * w0 * sec) * (cos(wd * sec) + ((zeta * w0) / wd) * sin(wd * sec))
            }
            zeta == 1.0 -> 1.0 - exp(-w0 * sec) * (1.0 + w0 * sec)
            else -> {
                val r1 = -w0 * (zeta - sqrt(zeta * zeta - 1.0))
                val r2 = -w0 * (zeta + sqrt(zeta * zeta - 1.0))
                1.0 - (r2 * exp(r1 * sec) - r1 * exp(r2 * sec)) / (r2 - r1)
            }
        }
    }

    private fun easeAt(e: EasingSpec, elapsedMs: Double, durationMs: Double): Float {
        if (elapsedMs <= 0.0) return 0f
        if (durationMs <= 0.0 || elapsedMs >= durationMs) return 1f
        val t = elapsedMs / durationMs
        return when (e.type) {
            "linear" -> t
            "cubic" -> when (e.mode) {
                "in" -> t * t * t
                "inOut" -> if (t < 0.5) 4 * t * t * t else 1.0 - (-2 * t + 2).pow(3.0) / 2.0
                else -> 1.0 - (1.0 - t).pow(3.0)
            }
            "back" -> {
                val s = e.overshoot
                1.0 + (s + 1.0) * (t - 1.0).pow(3.0) + s * (t - 1.0).pow(2.0)
            }
            "spring" -> springValue(e.stiffness, e.damping, elapsedMs / 1000.0)
            else -> 1.0 - (1.0 - t).pow(3.0)
        }.toFloat()
    }

    private fun bareToken(w: String): String =
        w.lowercase(Locale.ROOT).replace(Regex("[^\\p{L}\\p{M}\\p{N}%$₹€£]"), "")

    private val fillerTokens = setOf(
        "um", "uh", "uhm", "umm", "ah", "ahh", "er", "erm", "hmm", "hmmm", "hm",
    )

    internal fun isFillerToken(word: String): Boolean {
        val bare = bareToken(word)
        return bare in fillerTokens
    }

    internal fun buildFillerCuts(words: List<WordSpan>): List<SilenceWindow> {
        if (words.isEmpty()) return emptyList()
        val cuts = ArrayList<SilenceWindow>()
        var prevBare = ""
        var prevEndMs = -1L
        for (w in words) {
            val dur = w.endMs - w.startMs
            val bare = bareToken(w.word)
            val isStutterDup = bare.isNotEmpty() && bare == prevBare && prevEndMs >= 0L &&
                (w.startMs - prevEndMs) <= 350L && dur in 80L..450L
            if ((isFillerToken(w.word) && dur in 140L..900L) || isStutterDup) {
                val cs = w.startMs + 20L
                val ce = w.endMs - 20L
                if (ce - cs >= 120L) cuts.add(SilenceWindow(cs, ce))
            }
            prevBare = bare
            prevEndMs = w.endMs
        }
        return mergeCutWindows(cuts)
    }

    internal fun mergeCutWindows(vararg lists: List<SilenceWindow>): List<SilenceWindow> {
        val all = ArrayList<SilenceWindow>()
        for (l in lists) all.addAll(l)
        if (all.isEmpty()) return emptyList()
        val sorted = all.filter { it.endMs > it.startMs }.sortedBy { it.startMs }
        val out = ArrayList<SilenceWindow>(sorted.size)
        for (cur in sorted) {
            val last = out.lastOrNull()
            if (last != null && cur.startMs <= last.endMs + 40L) {
                out[out.lastIndex] = SilenceWindow(last.startMs, max(last.endMs, cur.endMs))
            } else {
                out.add(cur)
            }
        }
        return out
    }

    internal fun remapTimestampMs(tMs: Long, cuts: List<SilenceWindow>): Long {
        if (cuts.isEmpty()) return tMs
        var removedBefore = 0L
        for (c in cuts) {
            if (c.endMs <= tMs) {
                removedBefore += (c.endMs - c.startMs)
            } else if (c.startMs < tMs && tMs < c.endMs) {
                removedBefore += (tMs - c.startMs)
                break
            } else {
                break
            }
        }
        return max(0L, tMs - removedBefore)
    }

    internal fun remapSegmentsForCuts(
        segs: List<CaptionSeg>,
        cuts: List<SilenceWindow>,
        stripFillers: Boolean = false,
    ): List<CaptionSeg> {
        if (cuts.isEmpty() && !stripFillers) return segs
        return segs.mapNotNull { s ->
            val keptWords = s.words.filter { w ->
                !(stripFillers && isFillerToken(w.word)) &&
                    !cuts.any { c -> w.startMs >= c.startMs - 25L && w.endMs <= c.endMs + 25L }
            }
            if (s.words.isNotEmpty() && keptWords.isEmpty()) return@mapNotNull null
            val ns = remapTimestampMs(keptWords.firstOrNull()?.startMs ?: s.startMs, cuts)
            val rawEnd = keptWords.lastOrNull()?.endMs ?: s.endMs
            val ne = max(ns + 140L, remapTimestampMs(rawEnd, cuts))
            val nw = keptWords.map { w ->
                val nws = remapTimestampMs(w.startMs, cuts)
                val nwe = max(nws + 140L, remapTimestampMs(w.endMs, cuts))
                WordSpan(w.word, nws, nwe)
            }
            CaptionSeg(
                text = if (nw.isNotEmpty()) nw.joinToString(" ") { it.word } else s.text,
                startMs = ns,
                endMs = ne,
                words = nw,
            )
        }
    }

    private val stopWords = setOf(
        "because", "should", "would", "could", "really", "actually", "basically", "literally",
        "something", "anything", "everything", "nothing", "people", "things", "through", "before",
        "between", "without", "around", "another", "always", "little", "having", "going", "doing",
        "being", "there", "their", "these", "those", "which", "where", "about", "after", "again",
        "other", "every",
    )

    private val moneyKeywords = setOf(
        "dollar", "dollars", "million", "millions", "billion", "billions", "crore", "crores",
        "lakh", "lakhs", "money", "profit", "profits", "revenue", "wealth", "salary",
        "investment", "invest", "billionaire", "millionaire", "paisa", "paise", "rupee",
        "rupees", "income", "earning", "earnings", "sales", "roas", "roi", "cash", "price",
        "fayda", "kamai", "dabbu",
    )

    private val warningKeywords = setOf(
        "danger", "dangerous", "warning", "mistake", "mistakes", "failure", "fail", "ruined",
        "illegal", "banned", "scam", "trap", "avoid", "stop", "never", "wrong", "loss",
        "galti", "nuksan", "khatra", "ban", "blocked",
    )

    private val emojiByKeyword = mapOf(
        "money" to "\uD83D\uDCB0", "cash" to "\uD83D\uDCB5", "profit" to "\uD83D\uDCC8",
        "profits" to "\uD83D\uDCC8", "revenue" to "\uD83D\uDCB0", "salary" to "\uD83D\uDCB5",
        "crore" to "\uD83D\uDCB0", "crores" to "\uD83D\uDCB0", "lakh" to "\uD83D\uDCB0",
        "lakhs" to "\uD83D\uDCB0", "million" to "\uD83D\uDE80", "billion" to "\uD83D\uDE80",
        "paisa" to "\uD83D\uDCB0", "paise" to "\uD83D\uDCB0", "kamai" to "\uD83D\uDCB0",
        "growth" to "\uD83D\uDCC8", "grow" to "\uD83D\uDCC8", "scale" to "\uD83D\uDE80",
        "viral" to "\uD83D\uDD25", "fire" to "\uD83D\uDD25", "insane" to "\uD83D\uDD25",
        "crazy" to "\uD83E\uDD2F", "mind" to "\uD83E\uDDE0", "brain" to "\uD83E\uDDE0",
        "secret" to "\uD83E\uDD2B", "hack" to "\u26A1", "fast" to "\u26A1",
        "speed" to "\u26A1", "quick" to "\u26A1", "power" to "\uD83D\uDCAA",
        "mistake" to "\u26A0\uFE0F", "mistakes" to "\u26A0\uFE0F", "warning" to "\u26A0\uFE0F",
        "danger" to "\uD83D\uDEA8", "galti" to "\u26A0\uFE0F", "stop" to "\uD83D\uDED1",
        "banned" to "\uD83D\uDEAB", "ban" to "\uD83D\uDEAB", "illegal" to "\uD83D\uDEAB",
        "scam" to "\uD83D\uDEA8", "loss" to "\uD83D\uDCC9", "nuksan" to "\uD83D\uDCC9",
        "idea" to "\uD83D\uDCA1", "tip" to "\uD83D\uDCA1", "tips" to "\uD83D\uDCA1",
        "trick" to "\u2728", "free" to "\uD83C\uDF81", "gift" to "\uD83C\uDF81",
        "win" to "\uD83C\uDFC6", "best" to "\uD83C\uDFC6", "goal" to "\uD83C\uDFAF",
        "focus" to "\uD83C\uDFAF", "love" to "\u2764\uFE0F", "heart" to "\u2764\uFE0F",
        "video" to "\uD83C\uDFAC", "reel" to "\uD83C\uDFAC", "ai" to "\uD83E\uDD16",
        "phone" to "\uD83D\uDCF1", "check" to "\u2705", "done" to "\u2705",
        "right" to "\u2705", "easy" to "\u2705", "founder" to "\uD83D\uDE80",
        "lock" to "\uD83D\uDD12", "trust" to "\uD83E\uDD1D", "khatra" to "\uD83D\uDEA8",
    )

    internal fun suggestEmojiForWord(word: String): String? = emojiByKeyword[bareToken(word)]

    internal fun hasEmoji(text: String): Boolean {
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            if (cp in 0x1F300..0x1FAFF || cp in 0x2600..0x27BF) return true
            i += Character.charCount(cp)
        }
        return false
    }

    internal fun detectKeywordEmphasis(words: List<String>, defaultHighlightArgb: Int): Pair<Int, Int>? {
        for (i in words.indices) {
            val raw = words[i]
            if (raw.any { it == '$' || it == '₹' || it == '€' || it == '£' } || bareToken(raw) in moneyKeywords) {
                return i to 0xFF22C55E.toInt()
            }
        }
        for (i in words.indices) {
            if (bareToken(words[i]) in warningKeywords) {
                return i to 0xFFEF4444.toInt()
            }
        }
        var bestIdx = -1
        var bestLen = 0
        for (i in words.indices) {
            val bare = bareToken(words[i])
            if (bare.length >= 4 && bare !in stopWords && bare.length > bestLen) {
                bestLen = bare.length
                bestIdx = i
            }
        }
        return if (bestIdx >= 0) bestIdx to defaultHighlightArgb else null
    }

    internal fun wrapBottomHeavyLines(
        words: List<WordSpan>,
        maxLines: Int,
        maxLineW: Float,
        spaceW: Float,
        measureWidth: (String) -> Float,
    ): Pair<List<List<WordSpan>>, Float> {
        if (words.isEmpty()) return emptyList<List<WordSpan>>() to 1f
        val lineLimit = maxLines.coerceIn(1, 2)
        val widths = FloatArray(words.size) { measureWidth(words[it].word) }
        val totalW = widths.sum() + max(0, words.size - 1) * spaceW
        if (lineLimit == 1 || words.size <= 1) {
            val scale = if (totalW > maxLineW && maxLineW > 0f) max(0.76f, maxLineW / totalW) else 1f
            return listOf(words) to scale
        }
        if (totalW <= maxLineW) return listOf(words) to 1f

        // Bottom-heavy 2-line split: top line slightly shorter than or equal to bottom line while fitting width.
        var bestSplit = words.size / 2
        var bestScore = Float.MAX_VALUE
        for (split in 1 until words.size) {
            val w1 = (0 until split).sumOf { widths[it].toDouble() }.toFloat() + (split - 1) * spaceW
            val w2 = (split until words.size).sumOf { widths[it].toDouble() }.toFloat() + (words.size - split - 1) * spaceW
            val overflow = max(0f, max(w1, w2) - maxLineW)
            val topHeavyPenalty = if (w1 > w2 + spaceW) 120f else 0f
            val imbalance = abs(w2 - w1)
            val score = overflow * 100f + topHeavyPenalty + imbalance
            if (score < bestScore) {
                bestScore = score
                bestSplit = split
            }
        }
        val l1 = words.subList(0, bestSplit)
        val l2 = words.subList(bestSplit, words.size)
        val w1 = (0 until bestSplit).sumOf { widths[it].toDouble() }.toFloat() + max(0, bestSplit - 1) * spaceW
        val w2 = (bestSplit until words.size).sumOf { widths[it].toDouble() }.toFloat() + max(0, words.size - bestSplit - 1) * spaceW
        val widest = max(w1, w2)
        val shrink = if (widest > maxLineW && maxLineW > 0f) max(0.76f, maxLineW / widest) else 1f
        return listOf(l1, l2) to shrink
    }

    internal fun avoidFacesY(
        cy: Float,
        blockH: Float,
        left: Float,
        right: Float,
        faceRects: List<FloatArray>,
        safeTop: Float,
        safeBottom: Float,
        h: Float,
    ): Float {
        if (faceRects.isEmpty()) return cy
        fun hits(top: Float, bottom: Float): Boolean = faceRects.any { f ->
            left < f[2] && f[0] < right && top < f[3] && f[1] < bottom
        }
        val halfH = blockH / 2f
        val hitFaces = faceRects.filter { f ->
            left < f[2] && f[0] < right && (cy - halfH) < f[3] && f[1] < (cy + halfH)
        }
        if (hitFaces.isEmpty()) return cy
        val faceTop = hitFaces.minOf { it[1] }
        val faceBottom = hitFaces.maxOf { it[3] }
        val margin = 0.02f * h
        val candidates = listOf(faceTop - margin - halfH, faceBottom + margin + halfH)
            .filter { c -> c - halfH >= safeTop - 0.5f && c + halfH <= safeBottom + 0.5f }
            .filter { c -> !hits(c - halfH, c + halfH) }
            .sortedBy { abs(it - cy) }
        return candidates.firstOrNull() ?: cy
    }

    internal fun safeZoneMargins1080x1920(profile: String): FloatArray {
        // [top, bottom, left, right] on 1080x1920 reference matching CaptionV2Math.kSafeZones
        return when (profile) {
            "tiktok" -> floatArrayOf(220f, 480f, 60f, 140f)
            "reels" -> floatArrayOf(270f, 670f, 65f, 120f)
            "shorts" -> floatArrayOf(240f, 600f, 60f, 140f)
            else -> floatArrayOf(0f, 0f, 0f, 0f)
        }
    }

    internal fun safeRect(profile: String, w: Float, h: Float): RectF {
        val m = safeZoneMargins1080x1920(profile)
        return RectF(m[2] * w / 1080f, m[0] * h / 1920f, w - m[3] * w / 1080f, h - m[1] * h / 1920f)
    }

    internal fun computeColorRgbMatrix(
        preset: String,
        exposure: Double,
        contrast: Double,
        saturation: Double,
        brightness: Double,
        clarity: Double,
        vibrance: Double,
        temperature: Double,
        tint: Double,
        shadows: Double,
        highlights: Double,
        whites: Double,
        blacks: Double,
        fade: Double,
        enhanceVideoQuality: Boolean = false,
    ): FloatArray {
        val lr = 0.2126f
        val lg = 0.7152f
        val lb = 0.0722f

        fun diag(r: Float, g: Float, b: Float, off: Float = 0f) = floatArrayOf(
            r, 0f, 0f, off,
            0f, g, 0f, off,
            0f, 0f, b, off,
        )

        fun satMat(s: Float) = floatArrayOf(
            (1 - s) * lr + s, (1 - s) * lg, (1 - s) * lb, 0f,
            (1 - s) * lr, (1 - s) * lg + s, (1 - s) * lb, 0f,
            (1 - s) * lr, (1 - s) * lg, (1 - s) * lb + s, 0f,
        )

        fun after(step: FloatArray, first: FloatArray): FloatArray {
            val res = FloatArray(12)
            for (r in 0..2) {
                for (c in 0..2) {
                    res[r * 4 + c] =
                        step[r * 4 + 0] * first[0 * 4 + c] +
                        step[r * 4 + 1] * first[1 * 4 + c] +
                        step[r * 4 + 2] * first[2 * 4 + c]
                }
                res[r * 4 + 3] =
                    step[r * 4 + 0] * first[0 * 4 + 3] +
                    step[r * 4 + 1] * first[1 * 4 + 3] +
                    step[r * 4 + 2] * first[2 * 4 + 3] +
                    step[r * 4 + 3]
            }
            return res
        }

        val mappedPreset = when (preset) {
            "moody_noir" -> "NOIR_BW"
            "punchy_pop" -> "VIVID"
            "crisp_tech" -> "CINEMATIC_TEAL_ORANGE"
            "warm_film" -> "VINTAGE_WARM"
            "clean_creator" -> "GLOW"
            else -> preset
        }

        var a = when (mappedPreset) {
            "NOIR_BW" -> satMat(0f)
            "VIVID" -> satMat(1.25f)
            "CINEMATIC_TEAL_ORANGE" -> diag(1.06f, 1.0f, 0.94f)
            "VINTAGE_WARM" -> diag(1.1f, 1.02f, 0.85f)
            "CYBER_NEON" -> diag(1.05f, 0.9f, 1.15f)
            "GLOW" -> diag(1f, 1f, 1f, 0.05f)
            else -> diag(1f, 1f, 1f)
        }

        val expF = exposure.toFloat()
        if (abs(expF) > 1e-4f) {
            val e = 2.0.pow(expF.toDouble()).toFloat()
            a = after(diag(e, e, e), a)
        }

        val enhanceContrast = if (enhanceVideoQuality) 1.06f else 1.0f
        val enhanceSat = if (enhanceVideoQuality) 1.08f else 1.0f
        val clarityBoost = clarity.toFloat() + if (enhanceVideoQuality) 0.14f else 0f

        val baseContrast = if (contrast <= 0.05) 1.0f else contrast.toFloat()
        val effContrast = (baseContrast * enhanceContrast * (1f + clarityBoost * 0.16f)).coerceIn(0.2f, 2.5f)
        if (abs(effContrast - 1f) > 1e-4f) {
            a = after(diag(effContrast, effContrast, effContrast, 0.5f * (1f - effContrast)), a)
        }

        val baseSat = if (saturation < -0.5) 1.0f else saturation.toFloat().coerceAtLeast(0f)
        val effSat = (baseSat * enhanceSat * (1f + vibrance.toFloat() * 0.25f)).coerceIn(0f, 2.5f)
        if (abs(effSat - 1f) > 1e-4f) {
            a = after(satMat(effSat), a)
        }

        val tempF = temperature.toFloat()
        val tintF = tint.toFloat()
        if (abs(tempF) > 1e-4f || abs(tintF) > 1e-4f) {
            a = after(
                diag(1f + 0.12f * tempF + 0.05f * tintF, 1f - 0.1f * tintF, 1f - 0.12f * tempF + 0.05f * tintF),
                a,
            )
        }

        val baseBright = if (brightness <= 0.05) 1.0f else brightness.toFloat()
        val tonalOffset = 0.5f * (baseBright - 1f) + 0.08f * shadows.toFloat() +
            0.08f * highlights.toFloat() + 0.07f * whites.toFloat() + 0.07f * blacks.toFloat()
        if (abs(tonalOffset) > 1e-4f) {
            a = after(diag(1f, 1f, 1f, tonalOffset), a)
        }

        val fadeF = fade.toFloat().coerceIn(0f, 1f)
        if (fadeF > 1e-4f) {
            val lift = 0.18f * fadeF
            val s = 1f - lift
            a = after(diag(s, s, s, lift), a)
        }

        return floatArrayOf(
            a[0], a[4], a[8], 0f,
            a[1], a[5], a[9], 0f,
            a[2], a[6], a[10], 0f,
            a[3], a[7], a[11], 1f,
        )
    }

    private fun buildColorRgbMatrix(spec: JSONObject, enhanceVideoQuality: Boolean): Pair<FloatArray, Float> {
        val gradeIr = spec.optJSONObject("colorGradeIr")
        val rawGrade = spec.optJSONObject("colorGrade")
        if (gradeIr != null) {
            val mat = computeColorRgbMatrix(
                preset = gradeIr.optString("preset", "none"),
                exposure = gradeIr.optDouble("exposure", 0.0),
                contrast = gradeIr.optDouble("contrast", 1.0),
                saturation = gradeIr.optDouble("saturation", 1.0),
                brightness = gradeIr.optDouble("brightness", 1.0),
                clarity = gradeIr.optDouble("clarity", 0.0),
                vibrance = gradeIr.optDouble("vibrance", 0.0),
                temperature = gradeIr.optDouble("temperature", 0.0),
                tint = gradeIr.optDouble("tint", 0.0),
                shadows = gradeIr.optDouble("shadows", 0.0),
                highlights = gradeIr.optDouble("highlights", 0.0),
                whites = gradeIr.optDouble("whites", 0.0),
                blacks = gradeIr.optDouble("blacks", 0.0),
                fade = gradeIr.optDouble("fade", 0.0),
                enhanceVideoQuality = enhanceVideoQuality,
            )
            return mat to gradeIr.optDouble("vignette", 0.0).toFloat().coerceIn(0f, 1f)
        }
        // Zero-centered sliders fallback from raw `colorGrade` (brightness/contrast/saturation are -1..+1 deltas)
        val g = rawGrade
        val rawContrast = g?.optDouble("contrast", 0.0) ?: 0.0
        val rawSat = g?.optDouble("saturation", 0.0) ?: 0.0
        val rawBright = g?.optDouble("brightness", 0.0) ?: 0.0
        val mat = computeColorRgbMatrix(
            preset = g?.optString("preset", "none") ?: "none",
            exposure = g?.optDouble("exposure", 0.0) ?: 0.0,
            contrast = if (abs(rawContrast) > 0.75) rawContrast else 1.0 + rawContrast,
            saturation = if (rawSat > 0.85) rawSat else (1.0 + rawSat).coerceAtLeast(0.0),
            brightness = if (abs(rawBright) > 0.75) rawBright else 1.0 + rawBright,
            clarity = g?.optDouble("clarity", 0.0) ?: 0.0,
            vibrance = g?.optDouble("vibrance", 0.0) ?: 0.0,
            temperature = g?.optDouble("temperature", 0.0) ?: 0.0,
            tint = g?.optDouble("tint", 0.0) ?: 0.0,
            shadows = g?.optDouble("shadows", 0.0) ?: 0.0,
            highlights = g?.optDouble("highlights", 0.0) ?: 0.0,
            whites = g?.optDouble("whites", 0.0) ?: 0.0,
            blacks = g?.optDouble("blacks", 0.0) ?: 0.0,
            fade = g?.optDouble("fade", 0.0) ?: 0.0,
            enhanceVideoQuality = enhanceVideoQuality,
        )
        val vig = (g?.optDouble("vignette", 0.0) ?: 0.0).toFloat().coerceIn(0f, 1f)
        return mat to vig
    }

    /**
     * Real-time PCM16 DSP processor applying high-pass rumble cleanup + noise gate (`cleanVoiceNoise`),
     * creator vocal EQ (`audioEqPreset`), and -14 LUFS loudness leveling (`levelVolume`).
     */
    private class VoiceMasterAudioProcessor(
        private val cleanVoiceNoise: Boolean,
        private val levelVolume: Boolean,
        private val eqPreset: String,
    ) : BaseAudioProcessor() {

        private var channels = 1
        private var sampleRate = 48000
        private var hpfAlpha = 0.99f
        private var lpAlpha = 0.05f
        private var presAlpha = 0.7f
        private var hpfPrevIn = FloatArray(0)
        private var hpfPrevOut = FloatArray(0)
        private var lpState = FloatArray(0)
        private var presPrevIn = FloatArray(0)
        private var presPrevOut = FloatArray(0)
        private var gateEnv = 0.0f
        private var agcRmsSq = 0.04f
        private var agcGain = 1.0f

        override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
            if (!cleanVoiceNoise && !levelVolume && eqPreset == "none") {
                return AudioProcessor.AudioFormat.NOT_SET
            }
            if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT || inputAudioFormat.channelCount <= 0 || inputAudioFormat.sampleRate <= 0) {
                throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
            }
            channels = inputAudioFormat.channelCount
            sampleRate = inputAudioFormat.sampleRate
            val rcHpf = 1.0 / (2.0 * PI * 85.0)
            val dt = 1.0 / sampleRate
            hpfAlpha = (rcHpf / (rcHpf + dt)).toFloat()
            val rcLp = 1.0 / (2.0 * PI * 280.0)
            lpAlpha = (dt / (rcLp + dt)).toFloat()
            val rcPres = 1.0 / (2.0 * PI * 2800.0)
            presAlpha = (rcPres / (rcPres + dt)).toFloat()
            hpfPrevIn = FloatArray(channels)
            hpfPrevOut = FloatArray(channels)
            lpState = FloatArray(channels)
            presPrevIn = FloatArray(channels)
            presPrevOut = FloatArray(channels)
            gateEnv = 0.0f
            agcRmsSq = 0.04f
            agcGain = 1.0f
            return inputAudioFormat
        }

        override fun queueInput(inputBuffer: ByteBuffer) {
            val remaining = inputBuffer.remaining()
            if (remaining == 0) return
            val inOrder = inputBuffer.order()
            val out = replaceOutputBuffer(remaining).order(inOrder)
            val inShorts = remaining / 2
            val frameCount = inShorts / channels
            val src = inputBuffer.asShortBuffer()

            val agcCoeff = (1.0 / (sampleRate * 0.25)).toFloat().coerceIn(1e-5f, 0.01f)
            val gateAttack = 0.015f
            val gateRelease = 0.0004f

            for (f in 0 until frameCount) {
                var monoSum = 0f
                val samples = FloatArray(channels)
                for (c in 0 until channels) {
                    var x = src.get() / 32768f
                    if (cleanVoiceNoise) {
                        val hp = hpfAlpha * (hpfPrevOut[c] + x - hpfPrevIn[c])
                        hpfPrevIn[c] = x
                        hpfPrevOut[c] = hp
                        x = hp
                    }
                    when (eqPreset) {
                        "podcast_voice", "crisp_creator", "broadcast" -> {
                            val hp = presAlpha * (presPrevOut[c] + x - presPrevIn[c])
                            presPrevIn[c] = x
                            presPrevOut[c] = hp
                            lpState[c] += lpAlpha * (x - lpState[c])
                            x = x + 0.35f * hp - 0.16f * lpState[c]
                        }
                        "warm_studio" -> {
                            lpState[c] += lpAlpha * (x - lpState[c])
                            val hp = presAlpha * (presPrevOut[c] + x - presPrevIn[c])
                            presPrevIn[c] = x
                            presPrevOut[c] = hp
                            x = x + 0.25f * lpState[c] + 0.14f * hp
                        }
                    }
                    samples[c] = x
                    monoSum += abs(x)
                }

                val monoAbs = monoSum / channels
                var gateGain = 1.0f
                if (cleanVoiceNoise) {
                    gateEnv += if (monoAbs > gateEnv) gateAttack * (monoAbs - gateEnv) else gateRelease * (monoAbs - gateEnv)
                    // Soft downward expander below ~ -42 dBFS (0.008 linear)
                    if (gateEnv < 0.008f) {
                        gateGain = 0.18f + 0.82f * (gateEnv / 0.008f)
                    }
                }

                var levelGain = 1.0f
                if (levelVolume) {
                    if (monoAbs > 0.004f) {
                        agcRmsSq += agcCoeff * (monoAbs * monoAbs - agcRmsSq)
                    }
                    val rms = sqrt(max(1e-6f, agcRmsSq))
                    val targetGain = (0.19f / rms).coerceIn(0.45f, 3.16f) // ~ -14 LUFS target, max +10 dB
                    agcGain += 0.002f * (targetGain - agcGain)
                    levelGain = agcGain
                }

                val totalGain = gateGain * levelGain
                for (c in 0 until channels) {
                    val y = tanh((samples[c] * totalGain * 1.02f).toDouble()).toFloat() * 0.89f // -1.0 dBFS limiter
                    val pcm = (y * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
                    out.putShort(pcm)
                }
            }
            inputBuffer.position(inputBuffer.position() + remaining)
            out.flip()
        }
    }

    private fun parseSegments(arr: JSONArray?): List<CaptionSeg> {
        if (arr == null) return emptyList()
        val out = ArrayList<CaptionSeg>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val text = o.optString("text", "").trim()
            val startMs = o.optLong("startMs", 0L)
            val endMs = max(startMs + 140L, o.optLong("endMs", startMs + 500L))
            val wArr = o.optJSONArray("words")
            val words = ArrayList<WordSpan>()
            if (wArr != null) {
                for (j in 0 until wArr.length()) {
                    val wo = wArr.optJSONObject(j) ?: continue
                    val wText = wo.optString("word", wo.optString("text", "")).trim()
                    if (wText.isEmpty()) continue
                    val ws = wo.optLong("startMs", startMs)
                    val we = max(ws + 140L, wo.optLong("endMs", ws + 200L))
                    words.add(WordSpan(wText, ws, we))
                }
            }
            if (text.isNotEmpty() || words.isNotEmpty()) {
                out.add(CaptionSeg(text.ifEmpty { words.joinToString(" ") { it.word } }, startMs, endMs, words))
            }
        }
        return out
    }

    private fun parseWords(arr: JSONArray?): List<WordSpan> {
        if (arr == null) return emptyList()
        val out = ArrayList<WordSpan>(arr.length())
        for (i in 0 until arr.length()) {
            val wo = arr.optJSONObject(i) ?: continue
            val w = wo.optString("word", wo.optString("text", "")).trim()
            if (w.isEmpty()) continue
            val s = wo.optLong("startMs", 0L)
            val e = max(s + 140L, wo.optLong("endMs", s + 200L))
            out.add(WordSpan(w, s, e))
        }
        return out
    }

    private fun parseWordState(obj: JSONObject?): WordStateSpec {
        if (obj == null) return WordStateSpec()
        val colorRaw = obj.optString("color", "")
        val bgObj = obj.optJSONObject("background")
        val box = if (bgObj != null && bgObj.has("color")) {
            WordBoxSpec(
                color = parseColorSafe(bgObj.optString("color"), Color.parseColor("#3B82F6")),
                paddingPx = bgObj.optDouble("paddingPx", 8.0).toFloat().coerceIn(0f, 40f),
                radiusPx = bgObj.optDouble("radiusPx", 10.0).toFloat().coerceIn(0f, 40f),
            )
        } else null
        return WordStateSpec(
            color = if (colorRaw.isBlank() || colorRaw == "null") null else parseColorSafe(colorRaw, Color.WHITE),
            scale = obj.optDouble("scale", 1.0).toFloat().coerceIn(0.2f, 3.0f),
            opacity = obj.optDouble("opacity", 1.0).toFloat().coerceIn(0f, 1f),
            yOffsetPx = obj.optDouble("yOffsetPx", 0.0).toFloat().coerceIn(-400f, 400f),
            background = box,
        )
    }

    private fun parseEasing(obj: JSONObject?, defaultType: String = "cubic"): EasingSpec {
        if (obj == null) return EasingSpec(type = defaultType)
        return EasingSpec(
            type = obj.optString("type", defaultType),
            mode = obj.optString("mode", "out"),
            overshoot = obj.optDouble("overshoot", 1.70158),
            stiffness = obj.optDouble("stiffness", 300.0).coerceIn(10.0, 2000.0),
            damping = obj.optDouble("damping", 18.0).coerceIn(1.0, 200.0),
        )
    }

    private fun parseStyleV2(spec: JSONObject, autoEmoji: Boolean, keywordEmphasis: Boolean): StyleV2Spec {
        val v2 = spec.optJSONObject("styleV2")
        val capStyle = spec.optJSONObject("resolvedStyle") ?: JSONObject()
        val overrides = spec.optJSONObject("captionOverrides") ?: JSONObject()
        val colorsObj = overrides.optJSONObject("colors") ?: JSONObject()

        val typo = v2?.optJSONObject("typography")
        val fontsObj = typo?.optJSONObject("fonts")
        val fontFamily = overrides.optString("fontFamily", "")
            .ifBlank { fontsObj?.optString("latin", "") ?: "" }
            .ifBlank { "Inter" }
        val fontWeight = overrides.optInt("fontWeight", typo?.optInt("weight", 800) ?: 800).coerceIn(100, 900)
        val sizePx = overrides.optDouble("sizePx", typo?.optDouble("sizePx", capStyle.optDouble("sizePx", 58.0)) ?: 58.0)
            .toFloat().coerceIn(24f, 130f)
        val textCase = overrides.optString("case", typo?.optString("case", capStyle.optString("case", "none")) ?: "none")
        val letterSpacingEm = overrides.optDouble("letterSpacingEm", typo?.optDouble("letterSpacingEm", 0.0) ?: 0.0)
            .toFloat().coerceIn(-0.08f, 0.35f)
        val lineHeight = overrides.optDouble("lineHeight", typo?.optDouble("lineHeight", 1.18) ?: 1.18)
            .toFloat().coerceIn(0.85f, 1.8f)

        val paintObj = v2?.optJSONObject("paint")
        val fillObj = paintObj?.optJSONObject("fill")
        val isGrad = fillObj?.optString("type") == "gradient"
        val overrideText = colorsObj.optString("text", "")
        val fillColor = if (overrideText.isNotBlank()) {
            parseColorSafe(overrideText, Color.WHITE)
        } else {
            parseColorSafe(fillObj?.optString("color")?.ifBlank { fillObj.optString("top") } ?: capStyle.optString("textColor", "#FFFFFF"), Color.WHITE)
        }
        val gradTop = if (isGrad) {
            if (overrideText.isNotBlank()) parseColorSafe(overrideText, fillColor)
            else parseColorSafe(fillObj?.optString("top"), Color.WHITE)
        } else null
        val gradBottom = if (isGrad) parseColorSafe(fillObj?.optString("bottom"), fillColor) else null

        val strokesList = ArrayList<StrokeSpec>()
        val strokeArr = paintObj?.optJSONArray("strokes")
        val overrideStrokeW = if (overrides.has("strokeWidthPx")) overrides.optDouble("strokeWidthPx", 0.0).toFloat() else null
        val overrideStrokeColor = colorsObj.optString("stroke", "").takeIf { it.isNotBlank() }
        if (strokeArr != null) {
            for (i in 0 until min(2, strokeArr.length())) {
                val so = strokeArr.optJSONObject(i) ?: continue
                val sw = if (i == 0 && overrideStrokeW != null) overrideStrokeW else so.optDouble("widthPx", 0.0).toFloat()
                if (sw > 0.05f) {
                    val sc = if (i == 0 && overrideStrokeColor != null) overrideStrokeColor else so.optString("color", "#09090B")
                    strokesList.add(StrokeSpec(parseColorSafe(sc, Color.BLACK), sw.coerceIn(0f, 20f)))
                }
            }
        } else {
            val fallbackSw = overrideStrokeW ?: capStyle.optDouble("strokeWidthPx", 0.0).toFloat()
            if (fallbackSw > 0.05f) {
                strokesList.add(
                    StrokeSpec(
                        parseColorSafe(overrideStrokeColor ?: capStyle.optString("strokeColor", "#09090B"), Color.BLACK),
                        fallbackSw.coerceIn(0f, 20f),
                    )
                )
            }
        }

        val shObj = paintObj?.optJSONObject("shadow")
        val glObj = paintObj?.optJSONObject("glow")
        val bgObj = paintObj?.optJSONObject("background")
        val rawBgMode = bgObj?.optString("mode")?.ifBlank { null }
            ?: capStyle.optString("backgroundMode", "none")
        val bgColor = parseColorSafe(
            colorsObj.optString("background").ifBlank { bgObj?.optString("color") ?: capStyle.optString("bgColor", "#09090B") },
            Color.parseColor("#09090B"),
        )
        val rawBgOp = if (rawBgMode == "none") 0f
        else (if (overrides.has("backgroundOpacity")) overrides.optDouble("backgroundOpacity", 0.8) else bgObj?.optDouble("opacity", capStyle.optDouble("bgOpacity", 0.85)) ?: 0.85).toFloat().coerceIn(0f, 1f)

        val wordsObj = v2?.optJSONObject("words")
        var activeState = parseWordState(wordsObj?.optJSONObject("active"))
        val overrideActive = colorsObj.optString("active", "").takeIf { it.isNotBlank() }
        if (overrideActive != null) {
            activeState = activeState.copy(color = parseColorSafe(overrideActive, Color.YELLOW))
        } else if (activeState.color == null && activeState.background == null && capStyle.has("activeColor")) {
            activeState = activeState.copy(color = parseColorSafe(capStyle.optString("activeColor"), Color.YELLOW))
        }

        val emphasisObj = v2?.optJSONObject("emphasis")?.optJSONObject("colors")
        val emphasisColor = parseColorSafe(
            colorsObj.optString("emphasis").ifBlank { emphasisObj?.optString("emphasis") ?: "#F7C204" },
            Color.parseColor("#F7C204"),
        )

        val motionObj = v2?.optJSONObject("motion")
        val geObj = motionObj?.optJSONObject("groupEnter")
        val gxObj = motionObj?.optJSONObject("groupExit")
        val weObj = motionObj?.optJSONObject("wordEnter")
        val awObj = motionObj?.optJSONObject("activeWord")

        val layoutObj = v2?.optJSONObject("layout")
        val posObj = overrides.optJSONObject("position")
        val posPreset = posObj?.optString("preset")
            ?.ifBlank { null }
            ?: layoutObj?.optString("position")?.ifBlank { null }
            ?: capStyle.optString("positionPreset", "lower-third").ifBlank { "lower-third" }
        val isCustomPos = posPreset == "custom"
        val posX = if (isCustomPos) {
            when {
                posObj != null && posObj.has("x") -> posObj.optDouble("x", 0.5).toFloat()
                layoutObj != null && layoutObj.has("x") -> layoutObj.optDouble("x", 0.5).toFloat()
                else -> 0.5f
            }
        } else {
            0.5f
        }
        val posY = if (isCustomPos) {
            when {
                posObj != null && posObj.has("y") -> posObj.optDouble("y", 0.68).toFloat()
                layoutObj != null && layoutObj.has("y") -> layoutObj.optDouble("y", 0.68).toFloat()
                else -> 0.68f
            }
        } else {
            when (posPreset) {
                "upper-third" -> 0.30f
                "center" -> 0.50f
                else -> 0.68f
            }
        }

        return StyleV2Spec(
            fontFamily = fontFamily,
            fontWeight = fontWeight,
            sizePx = sizePx,
            textCase = textCase,
            letterSpacingEm = letterSpacingEm,
            lineHeight = lineHeight,
            fillColor = fillColor,
            gradientTop = gradTop,
            gradientBottom = gradBottom,
            strokes = strokesList,
            shadowX = shObj?.optDouble("xPx", 0.0)?.toFloat() ?: 0f,
            shadowY = shObj?.optDouble("yPx", 0.0)?.toFloat() ?: 0f,
            shadowBlur = shObj?.optDouble("blurPx", 0.0)?.toFloat() ?: 0f,
            shadowColor = shObj?.let { parseColorSafe(it.optString("color"), Color.argb(170, 0, 0, 0)) },
            glowRadius = glObj?.optDouble("radiusPx", 0.0)?.toFloat() ?: 0f,
            glowColor = glObj?.let { parseColorSafe(it.optString("color"), Color.WHITE) },
            glowStrength = (glObj?.optDouble("strength", 1.0)?.toFloat() ?: 1f).coerceIn(0f, 1f),
            bgMode = rawBgMode,
            bgColor = bgColor,
            bgPaddingPx = (bgObj?.optDouble("paddingPx", 14.0)?.toFloat() ?: 14f).coerceIn(4f, 48f),
            bgRadiusPx = (bgObj?.optDouble("radiusPx", 16.0)?.toFloat() ?: 16f).coerceIn(0f, 48f),
            bgOpacity = rawBgOp,
            resting = parseWordState(wordsObj?.optJSONObject("resting")),
            active = activeState,
            spoken = parseWordState(wordsObj?.optJSONObject("spoken")),
            emphasisColor = emphasisColor,
            groupEnterType = geObj?.optString("type", "none") ?: "none",
            groupEnterMs = (geObj?.optLong("durationMs", 200L) ?: 200L).coerceIn(0L, 5000L),
            groupEnterEasing = parseEasing(geObj?.optJSONObject("easing"), "cubic"),
            groupExitType = gxObj?.optString("type", "none") ?: "none",
            groupExitMs = (gxObj?.optLong("durationMs", 180L) ?: 180L).coerceIn(0L, 5000L),
            wordEnterType = weObj?.optString("type", "none") ?: "none",
            wordEnterStaggerMs = (weObj?.optLong("staggerMs", 0L) ?: 0L).coerceIn(0L, 5000L),
            wordEnterMs = (weObj?.optLong("durationMs", 150L) ?: 150L).coerceIn(0L, 5000L),
            activeWordType = awObj?.optString("type", "scale-spring") ?: "scale-spring",
            activeWordMs = (awObj?.optLong("durationMs", 160L) ?: 160L).coerceIn(0L, 5000L),
            activeWordEasing = parseEasing(awObj?.optJSONObject("easing"), "spring"),
            motionIntensity = overrides.optDouble("motionIntensity", motionObj?.optDouble("intensity", 1.0) ?: 1.0).toFloat().coerceIn(0f, 1.5f),
            position = posPreset,
            posX = posX.coerceIn(0.05f, 0.95f),
            posY = posY.coerceIn(0.08f, 0.92f),
            maxWidthFraction = (layoutObj?.optDouble("maxWidthFraction", 0.86)?.toFloat() ?: 0.86f).coerceIn(0.3f, 0.95f),
            maxLines = (layoutObj?.optInt("maxLines", 2) ?: 2).coerceIn(1, 2),
            align = overrides.optString("alignment", layoutObj?.optString("align", "center") ?: "center"),
            safeZone = overrides.optString("safeZone", layoutObj?.optString("safeZone", "tiktok") ?: "tiktok"),
            faceAvoid = overrides.optBoolean("faceAvoid", layoutObj?.optBoolean("faceAvoid", true) ?: true),
            underlineOverride = spec.optBoolean("underline", overrides.optBoolean("underline", false)),
            autoEmoji = overrides.optBoolean("autoEmoji", autoEmoji),
            keywordEmphasis = overrides.optBoolean("keywordEmphasis", keywordEmphasis),
        )
    }

    private fun resolveAudioFile(context: Context, rawUrlOrPath: String?): File? {
        val raw = rawUrlOrPath?.trim() ?: return null
        if (raw.isEmpty() || raw == "null") return null
        if (raw.startsWith("file://")) {
            val f = File(Uri.parse(raw).path ?: return null)
            return if (f.exists() && f.length() > 0) f else null
        }
        if (!raw.startsWith("http://") && !raw.startsWith("https://")) {
            val f = File(raw)
            return if (f.exists() && f.length() > 0) f else null
        }
        return runCatching {
            val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray()).joinToString("") { "%02x".format(it) }.take(20)
            val ext = raw.substringBefore('?').substringAfterLast('.', "mp3").lowercase(Locale.ROOT).let {
                if (it in setOf("mp3", "m4a", "aac", "wav", "ogg")) it else "mp3"
            }
            val cacheDir = File(context.cacheDir, "trimqa_audio_cache").apply { mkdirs() }
            val cached = File(cacheDir, "$digest.$ext")
            if (cached.exists() && cached.length() > 256) return@runCatching cached
            val tmp = File(cacheDir, "$digest.tmp")
            val conn = (URL(raw).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 30_000
                instanceFollowRedirects = true
            }
            conn.inputStream.use { inp -> tmp.outputStream().use { out -> inp.copyTo(out) } }
            if (tmp.length() > 256) {
                tmp.renameTo(cached)
                cached
            } else {
                tmp.delete()
                null
            }
        }.getOrNull()
    }

    private fun gainProcessorForDb(gainDb: Double): ChannelMixingAudioProcessor {
        val gain = if (gainDb <= -59.0) 0f else 10.0.pow(gainDb.coerceIn(-40.0, 12.0) / 20.0).toFloat()
        return ChannelMixingAudioProcessor().apply {
            for (ch in 1..8) {
                val m = FloatArray(ch * ch)
                for (i in 0 until ch) m[i * ch + i] = gain
                putChannelMixingMatrix(ChannelMixingMatrix(ch, ch, m))
            }
        }
    }

    fun export(
        context: Context,
        specJson: String,
        destPath: String,
        onProgress: (Double) -> Unit,
        onDone: (Result<Map<String, Any>>) -> Unit,
    ) {
        val spec = JSONObject(specJson)
        val clipsArr = spec.optJSONArray("clips") ?: throw MediaEngineError("INVALID_ARGS", "clips required")
        if (clipsArr.length() == 0) throw MediaEngineError("INVALID_ARGS", "Attach at least one video clip")

        val exportMode = spec.optString("exportMode", "video")
        val upscaleQuality = spec.optString("upscaleQuality", "hd_1080")
        val targetW = if (upscaleQuality == "uhd_2k") 1440 else 1080
        val targetH = if (upscaleQuality == "uhd_2k") 2560 else 1920
        val targetBitrate = if (upscaleQuality == "uhd_2k") 16_000_000 else 8_000_000

        val auto = spec.optJSONObject("auto")
        val autoCaptions = auto?.optBoolean("autoCaptions", true) ?: spec.optBoolean("autoCaptions", true)
        val autoCutSilences = auto?.optBoolean("autoCutSilences", false) ?: spec.optBoolean("autoCutSilences", false)
        val autoCutFillers = auto?.optBoolean("autoCutFillers", false) ?: spec.optBoolean("autoCutFillers", false)
        val cleanVoiceNoise = auto?.optBoolean("cleanVoiceNoise", false) ?: false
        val levelVolume = auto?.optBoolean("levelVolume", true) ?: true
        val enhanceVideoQuality = auto?.optBoolean("enhanceVideoQuality", false) ?: false
        val autoReframe = auto?.optBoolean("autoReframe", false) ?: false
        val autoEmoji = auto?.optBoolean("autoEmoji", true) ?: true
        val keywordEmphasis = auto?.optBoolean("keywordEmphasis", true) ?: true

        val stStyle = parseStyleV2(spec, autoEmoji = autoEmoji, keywordEmphasis = keywordEmphasis)
        val (colorMatrix, vignetteAmt) = buildColorRgbMatrix(spec, enhanceVideoQuality)
        val globalRgbEffect = RgbMatrix { _, _ -> colorMatrix }

        val muted = spec.optBoolean("muted", spec.optJSONObject("audio")?.optBoolean("muted", false) ?: false)
        val masterVolDb = if (muted) -60.0 else spec.optDouble("masterVolumeDb", 0.0)
        val eqPreset = spec.optString("audioEqPreset", "none")

        val rawWords = parseWords(spec.optJSONArray("captionWords"))
        val rawSegments = parseSegments(spec.optJSONArray("captionSegments"))
        val rawSecondary = parseSegments(spec.optJSONArray("secondaryCaptionSegments"))
        val providedSilencesArr = spec.optJSONArray("silences")

        val facesArr = spec.optJSONArray("faces")
        val faceSamples = ArrayList<FaceSample>()
        if (facesArr != null) {
            for (i in 0 until facesArr.length()) {
                val fo = facesArr.optJSONObject(i) ?: continue
                faceSamples.add(
                    FaceSample(
                        tMs = fo.optLong("tMs", 0L),
                        x = fo.optDouble("x", 0.0).toFloat(),
                        y = fo.optDouble("y", 0.0).toFloat(),
                        w = fo.optDouble("w", 0.0).toFloat(),
                        h = fo.optDouble("h", 0.0).toFloat(),
                    )
                )
            }
        }

        val textOverlaysArr = spec.optJSONArray("textOverlays")
        val textOverlays = ArrayList<TextOverlaySpec>()
        if (textOverlaysArr != null) {
            for (i in 0 until textOverlaysArr.length()) {
                val to = textOverlaysArr.optJSONObject(i) ?: continue
                val txt = to.optString("text", "").trim()
                if (txt.isEmpty()) continue
                val bgRaw = to.optString("bgColor", "")
                textOverlays.add(
                    TextOverlaySpec(
                        text = txt,
                        fontSize = to.optDouble("fontSize", 48.0).toFloat().coerceIn(18f, 120f),
                        color = parseColorSafe(to.optString("color", "#FFFFFF"), Color.WHITE),
                        bgColor = if (bgRaw.isBlank() || bgRaw == "null") null else parseColorSafe(bgRaw, Color.BLACK),
                        x = to.optDouble("x", 0.5).toFloat().coerceIn(0.05f, 0.95f),
                        y = to.optDouble("y", 0.22).toFloat().coerceIn(0.08f, 0.92f),
                        startMs = to.optLong("startMs", 0L),
                        endMs = to.optLong("endMs", 600_000L),
                    )
                )
            }
        }

        // BGM & SFX (supporting both top-level toRequestPayload() schema and nested `audio`)
        val audioSpec = spec.optJSONObject("audio")
        val bgmObj = spec.optJSONObject("bgm")
        val bgmSource = bgmObj?.optString("localPath", "")?.takeIf { it.isNotBlank() && it != "null" }
            ?: bgmObj?.optString("url", "")?.takeIf { it.isNotBlank() && it != "null" }
            ?: audioSpec?.optString("bgmUrl", "")?.takeIf { it.isNotBlank() && it != "null" }
        val bgmVolDb = bgmObj?.optDouble("volumeDb", -18.0) ?: audioSpec?.optDouble("bgmVolumeDb", -18.0) ?: -18.0
        val duckBehindSpeech = spec.optBoolean("autoDuck", audioSpec?.optBoolean("bgmDuckBehindSpeech", true) ?: true)
        val effectiveBgmDb = if (muted) -60.0 else if (duckBehindSpeech) bgmVolDb - 5.0 else bgmVolDb
        val sfxArr = spec.optJSONArray("sfx") ?: audioSpec?.optJSONArray("sfx")

        val mainHandler = Handler(Looper.getMainLooper())
        val outFile = File(destPath)

        // Pre-resolve clips, native silence detection (if needed), filler cuts, and remote BGM/SFX off main thread.
        Thread {
            try {
                data class ResolvedClip(
                    val safePath: String,
                    val trimStart: Long,
                    val trimEnd: Long,
                    val timelineStartMs: Long,
                    val speed: Float,
                    val flipH: Boolean,
                    val cropMode: String,
                    val volumeDb: Double,
                )

                val resolvedClips = ArrayList<ResolvedClip>(clipsArr.length())
                val timelineSilenceCuts = ArrayList<SilenceWindow>()
                var timelineCursor = 0L

                val providedSilences = ArrayList<SilenceWindow>()
                if (providedSilencesArr != null) {
                    for (j in 0 until providedSilencesArr.length()) {
                        val so = providedSilencesArr.optJSONObject(j) ?: continue
                        val s = so.optLong("startMs", 0L)
                        val e = so.optLong("endMs", 0L)
                        if (e - s >= 420L) providedSilences.add(SilenceWindow(s, e))
                    }
                }

                for (i in 0 until clipsArr.length()) {
                    val c = clipsArr.optJSONObject(i) ?: continue
                    val localPath = c.optString("localPath", "")
                    MediaTools.requireFile(localPath)
                    val safePath = MediaTools.ensureSeekable(localPath)
                    val info = MediaTools.getVideoInfo(safePath)
                    val fileDur = ((info["durationMs"] as? Number)?.toLong() ?: 15_000L).coerceAtLeast(500L)
                    val slipMs = c.optLong("slipMs", 0L)
                    val trimStart = (c.optLong("trimStartMs", 0L) + slipMs).coerceIn(0L, max(0L, fileDur - 400L))
                    val rawEnd = c.optLong("trimEndMs", 0L)
                    val trimEnd = if (rawEnd > trimStart) min(fileDur, rawEnd) else fileDur
                    val speed = c.optDouble("speed", 1.0).toFloat().coerceIn(0.25f, 4.0f)
                    val flipH = c.optBoolean("flipH", false)
                    val rawCrop = c.optString("cropMode", "fit")
                    val cropMode = if (autoReframe) "fill" else rawCrop
                    val volDb = c.optDouble("volumeDb", 0.0)

                    if (autoCutSilences) {
                        if (clipsArr.length() == 1 && providedSilences.isNotEmpty()) {
                            for (ps in providedSilences) {
                                val cs = max(0L, (ps.startMs / speed).roundToLong())
                                val ce = min(max(400L, ((trimEnd - trimStart) / speed).roundToLong()), (ps.endMs / speed).roundToLong())
                                if (ce - cs >= 420L) {
                                    timelineSilenceCuts.add(SilenceWindow(timelineCursor + cs, timelineCursor + ce))
                                }
                            }
                        } else {
                            val detected = runCatching { MediaTools.detectSilences(safePath, 420L, -36.0) }.getOrDefault(emptyList())
                            for (ds in detected) {
                                val s = (ds["startMs"] ?: 0L).coerceAtLeast(trimStart)
                                val e = (ds["endMs"] ?: 0L).coerceAtMost(trimEnd)
                                val mappedDur = ((e - s) / speed).roundToLong()
                                if (mappedDur >= 420L) {
                                    timelineSilenceCuts.add(
                                        SilenceWindow(
                                            timelineCursor + ((s - trimStart) / speed).roundToLong(),
                                            timelineCursor + ((e - trimStart) / speed).roundToLong(),
                                        )
                                    )
                                }
                            }
                        }
                    }

                    resolvedClips.add(
                        ResolvedClip(
                            safePath = safePath,
                            trimStart = trimStart,
                            trimEnd = trimEnd,
                            timelineStartMs = timelineCursor,
                            speed = speed,
                            flipH = flipH,
                            cropMode = cropMode,
                            volumeDb = volDb,
                        )
                    )
                    timelineCursor += max(400L, ((trimEnd - trimStart) / speed).roundToLong())
                }

                val wordPool = if (rawWords.isNotEmpty()) rawWords else rawSegments.flatMap { it.words }
                val fillerCuts = if (autoCutFillers) buildFillerCuts(wordPool) else emptyList()
                val allCuts = mergeCutWindows(timelineSilenceCuts, fillerCuts)

                val segments = remapSegmentsForCuts(rawSegments, allCuts, stripFillers = autoCutFillers)
                val secondarySegments = remapSegmentsForCuts(rawSecondary, allCuts, stripFillers = false)

                val bgmFile = resolveAudioFile(context, bgmSource)
                val sfxPrepared = ArrayList<Pair<File, Pair<Long, Double>>>()
                if (sfxArr != null && sfxArr.length() > 0 && !muted) {
                    val sfxEvents = (0 until sfxArr.length())
                        .mapNotNull { sfxArr.optJSONObject(it) }
                        .sortedBy { it.optLong("atMs", 0L) }
                    for (se in sfxEvents) {
                        val sPath = se.optString("localPath", "").ifBlank { se.optString("url", "") }
                        val sFile = resolveAudioFile(context, sPath) ?: continue
                        val atMs = remapTimestampMs(max(0L, se.optLong("atMs", 0L)), allCuts)
                        val volDb = se.optDouble("volumeDb", -6.0)
                        sfxPrepared.add(sFile to (atMs to volDb))
                    }
                }

                fun buildOverlay(outW: Int, outH: Int): CanvasOverlay = object : CanvasOverlay(true) {
                    private val primaryTypeface = loadTypeface(context, stStyle.fontFamily, stStyle.fontWeight)
                    private val devanagariTypeface = loadTypeface(context, "Baloo 2", stStyle.fontWeight)
                    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        typeface = primaryTypeface
                        textAlign = Paint.Align.LEFT
                    }
                    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        typeface = primaryTypeface
                        style = Paint.Style.STROKE
                        strokeJoin = Paint.Join.ROUND
                        strokeCap = Paint.Cap.ROUND
                        textAlign = Paint.Align.LEFT
                    }
                    private val glowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        typeface = primaryTypeface
                        textAlign = Paint.Align.LEFT
                    }
                    private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
                    private val rimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
                    private val underlinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
                    private val subPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        typeface = loadTypeface(context, "Inter", 700)
                        color = Color.WHITE
                        setShadowLayer(6f, 0f, 2f, Color.argb(200, 0, 0, 0))
                    }
                    private var cachedVigW = -1f
                    private var cachedVigH = -1f
                    private val vigPaint = Paint(Paint.ANTI_ALIAS_FLAG)

                    private var lastSegStart = -1L
                    private var prevBoxWordIdx = -1
                    private var curBoxWordIdx = -1
                    private var slideStartMs = 0L
                    private var prevBoxRect: RectF? = null

                    override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
                        canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
                        if (exportMode == "green_screen") {
                            canvas.drawColor(Color.parseColor("#00FF00"))
                        } else if (exportMode == "blue_screen") {
                            canvas.drawColor(Color.parseColor("#0000FF"))
                        }

                        val w = canvas.width.toFloat().coerceAtLeast(outW.toFloat())
                        val h = canvas.height.toFloat().coerceAtLeast(outH.toFloat())
                        val sf = w / 1080f
                        val tMs = presentationTimeUs / 1000L

                        // Subtle optical vignette beneath captions when color grade sets vignette > 0
                        if (vignetteAmt > 0.02f && exportMode == "video") {
                            if (abs(cachedVigW - w) > 1f || abs(cachedVigH - h) > 1f) {
                                cachedVigW = w
                                cachedVigH = h
                                val edgeA = (vignetteAmt * 185f).roundToInt().coerceIn(0, 210)
                                vigPaint.shader = RadialGradient(
                                    w / 2f,
                                    h / 2f,
                                    max(w, h) * 0.65f,
                                    intArrayOf(Color.TRANSPARENT, Color.TRANSPARENT, Color.argb(edgeA, 0, 0, 0)),
                                    floatArrayOf(0f, 0.55f, 1f),
                                    Shader.TileMode.CLAMP,
                                )
                            }
                            canvas.drawRect(0f, 0f, w, h, vigPaint)
                        }

                        // 1. User Text Overlays
                        for (ov in textOverlays) {
                            if (tMs < ov.startMs || tMs > ov.endMs) continue
                            val ovSize = ov.fontSize * sf
                            fillPaint.typeface = primaryTypeface
                            fillPaint.textSize = ovSize
                            strokePaint.typeface = primaryTypeface
                            strokePaint.textSize = ovSize
                            val tw = fillPaint.measureText(ov.text)
                            val cx = (w * ov.x).coerceIn(tw * 0.5f + 24f * sf, w - tw * 0.5f - 24f * sf)
                            val cy = (h * ov.y).coerceIn(ovSize + 20f * sf, h - 40f * sf)
                            if (ov.bgColor != null) {
                                bgPaint.color = ov.bgColor
                                val padX = 22f * sf
                                val padY = 12f * sf
                                canvas.drawRoundRect(
                                    RectF(cx - tw / 2f - padX, cy - ovSize * 0.88f - padY * 0.4f, cx + tw / 2f + padX, cy + padY),
                                    14f * sf,
                                    14f * sf,
                                    bgPaint,
                                )
                            }
                            strokePaint.color = Color.argb(210, 9, 9, 11)
                            strokePaint.strokeWidth = 5f * sf
                            canvas.drawText(ov.text, cx - tw / 2f, cy, strokePaint)
                            fillPaint.color = ov.color
                            canvas.drawText(ov.text, cx - tw / 2f, cy, fillPaint)
                        }

                        if (!autoCaptions) return

                        // 2. Active Kalakar Caption Segment
                        val activeSeg = segments.firstOrNull { tMs in it.startMs..it.endMs } ?: return
                        val rawWords = if (activeSeg.words.isNotEmpty()) {
                            activeSeg.words
                        } else {
                            activeSeg.text.split(Regex("\\s+")).filter { it.isNotEmpty() }.map {
                                WordSpan(it, activeSeg.startMs, activeSeg.endMs)
                            }
                        }
                        if (rawWords.isEmpty()) return

                        fun applyCase(s: String): String = when (stStyle.textCase) {
                            "upper" -> s.uppercase(Locale.ROOT)
                            "lower" -> s.lowercase(Locale.ROOT)
                            "title" -> s.replaceFirstChar { if (it.isLowerCase()) it.titlecase(Locale.ROOT) else it.toString() }
                            else -> s
                        }

                        val casedWords = rawWords.map { WordSpan(applyCase(it.word), it.startMs, it.endMs) }
                        val emphResult = if (stStyle.keywordEmphasis) {
                            detectKeywordEmphasis(casedWords.map { it.word }, stStyle.emphasisColor)
                        } else null

                        // Optional auto-emoji suffix once per segment when no emoji already present
                        val displayWords = if (stStyle.autoEmoji && !hasEmoji(activeSeg.text)) {
                            val emojiIdx = emphResult?.first
                            var foundEmoji: String? = null
                            var attachIdx = -1
                            if (emojiIdx != null) {
                                foundEmoji = suggestEmojiForWord(casedWords[emojiIdx].word)
                                attachIdx = emojiIdx
                            }
                            if (foundEmoji == null) {
                                for (idx in casedWords.indices) {
                                    val em = suggestEmojiForWord(casedWords[idx].word)
                                    if (em != null) {
                                        foundEmoji = em
                                        attachIdx = idx
                                        break
                                    }
                                }
                            }
                            if (foundEmoji != null && attachIdx >= 0) {
                                casedWords.mapIndexed { idx, ws ->
                                    if (idx == attachIdx) ws.copy(word = "${ws.word} $foundEmoji") else ws
                                }
                            } else casedWords
                        } else casedWords

                        val segHasDeva = displayWords.any { containsDevanagari(it.word) }
                        val activeTf = if (segHasDeva) devanagariTypeface else primaryTypeface
                        fillPaint.typeface = activeTf
                        strokePaint.typeface = activeTf
                        glowPaint.typeface = activeTf

                        val baseFontPx = stStyle.sizePx * sf
                        fillPaint.textSize = baseFontPx
                        fillPaint.letterSpacing = stStyle.letterSpacingEm
                        strokePaint.letterSpacing = stStyle.letterSpacingEm
                        glowPaint.letterSpacing = stStyle.letterSpacingEm

                        val sr = safeRect(stStyle.safeZone, w, h)
                        val maxLineW = min(sr.width(), w * stStyle.maxWidthFraction)
                        val boxPadExtra = max(
                            stStyle.active.background?.paddingPx ?: 0f,
                            stStyle.resting.background?.paddingPx ?: 0f,
                        ) * 1.4f * sf
                        val spaceW = fillPaint.measureText(" ") + boxPadExtra

                        val (wrapped, shrink) = wrapBottomHeavyLines(
                            words = displayWords,
                            maxLines = stStyle.maxLines,
                            maxLineW = maxLineW,
                            spaceW = spaceW,
                            measureWidth = { fillPaint.measureText(it) },
                        )

                        val effFontPx = baseFontPx * shrink
                        val effSf = sf * shrink
                        fillPaint.textSize = effFontPx
                        strokePaint.textSize = effFontPx
                        glowPaint.textSize = effFontPx
                        val effSpaceW = fillPaint.measureText(" ") + boxPadExtra * shrink
                        val lineAdvance = effFontPx * stStyle.lineHeight
                        val totalBlockH = wrapped.size * lineAdvance

                        val lineWidths = wrapped.map { line ->
                            line.sumOf { fillPaint.measureText(it.word).toDouble() }.toFloat() +
                                max(0, line.size - 1) * effSpaceW
                        }
                        val widest = lineWidths.maxOrNull() ?: 0f

                        // Group enter/exit motion
                        val enterT = if (stStyle.groupEnterType != "none" && stStyle.groupEnterMs > 0L) {
                            easeAt(stStyle.groupEnterEasing, (tMs - activeSeg.startMs).toDouble(), stStyle.groupEnterMs.toDouble())
                        } else 1f
                        val exitT = if (stStyle.groupExitType != "none" && stStyle.groupExitMs > 0L && activeSeg.endMs - tMs < stStyle.groupExitMs) {
                            easeAt(EasingSpec("cubic", "in"), (activeSeg.endMs - tMs).toDouble(), stStyle.groupExitMs.toDouble())
                        } else 1f

                        val groupAlpha = when {
                            stStyle.groupEnterType != "none" && tMs - activeSeg.startMs < stStyle.groupEnterMs -> enterT.coerceIn(0f, 1f)
                            else -> 1f
                        } * exitT.coerceIn(0f, 1f)
                        if (groupAlpha <= 0.01f) return

                        val groupScale = when (stStyle.groupEnterType) {
                            "spring-pop", "pop" -> (0.72f + 0.28f * enterT)
                            "scale-down-in" -> (1.16f - 0.16f * enterT)
                            else -> 1f
                        }
                        val groupDy = when (stStyle.groupEnterType) {
                            "slide-up" -> (1f - enterT) * 32f * sf * stStyle.motionIntensity
                            else -> 0f
                        } + if (stStyle.groupExitType == "slide-up") -(1f - exitT) * 28f * sf else 0f

                        // Safe zone + Face Avoidance anchor
                        val halfW = widest / 2f + stStyle.bgPaddingPx * sf
                        val halfH = totalBlockH / 2f + stStyle.bgPaddingPx * sf
                        val anchorX = (w * stStyle.posX).coerceIn(
                            min(sr.centerX(), sr.left + halfW),
                            max(sr.centerX(), sr.right - halfW),
                        )
                        var anchorY = (h * stStyle.posY).coerceIn(
                            min(sr.centerY(), sr.top + halfH),
                            max(sr.centerY(), sr.bottom - halfH),
                        )
                        if (stStyle.faceAvoid && faceSamples.isNotEmpty()) {
                            val nearest = faceSamples.minByOrNull { abs(it.tMs - tMs) }
                            if (nearest != null && abs(nearest.tMs - tMs) <= 2000L && nearest.w > 0f && nearest.h > 0f) {
                                val fRect = floatArrayOf(
                                    (nearest.x - nearest.w / 2f) * w,
                                    (nearest.y - nearest.h / 2f) * h,
                                    (nearest.x + nearest.w / 2f) * w,
                                    (nearest.y + nearest.h / 2f) * h,
                                )
                                anchorY = avoidFacesY(
                                    cy = anchorY,
                                    blockH = halfH * 2f,
                                    left = anchorX - halfW,
                                    right = anchorX + halfW,
                                    faceRects = listOf(fRect),
                                    safeTop = sr.top,
                                    safeBottom = sr.bottom,
                                    h = h,
                                )
                            }
                        }

                        canvas.save()
                        canvas.translate(0f, groupDy)
                        canvas.scale(groupScale, groupScale, anchorX, anchorY)

                        // Block-level pill background (`background.mode == "pill"`)
                        if (stStyle.bgMode == "pill" && stStyle.bgOpacity > 0.01f) {
                            val padX = stStyle.bgPaddingPx * 1.15f * sf
                            val padY = stStyle.bgPaddingPx * 0.72f * sf
                            val rad = stStyle.bgRadiusPx * sf
                            val pillRect = RectF(
                                anchorX - widest / 2f - padX,
                                anchorY - totalBlockH / 2f - padY,
                                anchorX + widest / 2f + padX,
                                anchorY + totalBlockH / 2f + padY,
                            )
                            bgPaint.color = withAlphaFactor(stStyle.bgColor, stStyle.bgOpacity * groupAlpha)
                            canvas.drawRoundRect(pillRect, rad, rad, bgPaint)
                            if (stStyle.bgRadiusPx >= 18f) {
                                rimPaint.color = Color.argb((56f * groupAlpha).roundToInt().coerceIn(0, 255), 255, 255, 255)
                                rimPaint.strokeWidth = 1.5f * sf
                                canvas.drawRoundRect(pillRect, rad, rad, rimPaint)
                            }
                        }

                        // Compute per-word target rects so `line` / `word` / `box-slide` can render cleanly
                        data class LaidWord(
                            val span: WordSpan,
                            val flatIndex: Int,
                            val x: Float,
                            val baselineY: Float,
                            val wPx: Float,
                            val rect: RectF,
                        )
                        val laidLines = ArrayList<List<LaidWord>>(wrapped.size)
                        val laidFlat = ArrayList<LaidWord>(displayWords.size)
                        var flatIdx = 0
                        var curBaseline = anchorY - totalBlockH / 2f + effFontPx * 0.86f
                        for ((lIdx, line) in wrapped.withIndex()) {
                            val lw = lineWidths[lIdx]
                            var wx = when (stStyle.align) {
                                "start" -> anchorX - widest / 2f
                                "end" -> anchorX + widest / 2f - lw
                                else -> anchorX - lw / 2f
                            }
                            if (stStyle.bgMode == "line" && stStyle.bgOpacity > 0.01f) {
                                val padX = stStyle.bgPaddingPx * sf
                                val padY = stStyle.bgPaddingPx * 0.55f * sf
                                val rad = stStyle.bgRadiusPx * sf
                                bgPaint.color = withAlphaFactor(stStyle.bgColor, stStyle.bgOpacity * groupAlpha)
                                canvas.drawRoundRect(
                                    RectF(wx - padX, curBaseline - effFontPx * 0.86f - padY, wx + lw + padX, curBaseline + effFontPx * 0.24f + padY),
                                    rad,
                                    rad,
                                    bgPaint,
                                )
                            }
                            val lineItems = ArrayList<LaidWord>(line.size)
                            for ((wIdx, ws) in line.withIndex()) {
                                val ww = fillPaint.measureText(ws.word)
                                val r = RectF(wx, curBaseline - effFontPx * 0.84f, wx + ww, curBaseline + effFontPx * 0.22f)
                                val item = LaidWord(ws, flatIdx++, wx, curBaseline, ww, r)
                                lineItems.add(item)
                                laidFlat.add(item)
                                wx += ww + if (wIdx < line.size - 1) effSpaceW else 0f
                            }
                            laidLines.add(lineItems)
                            curBaseline += lineAdvance
                        }

                        var activeIdx = laidFlat.indexOfFirst { tMs in it.span.startMs..it.span.endMs }
                        if (activeIdx < 0) {
                            activeIdx = laidFlat.indexOfLast { it.span.endMs < tMs }
                        }

                        // Sliding / Active Word Box (`words.active.background`)
                        if (activeSeg.startMs != lastSegStart) {
                            lastSegStart = activeSeg.startMs
                            prevBoxWordIdx = -1
                            curBoxWordIdx = -1
                            prevBoxRect = null
                        }
                        if (activeIdx >= 0 && activeIdx != curBoxWordIdx) {
                            prevBoxWordIdx = curBoxWordIdx
                            curBoxWordIdx = activeIdx
                            slideStartMs = tMs
                            prevBoxRect = if (prevBoxWordIdx in laidFlat.indices) laidFlat[prevBoxWordIdx].rect else null
                        }

                        val activeBox = stStyle.active.background
                        if (activeBox != null && activeIdx in laidFlat.indices) {
                            val target = laidFlat[activeIdx]
                            val pRect = if (stStyle.activeWordType == "box-slide" && prevBoxRect != null && stStyle.activeWordMs > 0L) {
                                val p = easeAt(stStyle.activeWordEasing, (tMs - slideStartMs).toDouble(), stStyle.activeWordMs.toDouble()).coerceIn(0f, 1.05f)
                                val f = prevBoxRect!!
                                val t = target.rect
                                RectF(
                                    f.left + (t.left - f.left) * p,
                                    f.top + (t.top - f.top) * p,
                                    f.right + (t.right - f.right) * p,
                                    f.bottom + (t.bottom - f.bottom) * p,
                                )
                            } else target.rect
                            val bp = activeBox.paddingPx * effSf
                            val br = activeBox.radiusPx * effSf
                            bgPaint.color = withAlphaFactor(activeBox.color, groupAlpha)
                            canvas.drawRoundRect(RectF(pRect.left - bp, pRect.top - bp * 0.55f, pRect.right + bp, pRect.bottom + bp * 0.55f), br, br, bgPaint)
                        }

                        // Draw words in sequence
                        for (lw in laidFlat) {
                            val ws = lw.span
                            val isActive = lw.flatIndex == activeIdx && tMs in ws.startMs..ws.endMs
                            val isSpoken = tMs > ws.endMs
                            val isEmph = emphResult?.first == lw.flatIndex

                            val state = when {
                                isActive -> stStyle.active
                                isSpoken -> stStyle.spoken
                                else -> stStyle.resting
                            }

                            if (stStyle.bgMode == "word" && stStyle.bgOpacity > 0.01f) {
                                val padX = stStyle.bgPaddingPx * 0.65f * effSf
                                val padY = stStyle.bgPaddingPx * 0.45f * effSf
                                val rad = stStyle.bgRadiusPx * effSf
                                bgPaint.color = withAlphaFactor(stStyle.bgColor, stStyle.bgOpacity * groupAlpha)
                                canvas.drawRoundRect(
                                    RectF(lw.rect.left - padX, lw.rect.top - padY, lw.rect.right + padX, lw.rect.bottom + padY),
                                    rad,
                                    rad,
                                    bgPaint,
                                )
                            } else if (!isActive && state.background != null) {
                                val wb = state.background
                                val bp = wb.paddingPx * effSf
                                bgPaint.color = withAlphaFactor(wb.color, groupAlpha * state.opacity)
                                canvas.drawRoundRect(
                                    RectF(lw.rect.left - bp, lw.rect.top - bp * 0.5f, lw.rect.right + bp, lw.rect.bottom + bp * 0.5f),
                                    wb.radiusPx * effSf,
                                    wb.radiusPx * effSf,
                                    bgPaint,
                                )
                            }

                            val weProg = if (stStyle.wordEnterType != "none" && stStyle.wordEnterMs > 0L) {
                                val wStart = activeSeg.startMs + lw.flatIndex * stStyle.wordEnterStaggerMs
                                easeAt(EasingSpec("cubic", "out"), (tMs - wStart).toDouble(), stStyle.wordEnterMs.toDouble()).coerceIn(0f, 1f)
                            } else 1f
                            val wordAlpha = (groupAlpha * state.opacity * weProg).coerceIn(0f, 1f)
                            if (wordAlpha <= 0.01f) continue

                            val activeProg = if (isActive && stStyle.activeWordMs > 0L) {
                                easeAt(stStyle.activeWordEasing, (tMs - ws.startMs).toDouble(), stStyle.activeWordMs.toDouble())
                            } else if (isActive) 1f else 0f

                            var wordScale = state.scale
                            var wordDy = state.yOffsetPx * effSf
                            if (isActive && (stStyle.activeWordType == "scale-spring" || stStyle.activeWordType == "bounce")) {
                                val baseScale = if (abs(state.scale - 1f) > 0.01f) state.scale else 1.12f
                                wordScale = 1f + (baseScale - 1f) * activeProg * stStyle.motionIntensity
                                if (stStyle.activeWordType == "bounce") {
                                    wordDy -= sin(activeProg.coerceIn(0f, 1f) * PI).toFloat() * 10f * effSf * stStyle.motionIntensity
                                }
                            }
                            if (stStyle.wordEnterType == "pop-up") {
                                wordScale *= (0.75f + 0.25f * weProg)
                            } else if (stStyle.wordEnterType == "slide-up") {
                                wordDy += (1f - weProg) * 18f * effSf
                            }

                            canvas.save()
                            val cx = lw.x + lw.wPx / 2f
                            val cy = lw.baselineY - effFontPx * 0.32f + wordDy
                            canvas.scale(wordScale, wordScale, cx, cy)
                            if (abs(wordDy) > 0.1f) canvas.translate(0f, wordDy)

                            // Glow layer
                            if (stStyle.glowColor != null && stStyle.glowRadius > 0.5f && stStyle.glowStrength > 0.01f) {
                                glowPaint.color = withAlphaFactor(stStyle.glowColor, wordAlpha * stStyle.glowStrength * 0.85f)
                                glowPaint.maskFilter = BlurMaskFilter(stStyle.glowRadius * effSf, BlurMaskFilter.Blur.NORMAL)
                                canvas.drawText(ws.word, lw.x, lw.baselineY, glowPaint)
                                glowPaint.maskFilter = null
                            }

                            // Cumulative outer strokes (outermost first)
                            if (stStyle.strokes.isNotEmpty()) {
                                var cumWidth = 0f
                                val widths = FloatArray(stStyle.strokes.size)
                                for (k in stStyle.strokes.indices) {
                                    cumWidth += stStyle.strokes[k].widthPx
                                    widths[k] = cumWidth
                                }
                                for (k in stStyle.strokes.indices.reversed()) {
                                    strokePaint.color = withAlphaFactor(stStyle.strokes[k].color, wordAlpha)
                                    strokePaint.strokeWidth = 2f * widths[k] * effSf
                                    if (k == stStyle.strokes.lastIndex && stStyle.shadowColor != null) {
                                        strokePaint.setShadowLayer(
                                            stStyle.shadowBlur * effSf,
                                            stStyle.shadowX * effSf,
                                            stStyle.shadowY * effSf,
                                            withAlphaFactor(stStyle.shadowColor, wordAlpha),
                                        )
                                    } else {
                                        strokePaint.clearShadowLayer()
                                    }
                                    canvas.drawText(ws.word, lw.x, lw.baselineY, strokePaint)
                                }
                            } else if (stStyle.shadowColor != null) {
                                fillPaint.setShadowLayer(
                                    stStyle.shadowBlur * effSf,
                                    stStyle.shadowX * effSf,
                                    stStyle.shadowY * effSf,
                                    withAlphaFactor(stStyle.shadowColor, wordAlpha),
                                )
                            } else {
                                fillPaint.clearShadowLayer()
                            }

                            // Fill layer (solid / gradient / emphasis / color-sweep)
                            val wordColor = when {
                                isEmph && emphResult != null -> emphResult.second
                                isActive && stStyle.active.color != null -> stStyle.active.color
                                isSpoken && stStyle.spoken.color != null -> stStyle.spoken.color
                                !isActive && !isSpoken && stStyle.resting.color != null -> stStyle.resting.color
                                else -> stStyle.fillColor
                            }
                            fillPaint.shader = null
                            if (isActive && stStyle.activeWordType == "color-sweep" && stStyle.active.color != null) {
                                val sweep = ((tMs - ws.startMs).toFloat() / max(120L, ws.endMs - ws.startMs).toFloat()).coerceIn(0.02f, 0.99f)
                                val baseCol = withAlphaFactor(stStyle.resting.color ?: stStyle.fillColor, wordAlpha)
                                val sweepCol = withAlphaFactor(stStyle.active.color, wordAlpha)
                                fillPaint.shader = LinearGradient(
                                    lw.x,
                                    lw.baselineY,
                                    lw.x + max(4f, lw.wPx),
                                    lw.baselineY,
                                    intArrayOf(sweepCol, sweepCol, baseCol, baseCol),
                                    floatArrayOf(0f, sweep, min(1f, sweep + 0.04f), 1f),
                                    Shader.TileMode.CLAMP,
                                )
                            } else if (!isActive && stStyle.gradientTop != null && stStyle.gradientBottom != null && !isEmph && state.color == null) {
                                fillPaint.shader = LinearGradient(
                                    lw.x,
                                    lw.baselineY - effFontPx * 0.85f,
                                    lw.x,
                                    lw.baselineY + effFontPx * 0.15f,
                                    withAlphaFactor(stStyle.gradientTop, wordAlpha),
                                    withAlphaFactor(stStyle.gradientBottom, wordAlpha),
                                    Shader.TileMode.CLAMP,
                                )
                            } else {
                                fillPaint.color = withAlphaFactor(wordColor, wordAlpha)
                            }
                            canvas.drawText(ws.word, lw.x, lw.baselineY, fillPaint)
                            fillPaint.shader = null
                            fillPaint.clearShadowLayer()

                            // Active underline-grow / user underline override
                            if (isActive && (stStyle.activeWordType == "underline-grow" || stStyle.underlineOverride)) {
                                val barProg = ((tMs - ws.startMs).toFloat() / max(90L, stStyle.activeWordMs).toFloat()).coerceIn(0.15f, 1f)
                                val barW = lw.wPx * barProg
                                val barH = max(4f, effFontPx * 0.085f)
                                val uy = lw.baselineY + effFontPx * 0.13f
                                underlinePaint.color = withAlphaFactor(stStyle.active.color ?: stStyle.emphasisColor, wordAlpha)
                                canvas.drawRoundRect(RectF(lw.x, uy, lw.x + barW, uy + barH), barH / 2f, barH / 2f, underlinePaint)
                            }
                            canvas.restore()
                        }

                        canvas.restore()

                        // 3. Secondary translated caption beneath primary block
                        val secSeg = secondarySegments.firstOrNull { tMs in it.startMs..it.endMs }
                        if (secSeg != null && secSeg.text.isNotEmpty()) {
                            val secSize = (effFontPx * 0.52f).coerceAtLeast(24f * sf)
                            subPaint.textSize = secSize
                            val secW = subPaint.measureText(secSeg.text)
                            val secY = min(sr.bottom - 10f * sf, anchorY + totalBlockH / 2f + secSize + 24f * sf)
                            bgPaint.color = Color.argb(155, 10, 10, 14)
                            canvas.drawRoundRect(
                                RectF(anchorX - secW / 2f - 18f * sf, secY - secSize * 0.9f, anchorX + secW / 2f + 18f * sf, secY + 12f * sf),
                                12f * sf,
                                12f * sf,
                                bgPaint,
                            )
                            canvas.drawText(secSeg.text, anchorX - secW / 2f, secY, subPaint)
                        }
                    }
                }

                fun runAttempt(attemptW: Int, attemptH: Int, attemptBitrate: Int, allowFallbackTo1080: Boolean) {
                    val overlay = buildOverlay(attemptW, attemptH)
                    val editedItems = ArrayList<EditedMediaItem>()

                    for (rc in resolvedClips) {
                        val clipGlobalStart = rc.timelineStartMs
                        val clipGlobalEnd = rc.timelineStartMs + max(400L, ((rc.trimEnd - rc.trimStart) / rc.speed).roundToLong())
                        val ranges = ArrayList<Pair<Long, Long>>()
                        if (allCuts.isNotEmpty()) {
                            var cursor = rc.trimStart
                            for (cut in allCuts) {
                                if (cut.endMs <= clipGlobalStart || cut.startMs >= clipGlobalEnd) continue
                                val localCs = max(rc.trimStart, rc.trimStart + ((cut.startMs - clipGlobalStart) * rc.speed).roundToLong())
                                val localCe = min(rc.trimEnd, rc.trimStart + ((cut.endMs - clipGlobalStart) * rc.speed).roundToLong())
                                if (localCs - cursor >= 220L) ranges.add(cursor to localCs)
                                cursor = max(cursor, localCe)
                            }
                            if (rc.trimEnd - cursor >= 220L) ranges.add(cursor to rc.trimEnd)
                            if (ranges.isEmpty()) ranges.add(rc.trimStart to rc.trimEnd)
                        } else {
                            ranges.add(rc.trimStart to rc.trimEnd)
                        }

                        for ((rStart, rEnd) in ranges) {
                            val clipConfig = MediaItem.ClippingConfiguration.Builder()
                                .setStartPositionMs(rStart)
                                .setEndPositionMs(rEnd)
                                .build()
                            val mediaItem = MediaItem.Builder()
                                .setUri(Uri.fromFile(File(rc.safePath)))
                                .setClippingConfiguration(clipConfig)
                                .build()

                            val vEffects = ArrayList<Effect>()
                            val layoutMode = if (rc.cropMode == "fill" || rc.cropMode == "focus") {
                                Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
                            } else {
                                Presentation.LAYOUT_SCALE_TO_FIT
                            }
                            vEffects.add(Presentation.createForWidthAndHeight(attemptW, attemptH, layoutMode))
                            if (rc.flipH) {
                                vEffects.add(ScaleAndRotateTransformation.Builder().setScale(-1f, 1f).build())
                            }
                            vEffects.add(globalRgbEffect)

                            val aProcessors = ArrayList<AudioProcessor>()
                            if (cleanVoiceNoise || levelVolume || eqPreset != "none") {
                                aProcessors.add(VoiceMasterAudioProcessor(cleanVoiceNoise, levelVolume, eqPreset))
                            }
                            val combinedGainDb = if (muted) -60.0 else masterVolDb + rc.volumeDb
                            if (abs(combinedGainDb) > 0.1 || muted) {
                                aProcessors.add(gainProcessorForDb(combinedGainDb))
                            }
                            if (abs(rc.speed - 1.0f) > 0.01f) {
                                vEffects.add(SpeedChangeEffect(rc.speed))
                                aProcessors.add(SonicAudioProcessor().apply { setSpeed(rc.speed); setPitch(1.0f) })
                            }
                            vEffects.add(OverlayEffect(listOf(overlay)))

                            editedItems.add(
                                EditedMediaItem.Builder(mediaItem)
                                    .setEffects(Effects(aProcessors, vEffects))
                                    .build()
                            )
                        }
                    }

                    val sequences = ArrayList<EditedMediaItemSequence>()
                    sequences.add(EditedMediaItemSequence.withAudioAndVideoFrom(editedItems))

                    if (bgmFile != null && !muted) {
                        val bgmItem = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(bgmFile)))
                            .setRemoveVideo(true)
                            .setEffects(Effects(listOf(gainProcessorForDb(effectiveBgmDb)), emptyList()))
                            .build()
                        sequences.add(
                            EditedMediaItemSequence.withAudioFrom(listOf(bgmItem))
                                .buildUpon()
                                .setIsLooping(true)
                                .build()
                        )
                    }

                    if (sfxPrepared.isNotEmpty() && !muted) {
                        val sfxBuilder = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
                        var cursorMs = 0L
                        var addedSfx = false
                        for ((sFile, pair) in sfxPrepared) {
                            val (atMs, volDb) = pair
                            val gapMs = max(0L, atMs - cursorMs)
                            if (gapMs > 0L) sfxBuilder.addGap(gapMs * 1000L)
                            val sInfo = runCatching { MediaTools.getVideoInfo(sFile.absolutePath) }.getOrNull()
                            val sDurMs = ((sInfo?.get("durationMs") as? Number)?.toLong() ?: 800L).coerceAtLeast(100L)
                            sfxBuilder.addItem(
                                EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(sFile)))
                                    .setRemoveVideo(true)
                                    .setEffects(Effects(listOf(gainProcessorForDb(volDb)), emptyList()))
                                    .build()
                            )
                            cursorMs = atMs + sDurMs
                            addedSfx = true
                        }
                        if (addedSfx) sequences.add(sfxBuilder.build())
                    }

                    val composition = Composition.Builder(sequences).build()
                    outFile.parentFile?.mkdirs()
                    outFile.delete()

                    val encoderFactory = DefaultEncoderFactory.Builder(context)
                        .setRequestedVideoEncoderSettings(
                            VideoEncoderSettings.Builder()
                                .setBitrate(attemptBitrate)
                                .build()
                        )
                        .build()

                    mainHandler.post {
                        val progressHolder = ProgressHolder()
                        var finished = false
                        lateinit var transformer: Transformer
                        val poll = object : Runnable {
                            override fun run() {
                                if (finished) return
                                if (transformer.getProgress(progressHolder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                                    onProgress((progressHolder.progress / 100.0).coerceIn(0.0, 0.99))
                                }
                                mainHandler.postDelayed(this, 250L)
                            }
                        }

                        transformer = Transformer.Builder(context)
                            .setVideoMimeType(MimeTypes.VIDEO_H264)
                            .setAudioMimeType(MimeTypes.AUDIO_AAC)
                            .setEncoderFactory(encoderFactory)
                            .addListener(object : Transformer.Listener {
                                override fun onCompleted(comp: Composition, res: ExportResult) {
                                    finished = true
                                    mainHandler.removeCallbacks(poll)
                                    onProgress(1.0)
                                    val outInfo = runCatching { MediaTools.getVideoInfo(outFile.absolutePath) }.getOrNull()
                                    val durMs = ((outInfo?.get("durationMs") as? Number)?.toLong() ?: res.durationMs)
                                    onDone(
                                        Result.success(
                                            mapOf(
                                                "outputPath" to outFile.absolutePath,
                                                "sizeBytes" to outFile.length(),
                                                "durationMs" to durMs,
                                                "width" to attemptW,
                                                "height" to attemptH,
                                            )
                                        )
                                    )
                                }

                                override fun onError(comp: Composition, res: ExportResult, err: ExportException) {
                                    finished = true
                                    mainHandler.removeCallbacks(poll)
                                    outFile.delete()
                                    if (allowFallbackTo1080 && attemptW > 1080) {
                                        runAttempt(1080, 1920, 8_000_000, false)
                                    } else {
                                        onDone(
                                            Result.failure(
                                                MediaEngineError(
                                                    "CAPTION_EXPORT_FAILED",
                                                    err.message ?: "Local caption export failed",
                                                )
                                            )
                                        )
                                    }
                                }
                            })
                            .build()

                        transformer.start(composition, outFile.absolutePath)
                        mainHandler.postDelayed(poll, 250L)
                    }
                }

                runAttempt(targetW, targetH, targetBitrate, allowFallbackTo1080 = targetW > 1080)
            } catch (t: Throwable) {
                mainHandler.post {
                    outFile.delete()
                    onDone(Result.failure(MediaEngineError("CAPTION_EXPORT_FAILED", t.message ?: "Local caption export failed")))
                }
            }
        }.start()
    }
}
