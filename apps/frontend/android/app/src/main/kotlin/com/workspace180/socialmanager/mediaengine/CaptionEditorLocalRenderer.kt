package com.workspace180.socialmanager.mediaengine

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.RectF
import android.graphics.Typeface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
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
import java.security.MessageDigest
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Pure on-device Kalakar-style Caption Editor exporter using AndroidX Media3 Transformer.
 * Runs 100% locally on device GPU + hardware H.264/AAC encoders with zero cloud upload or server render cost.
 */
@UnstableApi
object CaptionEditorLocalRenderer {
    private data class WordSpan(
        val word: String,
        val startMs: Long,
        val endMs: Long,
    )

    private data class CaptionSeg(
        val text: String,
        val startMs: Long,
        val endMs: Long,
        val words: List<WordSpan>,
    )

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

    private data class SilenceWindow(val startMs: Long, val endMs: Long)

    private fun resolveAudioFile(context: Context, rawUrlOrPath: String?): File? {
        val raw = rawUrlOrPath?.trim() ?: return null
        if (raw.isEmpty()) return null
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
            val ext = raw.substringBefore('?').substringAfterLast('.', "mp3").lowercase().let {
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
        val gain = 10.0.pow(gainDb.coerceIn(-40.0, 6.0) / 20.0).toFloat()
        return ChannelMixingAudioProcessor().apply {
            for (ch in 1..8) {
                val m = FloatArray(ch * ch)
                for (i in 0 until ch) m[i * ch + i] = gain
                putChannelMixingMatrix(ChannelMixingMatrix(ch, ch, m))
            }
        }
    }

    private fun parseColorSafe(raw: String?, fallback: Int): Int {
        if (raw.isNullOrBlank()) return fallback
        return try {
            val s = raw.trim()
            Color.parseColor(if (s.startsWith("#")) s else "#$s")
        } catch (_: Exception) {
            fallback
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

    /**
     * Exact EDL timestamp remapping matching cut silence ranges so captions stay word-synced
     * without running a second transcription pass.
     */
    private fun remapTimestampMs(tMs: Long, cuts: List<SilenceWindow>): Long {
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

    private fun remapSegmentsForCuts(segs: List<CaptionSeg>, cuts: List<SilenceWindow>): List<CaptionSeg> {
        if (cuts.isEmpty()) return segs
        return segs.mapNotNull { s ->
            val ns = remapTimestampMs(s.startMs, cuts)
            val ne = max(ns + 140L, remapTimestampMs(s.endMs, cuts))
            val nw = s.words.map { w ->
                val nws = remapTimestampMs(w.startMs, cuts)
                val nwe = max(nws + 140L, remapTimestampMs(w.endMs, cuts))
                WordSpan(w.word, nws, nwe)
            }
            CaptionSeg(s.text, ns, ne, nw)
        }
    }

    /**
     * Builds the 4x4 column-major GL [RgbMatrix] mirroring `color_grade.dart` `gradeAffine`.
     */
    private fun buildColorRgbMatrix(gradeJson: JSONObject?): FloatArray {
        val lr = 0.2126f
        val lg = 0.7152f
        val lb = 0.0722f

        fun diag(r: Float, g: Float, b: Float, off: Float = 0f) = floatArrayOf(
            r, 0f, 0f, off,
            0f, g, 0f, off,
            0f, 0f, b, off
        )

        fun satMat(s: Float) = floatArrayOf(
            (1 - s) * lr + s, (1 - s) * lg, (1 - s) * lb, 0f,
            (1 - s) * lr, (1 - s) * lg + s, (1 - s) * lb, 0f,
            (1 - s) * lr, (1 - s) * lg, (1 - s) * lb + s, 0f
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

        val preset = gradeJson?.optString("preset", "none") ?: "none"
        var a = when (preset) {
            "NOIR_BW" -> satMat(0f)
            "VIVID" -> satMat(1.25f)
            "CINEMATIC_TEAL_ORANGE", "crisp_tech" -> diag(1.06f, 1.0f, 0.94f)
            "VINTAGE_WARM", "warm_film" -> diag(1.1f, 1.02f, 0.85f)
            "CYBER_NEON" -> diag(1.05f, 0.9f, 1.15f)
            "GLOW" -> diag(1f, 1f, 1f, 0.06f)
            "punchy_pop" -> satMat(1.12f)
            else -> diag(1f, 1f, 1f)
        }

        if (gradeJson != null) {
            val exposure = gradeJson.optDouble("exposure", 0.0).toFloat()
            if (abs(exposure) > 1e-4f) {
                val e = 2.0.pow(exposure.toDouble()).toFloat()
                a = after(diag(e, e, e), a)
            }
            val contrast = gradeJson.optDouble("contrast", 1.0).toFloat()
            val clarity = gradeJson.optDouble("clarity", 0.0).toFloat()
            val effContrast = (contrast * (1f + clarity * 0.16f)).coerceIn(0.2f, 2.5f)
            if (abs(effContrast - 1f) > 1e-4f) {
                a = after(diag(effContrast, effContrast, effContrast, 0.5f * (1f - effContrast)), a)
            }
            val saturation = gradeJson.optDouble("saturation", 1.0).toFloat()
            val vibrance = gradeJson.optDouble("vibrance", 0.0).toFloat()
            val effSat = (saturation * (1f + vibrance * 0.25f)).coerceIn(0f, 2.5f)
            if (abs(effSat - 1f) > 1e-4f) {
                a = after(satMat(effSat), a)
            }
            val temp = gradeJson.optDouble("temperature", 0.0).toFloat()
            val tint = gradeJson.optDouble("tint", 0.0).toFloat()
            if (abs(temp) > 1e-4f || abs(tint) > 1e-4f) {
                a = after(diag(1f + 0.12f * temp + 0.05f * tint, 1f - 0.1f * tint, 1f - 0.12f * temp + 0.05f * tint), a)
            }
            val brightness = gradeJson.optDouble("brightness", 1.0).toFloat()
            val shadows = gradeJson.optDouble("shadows", 0.0).toFloat()
            val highlights = gradeJson.optDouble("highlights", 0.0).toFloat()
            val whites = gradeJson.optDouble("whites", 0.0).toFloat()
            val blacks = gradeJson.optDouble("blacks", 0.0).toFloat()
            val tonalOffset = 0.5f * (brightness - 1f) + 0.08f * shadows + 0.08f * highlights + 0.07f * whites + 0.07f * blacks
            if (abs(tonalOffset) > 1e-4f) {
                a = after(diag(1f, 1f, 1f, tonalOffset), a)
            }
            val fade = gradeJson.optDouble("fade", 0.0).toFloat().coerceIn(0f, 1f)
            if (fade > 1e-4f) {
                val lift = 0.18f * fade
                val s = 1f - lift
                a = after(diag(s, s, s, lift), a)
            }
        }

        // Convert row-major 3x4 affine `a` into column-major 4x4 GL matrix
        return floatArrayOf(
            a[0], a[4], a[8], 0f,
            a[1], a[5], a[9], 0f,
            a[2], a[6], a[10], 0f,
            a[3], a[7], a[11], 1f
        )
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
        val outW = if (upscaleQuality == "uhd_2k") 1440 else 1080
        val outH = if (upscaleQuality == "uhd_2k") 2560 else 1920

        val auto = spec.optJSONObject("auto")
        val autoCutSilences = auto?.optBoolean("autoCutSilences", false) ?: spec.optBoolean("autoCutSilences", false)
        val autoCaptions = auto?.optBoolean("autoCaptions", true) ?: spec.optBoolean("autoCaptions", true)

        val silencesArr = spec.optJSONArray("silences")
        val rawSilences = ArrayList<SilenceWindow>()
        if (autoCutSilences && silencesArr != null) {
            for (i in 0 until silencesArr.length()) {
                val so = silencesArr.optJSONObject(i) ?: continue
                val s = so.optLong("startMs", 0L)
                val e = so.optLong("endMs", 0L)
                if (e - s >= 420L) rawSilences.add(SilenceWindow(s, e))
            }
        }

        val rawSegments = parseSegments(spec.optJSONArray("captionSegments"))
        val rawSecondary = parseSegments(spec.optJSONArray("secondaryCaptionSegments"))
        val primaryCuts = if (clipsArr.length() == 1) rawSilences else emptyList()
        val segments = remapSegmentsForCuts(rawSegments, primaryCuts)
        val secondarySegments = remapSegmentsForCuts(rawSecondary, primaryCuts)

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

        // Resolve caption typography/paint from captionStyle / overrides
        val capStyle = spec.optJSONObject("resolvedStyle") ?: JSONObject()
        val overrides = spec.optJSONObject("captionOverrides") ?: JSONObject()
        val colorsObj = overrides.optJSONObject("colors") ?: JSONObject()
        val baseTextColor = parseColorSafe(
            colorsObj.optString("text").ifEmpty { capStyle.optString("textColor", "#FFFFFF") },
            Color.WHITE,
        )
        val activeWordColor = parseColorSafe(
            colorsObj.optString("active").ifEmpty { capStyle.optString("activeColor", "#FACC15") },
            Color.parseColor("#FACC15"),
        )
        val strokeColor = parseColorSafe(
            colorsObj.optString("stroke").ifEmpty { capStyle.optString("strokeColor", "#09090B") },
            Color.parseColor("#09090B"),
        )
        val bgBaseColor = parseColorSafe(
            colorsObj.optString("background").ifEmpty { capStyle.optString("bgColor", "#09090B") },
            Color.parseColor("#09090B"),
        )
        val bgOpacity = (overrides.optDouble("backgroundOpacity", capStyle.optDouble("bgOpacity", 0.45))).toFloat().coerceIn(0f, 1f)
        val strokeWidthPx = (overrides.optDouble("strokeWidthPx", capStyle.optDouble("strokeWidthPx", 6.0))).toFloat().coerceIn(0f, 20f)
        val fontSizePx = (overrides.optDouble("sizePx", capStyle.optDouble("sizePx", 58.0))).toFloat().coerceIn(28f, 120f)
        val textCase = overrides.optString("case", capStyle.optString("case", "none"))
        val posObj = overrides.optJSONObject("position")
        val posPreset = posObj?.optString("preset", capStyle.optString("positionPreset", "lower-third")) ?: "lower-third"
        val customYFrac = if (posObj != null && posObj.has("y")) {
            posObj.optDouble("y", 0.68).toFloat()
        } else {
            when (posPreset) {
                "upper-third" -> 0.28f
                "center" -> 0.50f
                else -> 0.72f
            }
        }
        val customXFrac = if (posObj != null && posObj.has("x")) posObj.optDouble("x", 0.5).toFloat() else 0.5f

        val colorMatrix = buildColorRgbMatrix(spec.optJSONObject("colorGrade"))
        val globalRgbEffect = RgbMatrix { _, _ -> colorMatrix }

        // Build Kalakar word-by-word kinetic CanvasOverlay
        val overlay = object : CanvasOverlay(true) {
            private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                textAlign = Paint.Align.LEFT
            }
            private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                style = Paint.Style.STROKE
                strokeJoin = Paint.Join.ROUND
                textAlign = Paint.Align.LEFT
            }
            private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.FILL
            }
            private val subPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                color = Color.WHITE
                setShadowLayer(6f, 0f, 2f, Color.argb(200, 0, 0, 0))
            }

            override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
                canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
                if (exportMode == "green_screen") {
                    canvas.drawColor(Color.parseColor("#00FF00"))
                } else if (exportMode == "blue_screen") {
                    canvas.drawColor(Color.parseColor("#0000FF"))
                }

                val w = canvas.width.toFloat().coerceAtLeast(1080f)
                val h = canvas.height.toFloat().coerceAtLeast(1920f)
                val sf = w / 1080f
                val tMs = presentationTimeUs / 1000L

                // 1. Draw Text Overlays
                for (ov in textOverlays) {
                    if (tMs < ov.startMs || tMs > ov.endMs) continue
                    val ovSize = ov.fontSize * sf
                    fillPaint.textSize = ovSize
                    val tw = fillPaint.measureText(ov.text)
                    val cx = (w * ov.x).coerceIn(tw * 0.5f + 24f * sf, w - tw * 0.5f - 24f * sf)
                    val cy = (h * ov.y).coerceIn(ovSize + 20f * sf, h - 40f * sf)
                    if (ov.bgColor != null) {
                        bgPaint.color = ov.bgColor
                        val padX = 22f * sf
                        val padY = 12f * sf
                        val rect = RectF(cx - tw / 2f - padX, cy - ovSize - padY * 0.4f, cx + tw / 2f + padX, cy + padY)
                        canvas.drawRoundRect(rect, 14f * sf, 14f * sf, bgPaint)
                    }
                    strokePaint.textSize = ovSize
                    strokePaint.color = Color.argb(210, 9, 9, 11)
                    strokePaint.strokeWidth = 5f * sf
                    canvas.drawText(ov.text, cx - tw / 2f, cy, strokePaint)
                    fillPaint.color = ov.color
                    canvas.drawText(ov.text, cx - tw / 2f, cy, fillPaint)
                }

                if (!autoCaptions) return

                // 2. Active Kalakar Word-Synced Segment
                val activeSeg = segments.firstOrNull { tMs in it.startMs..it.endMs } ?: return
                val fSize = fontSizePx * sf
                fillPaint.textSize = fSize
                strokePaint.textSize = fSize
                strokePaint.color = strokeColor
                strokePaint.strokeWidth = strokeWidthPx * sf
                val spaceW = fillPaint.measureText(" ")
                val maxLineW = w * 0.84f

                val rawWords = if (activeSeg.words.isNotEmpty()) {
                    activeSeg.words
                } else {
                    activeSeg.text.split(Regex("\\s+")).filter { it.isNotEmpty() }.map {
                        WordSpan(it, activeSeg.startMs, activeSeg.endMs)
                    }
                }

                fun applyCase(s: String): String = when (textCase) {
                    "upper" -> s.uppercase()
                    "title" -> s.replaceFirstChar { if (it.isLowerCase()) it.titlecase() else it.toString() }
                    else -> s
                }

                // Wrap words cleanly across up to 2 centered lines
                val lines = ArrayList<ArrayList<WordSpan>>()
                var curLine = ArrayList<WordSpan>()
                var curW = 0f
                for (ws in rawWords) {
                    val txt = applyCase(ws.word)
                    val ww = fillPaint.measureText(txt)
                    val nextW = if (curLine.isEmpty()) ww else curW + spaceW + ww
                    if (curLine.isNotEmpty() && nextW > maxLineW && lines.size < 1) {
                        lines.add(curLine)
                        curLine = ArrayList()
                        curW = ww
                    } else {
                        curW = nextW
                    }
                    curLine.add(WordSpan(txt, ws.startMs, ws.endMs))
                }
                if (curLine.isNotEmpty()) lines.add(curLine)

                val lineAdvance = fSize * 1.24f
                val totalBlockH = lines.size * lineAdvance
                val blockCenterY = (h * customYFrac).coerceIn(h * 0.14f, h * 0.82f)
                var baselineY = blockCenterY - totalBlockH / 2f + fSize * 0.88f

                if (bgOpacity > 0.02f) {
                    val widest = lines.maxOfOrNull { line ->
                        line.sumOf { fillPaint.measureText(it.word).toDouble() }.toFloat() + max(0, line.size - 1) * spaceW
                    } ?: 0f
                    val padX = 28f * sf
                    val padY = 16f * sf
                    val blockCenterX = w * customXFrac
                    bgPaint.color = Color.argb(
                        (bgOpacity * 255f).roundToInt().coerceIn(0, 255),
                        Color.red(bgBaseColor),
                        Color.green(bgBaseColor),
                        Color.blue(bgBaseColor),
                    )
                    val bgRect = RectF(
                        blockCenterX - widest / 2f - padX,
                        blockCenterY - totalBlockH / 2f - padY,
                        blockCenterX + widest / 2f + padX,
                        blockCenterY + totalBlockH / 2f + padY,
                    )
                    canvas.drawRoundRect(bgRect, 18f * sf, 18f * sf, bgPaint)
                }

                for (line in lines) {
                    val lineW = line.sumOf { fillPaint.measureText(it.word).toDouble() }.toFloat() + max(0, line.size - 1) * spaceW
                    var x = (w * customXFrac) - lineW / 2f
                    for ((idx, ws) in line.withIndex()) {
                        val wordW = fillPaint.measureText(ws.word)
                        val isActive = tMs in ws.startMs..ws.endMs
                        val popProgress = if (isActive) ((tMs - ws.startMs).coerceIn(0L, 95L) / 95f) else 0f
                        val scale = if (isActive) 1.0f + 0.14f * sin(popProgress * Math.PI * 0.72).toFloat() else 1.0f
                        canvas.save()
                        val wordCx = x + wordW / 2f
                        canvas.scale(scale, scale, wordCx, baselineY - fSize * 0.35f)
                        if (strokeWidthPx > 0.2f) {
                            canvas.drawText(ws.word, x, baselineY, strokePaint)
                        }
                        if (isActive) {
                            fillPaint.setShadowLayer(12f * sf, 0f, 0f, activeWordColor)
                        } else {
                            fillPaint.clearShadowLayer()
                        }
                        fillPaint.color = if (isActive) activeWordColor else baseTextColor
                        canvas.drawText(ws.word, x, baselineY, fillPaint)
                        fillPaint.clearShadowLayer()
                        canvas.restore()
                        x += wordW + if (idx < line.size - 1) spaceW else 0f
                    }
                    baselineY += lineAdvance
                }

                // 3. Optional dual-language secondary caption right beneath primary block
                val secSeg = secondarySegments.firstOrNull { tMs in it.startMs..it.endMs }
                if (secSeg != null && secSeg.text.isNotEmpty()) {
                    val secSize = (fSize * 0.56f).coerceAtLeast(24f * sf)
                    subPaint.textSize = secSize
                    val secW = subPaint.measureText(secSeg.text)
                    val secY = min(h * 0.88f, blockCenterY + totalBlockH / 2f + secSize + 22f * sf)
                    canvas.drawText(secSeg.text, (w * customXFrac) - secW / 2f, secY, subPaint)
                }
            }
        }

        // Build Media3 sequence across clips (+ speech segments when cutting silences on single clip)
        val editedItems = ArrayList<EditedMediaItem>()
        for (i in 0 until clipsArr.length()) {
            val c = clipsArr.optJSONObject(i) ?: continue
            val localPath = c.optString("localPath", "")
            MediaTools.requireFile(localPath)
            val safePath = MediaTools.ensureSeekable(localPath)
            val trimStart = max(0L, c.optLong("trimStartMs", 0L))
            val info = MediaTools.getVideoInfo(safePath)
            val fileDur = ((info["durationMs"] as? Number)?.toLong() ?: 15_000L).coerceAtLeast(500L)
            val trimEnd = if (c.has("trimEndMs") && c.optLong("trimEndMs", 0L) > trimStart) {
                min(fileDur, c.optLong("trimEndMs"))
            } else {
                fileDur
            }
            val speed = c.optDouble("speed", 1.0).toFloat().coerceIn(0.25f, 4.0f)
            val flipH = c.optBoolean("flipH", false)
            val cropMode = c.optString("cropMode", "fit")

            val ranges = ArrayList<Pair<Long, Long>>()
            if (i == 0 && primaryCuts.isNotEmpty()) {
                var cursor = trimStart
                for (cut in primaryCuts) {
                    if (cut.endMs <= cursor || cut.startMs >= trimEnd) continue
                    val cs = max(cursor, cut.startMs)
                    val ce = min(trimEnd, cut.endMs)
                    if (cs - cursor >= 250L) ranges.add(cursor to cs)
                    cursor = max(cursor, ce)
                }
                if (trimEnd - cursor >= 250L) ranges.add(cursor to trimEnd)
                if (ranges.isEmpty()) ranges.add(trimStart to trimEnd)
            } else {
                ranges.add(trimStart to trimEnd)
            }

            for ((rStart, rEnd) in ranges) {
                val clipConfig = MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(rStart)
                    .setEndPositionMs(rEnd)
                    .build()
                val mediaItem = MediaItem.Builder()
                    .setUri(Uri.fromFile(File(safePath)))
                    .setClippingConfiguration(clipConfig)
                    .build()

                val vEffects = ArrayList<Effect>()
                val layoutMode = if (cropMode == "fill" || cropMode == "focus") {
                    Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
                } else {
                    Presentation.LAYOUT_SCALE_TO_FIT
                }
                vEffects.add(Presentation.createForWidthAndHeight(outW, outH, layoutMode))
                if (flipH) {
                    vEffects.add(ScaleAndRotateTransformation.Builder().setScale(-1f, 1f).build())
                }
                vEffects.add(globalRgbEffect)
                val aProcessors = ArrayList<AudioProcessor>()
                if (abs(speed - 1.0f) > 0.01f) {
                    vEffects.add(SpeedChangeEffect(speed))
                    aProcessors.add(SonicAudioProcessor().apply { setSpeed(speed); setPitch(1.0f) })
                }
                vEffects.add(OverlayEffect(listOf(overlay)))

                editedItems.add(
                    EditedMediaItem.Builder(mediaItem)
                        .setEffects(Effects(aProcessors, vEffects))
                        .build()
                )
            }
        }

        val audioSpec = spec.optJSONObject("audio")
        val bgmSource = audioSpec?.optString("bgmUrl", "")?.takeIf { it.isNotBlank() && it != "null" }
        val bgmVolDb = audioSpec?.optDouble("bgmVolumeDb", -18.0) ?: -18.0
        val duckBehindSpeech = audioSpec?.optBoolean("bgmDuckBehindSpeech", true) ?: true
        val effectiveBgmDb = if (duckBehindSpeech) bgmVolDb - 5.0 else bgmVolDb
        val sfxArr = audioSpec?.optJSONArray("sfx")

        val outFile = File(destPath)
        outFile.parentFile?.mkdirs()
        outFile.delete()

        val encoderFactory = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder()
                    .setBitrate(if (upscaleQuality == "uhd_2k") 10_000_000 else 6_000_000)
                    .build()
            )
            .build()

        val mainHandler = Handler(Looper.getMainLooper())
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

        // Resolve/download remote BGM & SFX audio off the main thread before starting Transformer.
        Thread {
            try {
                val sequences = ArrayList<EditedMediaItemSequence>()
                sequences.add(EditedMediaItemSequence.withAudioAndVideoFrom(editedItems))

                val bgmFile = resolveAudioFile(context, bgmSource)
                if (bgmFile != null) {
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

                if (sfxArr != null && sfxArr.length() > 0) {
                    val sfxBuilder = EditedMediaItemSequence.Builder(setOf(androidx.media3.common.C.TRACK_TYPE_AUDIO))
                    var cursorMs = 0L
                    val sfxEvents = (0 until sfxArr.length())
                        .mapNotNull { sfxArr.optJSONObject(it) }
                        .sortedBy { it.optLong("atMs", 0L) }
                    var addedSfx = false
                    for (se in sfxEvents) {
                        val sFile = resolveAudioFile(context, se.optString("url", "")) ?: continue
                        val atMs = remapTimestampMs(max(0L, se.optLong("atMs", 0L)), primaryCuts)
                        val gapMs = max(0L, atMs - cursorMs)
                        if (gapMs > 0L) sfxBuilder.addGap(gapMs * 1000L)
                        val sInfo = runCatching { MediaTools.getVideoInfo(sFile.absolutePath) }.getOrNull()
                        val sDurMs = ((sInfo?.get("durationMs") as? Number)?.toLong() ?: 800L).coerceAtLeast(100L)
                        val volDb = se.optDouble("volumeDb", -6.0)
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
                mainHandler.post {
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
                                            "width" to outW,
                                            "height" to outH,
                                        )
                                    )
                                )
                            }

                            override fun onError(comp: Composition, res: ExportResult, err: ExportException) {
                                finished = true
                                mainHandler.removeCallbacks(poll)
                                outFile.delete()
                                onDone(Result.failure(MediaEngineError("CAPTION_EXPORT_FAILED", err.message ?: "Local caption export failed")))
                            }
                        })
                        .build()

                    transformer.start(composition, outFile.absolutePath)
                    mainHandler.postDelayed(poll, 250L)
                }
            } catch (t: Throwable) {
                mainHandler.post {
                    outFile.delete()
                    onDone(Result.failure(MediaEngineError("CAPTION_EXPORT_FAILED", t.message ?: "Local caption export failed")))
                }
            }
        }.start()
    }
}
