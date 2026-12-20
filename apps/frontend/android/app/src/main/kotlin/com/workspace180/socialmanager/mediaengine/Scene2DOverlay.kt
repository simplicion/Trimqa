package com.workspace180.socialmanager.mediaengine

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.PorterDuff
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.core.graphics.PathParser
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.CanvasOverlay
import androidx.media3.effect.MatrixTransformation
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

// ---------------------------------------------------------------------------
// Data models & deterministic math mirroring packages/video-contracts/scene2d
// ---------------------------------------------------------------------------

data class IrKeyframe2D(
    val atMs: Long,
    val x: Double? = null,
    val y: Double? = null,
    val scaleX: Double? = null,
    val scaleY: Double? = null,
    val rotationDeg: Double? = null,
    val opacity: Double? = null,
    val progress: Double? = null,
    val easing: String = "easeOutCubic",
)

data class IrChartItem2D(val label: String, val value: Double, val displayValue: String?, val highlight: Boolean)
data class IrChecklistRow2D(val label: String, val detail: String?, val checked: Boolean, val atMs: Long?, val highlight: Boolean)

data class IrNode2D(
    val id: String,
    val type: String,
    val x: Double,
    val y: Double,
    val width: Double,
    val height: Double,
    val scaleX: Double,
    val scaleY: Double,
    val rotationDeg: Double,
    val opacity: Double,
    val startMs: Long,
    val endMs: Long?,
    val enter: String,
    val enterDurationMs: Long,
    val enterOffsetY: Double,
    val keyframes: List<IrKeyframe2D>,
    val fill: Int?,
    val stroke: Int?,
    val strokeWidthPx: Float,
    val radiusPx: Float,
    val shadowBlurPx: Float,
    val shadowColor: Int?,
    val pathData: String?,
    val viewBoxW: Float,
    val viewBoxH: Float,
    val sweepAngleDeg: Float,
    val drawProgress: Double,
    val x2: Double?,
    val y2: Double?,
    val text: String?,
    val subtext: String?,
    val fontFamily: String,
    val fontWeight: Int,
    val fontSizePx: Float,
    val align: String,
    val textColor: Int?,
    val accentColor: Int?,
    val fromValue: Double?,
    val toValue: Double?,
    val prefix: String,
    val suffix: String,
    val decimals: Int,
    val items: List<IrChartItem2D>,
    val points: List<Double>,
    val rows: List<IrChecklistRow2D>,
    val barsCount: Int,
    val kicker: String?,
    val children: List<IrNode2D>,
)

data class IrBackdrop2D(
    val mode: String,
    val primaryColor: Int,
    val secondaryColor: Int?,
    val accentColor: Int?,
    val glowX: Float,
    val glowY: Float,
    val glowRadius: Float,
    val gridSpacingPx: Float,
    val gridOpacity: Float,
)

data class IrVideoSlot2D(
    val layout: String,
    val splitRatio: Double,
    val dividerColor: Int?,
    val dividerWave: Boolean,
)

data class IrScene2D(
    val id: String,
    val startMs: Long,
    val endMs: Long,
    val templateId: String?,
    val role: String,
    val backdrop: IrBackdrop2D,
    val videoSlot: IrVideoSlot2D?,
    val nodes: List<IrNode2D>,
) {
    companion object {
        fun parseList(arr: JSONArray?): List<IrScene2D> {
            if (arr == null) return emptyList()
            return buildList {
                for (i in 0 until min(arr.length(), 60)) {
                    val o = arr.optJSONObject(i) ?: continue
                    add(parseOne(o))
                }
            }
        }

        private fun parseOne(o: JSONObject): IrScene2D {
            val bd = o.optJSONObject("backdrop")
            val backdrop = IrBackdrop2D(
                mode = bd?.optString("mode", "transparent") ?: "transparent",
                primaryColor = parseColor2D(bd?.optString("primaryColor")) ?: Color.BLACK,
                secondaryColor = parseColor2D(bd?.optString("secondaryColor")),
                accentColor = parseColor2D(bd?.optString("accentColor")),
                glowX = (bd?.optDouble("glowX", 0.5) ?: 0.5).toFloat().coerceIn(0f, 1f),
                glowY = (bd?.optDouble("glowY", 0.22) ?: 0.22).toFloat().coerceIn(0f, 1f),
                glowRadius = (bd?.optDouble("glowRadius", 0.65) ?: 0.65).toFloat().coerceIn(0.1f, 2f),
                gridSpacingPx = (bd?.optDouble("gridSpacingPx", 48.0) ?: 48.0).toFloat().coerceIn(16f, 160f),
                gridOpacity = (bd?.optDouble("gridOpacity", 0.08) ?: 0.08).toFloat().coerceIn(0f, 1f),
            )
            val vs = o.optJSONObject("videoSlot")
            val videoSlot = vs?.let {
                IrVideoSlot2D(
                    layout = it.optString("layout", "fullscreen"),
                    splitRatio = it.optDouble("splitRatio", 0.42).coerceIn(0.2, 0.8),
                    dividerColor = parseColor2D(it.optString("dividerColor")),
                    dividerWave = it.optBoolean("dividerWave", true),
                )
            }
            val nodesArr = o.optJSONArray("nodes") ?: JSONArray()
            val nodes = buildList {
                for (i in 0 until nodesArr.length()) {
                    nodesArr.optJSONObject(i)?.let { add(parseNode(it)) }
                }
            }
            return IrScene2D(
                id = o.optString("id", "scene"),
                startMs = o.optLong("startMs", 0L).coerceAtLeast(0L),
                endMs = o.optLong("endMs", 3000L).coerceAtLeast(1L),
                templateId = o.optString("templateId").takeIf { it.isNotBlank() && it != "null" },
                role = o.optString("role", "custom"),
                backdrop = backdrop,
                videoSlot = videoSlot,
                nodes = nodes,
            )
        }

        private fun parseNode(j: JSONObject): IrNode2D {
            val kfs = (j.optJSONArray("keyframes") ?: JSONArray()).let { arr ->
                buildList {
                    for (i in 0 until arr.length()) {
                        val k = arr.optJSONObject(i) ?: continue
                        fun optD(key: String) = if (k.has(key) && !k.isNull(key)) k.optDouble(key).takeIf { it.isFinite() } else null
                        add(
                            IrKeyframe2D(
                                atMs = k.optLong("atMs", 0L).coerceAtLeast(0L),
                                x = optD("x"),
                                y = optD("y"),
                                scaleX = optD("scaleX"),
                                scaleY = optD("scaleY"),
                                rotationDeg = optD("rotationDeg"),
                                opacity = optD("opacity"),
                                progress = optD("progress"),
                                easing = k.optString("easing", "easeOutCubic"),
                            ),
                        )
                    }
                }
            }
            val items = (j.optJSONArray("items") ?: JSONArray()).let { arr ->
                buildList {
                    for (i in 0 until arr.length()) {
                        val it = arr.optJSONObject(i) ?: continue
                        add(
                            IrChartItem2D(
                                label = it.optString("label", ""),
                                value = it.optDouble("value", 0.0),
                                displayValue = it.optString("displayValue").takeIf { s -> s.isNotEmpty() && s != "null" },
                                highlight = it.optBoolean("highlight", false),
                            ),
                        )
                    }
                }
            }
            val pts = (j.optJSONArray("points") ?: JSONArray()).let { arr ->
                buildList { for (i in 0 until arr.length()) add(arr.optDouble(i, 0.0)) }
            }
            val rows = (j.optJSONArray("rows") ?: JSONArray()).let { arr ->
                buildList {
                    for (i in 0 until arr.length()) {
                        val r = arr.optJSONObject(i) ?: continue
                        add(
                            IrChecklistRow2D(
                                label = r.optString("label", ""),
                                detail = r.optString("detail").takeIf { s -> s.isNotEmpty() && s != "null" },
                                checked = r.optBoolean("checked", true),
                                atMs = if (r.has("atMs") && !r.isNull("atMs")) r.optLong("atMs") else null,
                                highlight = r.optBoolean("highlight", false),
                            ),
                        )
                    }
                }
            }
            val kids = (j.optJSONArray("children") ?: JSONArray()).let { arr ->
                buildList {
                    for (i in 0 until arr.length()) {
                        arr.optJSONObject(i)?.let { add(parseNode(it)) }
                    }
                }
            }
            return IrNode2D(
                id = j.optString("id", "n"),
                type = j.optString("type", "rect"),
                x = j.optDouble("x", 0.5),
                y = j.optDouble("y", 0.5),
                width = j.optDouble("width", 0.8),
                height = j.optDouble("height", 0.18),
                scaleX = j.optDouble("scaleX", 1.0),
                scaleY = j.optDouble("scaleY", 1.0),
                rotationDeg = j.optDouble("rotationDeg", 0.0),
                opacity = j.optDouble("opacity", 1.0),
                startMs = j.optLong("startMs", 0L).coerceAtLeast(0L),
                endMs = if (j.has("endMs") && !j.isNull("endMs")) j.optLong("endMs") else null,
                enter = j.optString("enter", "easeOutCubic"),
                enterDurationMs = j.optLong("enterDurationMs", 360L).coerceAtLeast(1L),
                enterOffsetY = j.optDouble("enterOffsetY", 0.03),
                keyframes = kfs,
                fill = parseColor2D(j.optString("fill")),
                stroke = parseColor2D(j.optString("stroke")),
                strokeWidthPx = j.optDouble("strokeWidthPx", 0.0).toFloat(),
                radiusPx = j.optDouble("radiusPx", 0.0).toFloat(),
                shadowBlurPx = j.optDouble("shadowBlurPx", 0.0).toFloat(),
                shadowColor = parseColor2D(j.optString("shadowColor")),
                pathData = j.optString("pathData").takeIf { it.isNotBlank() && it != "null" },
                viewBoxW = j.optDouble("viewBoxWidth", 100.0).toFloat().coerceAtLeast(1f),
                viewBoxH = j.optDouble("viewBoxHeight", 100.0).toFloat().coerceAtLeast(1f),
                sweepAngleDeg = j.optDouble("sweepAngleDeg", 270.0).toFloat(),
                drawProgress = j.optDouble("drawProgress", 1.0),
                x2 = if (j.has("x2") && !j.isNull("x2")) j.optDouble("x2") else null,
                y2 = if (j.has("y2") && !j.isNull("y2")) j.optDouble("y2") else null,
                text = j.optString("text").takeIf { it.isNotEmpty() && it != "null" },
                subtext = j.optString("subtext").takeIf { it.isNotEmpty() && it != "null" },
                fontFamily = j.optString("fontFamily", "Inter"),
                fontWeight = j.optInt("fontWeight", 700),
                fontSizePx = j.optDouble("fontSizePx", 44.0).toFloat(),
                align = j.optString("align", "center"),
                textColor = parseColor2D(j.optString("textColor")),
                accentColor = parseColor2D(j.optString("accentColor")),
                fromValue = if (j.has("fromValue") && !j.isNull("fromValue")) j.optDouble("fromValue") else null,
                toValue = if (j.has("toValue") && !j.isNull("toValue")) j.optDouble("toValue") else null,
                prefix = j.optString("prefix", "").let { if (it == "null") "" else it },
                suffix = j.optString("suffix", "").let { if (it == "null") "" else it },
                decimals = j.optInt("decimals", 0).coerceIn(0, 4),
                items = items,
                points = pts,
                rows = rows,
                barsCount = j.optInt("barsCount", 20).coerceIn(4, 48),
                kicker = j.optString("kicker").takeIf { it.isNotBlank() && it != "null" },
                children = kids,
            )
        }
    }
}

fun parseColor2D(raw: String?): Int? {
    if (raw.isNullOrBlank() || raw == "null") return null
    val s = raw.trim()
    return try {
        if (s.startsWith("#")) {
            val hex = s.substring(1)
            when (hex.length) {
                6 -> (0xFF000000L or hex.toLong(16)).toInt()
                8 -> {
                    // CSS #RRGGBBAA -> Android ARGB
                    val rgb = hex.substring(0, 6).toLong(16)
                    val aa = hex.substring(6, 8).toLong(16)
                    ((aa shl 24) or rgb).toInt()
                }
                else -> null
            }
        } else if (s.startsWith("rgba(") || s.startsWith("rgb(")) {
            val inner = s.substring(s.indexOf('(') + 1, s.lastIndexOf(')'))
            val p = inner.split(",").map { it.trim() }
            if (p.size >= 3) {
                val r = p[0].toDouble().roundToInt().coerceIn(0, 255)
                val g = p[1].toDouble().roundToInt().coerceIn(0, 255)
                val b = p[2].toDouble().roundToInt().coerceIn(0, 255)
                val a = if (p.size >= 4) (p[3].toDouble().coerceIn(0.0, 1.0) * 255).roundToInt().coerceIn(0, 255) else 255
                (a shl 24) or (r shl 16) or (g shl 8) or b
            } else null
        } else null
    } catch (_: Exception) {
        null
    }
}

object Scene2DEasing {
    fun spring(tNorm: Double, stiffness: Double = 220.0, damping: Double = 20.0): Double {
        val t = tNorm.coerceIn(0.0, 1.0)
        if (t <= 0.0) return 0.0
        if (t >= 1.0) return 1.0
        val omega = sqrt(max(1.0, stiffness))
        val zeta = (damping / (2.0 * omega)).coerceIn(0.25, 1.5)
        val wd = omega * sqrt(max(0.01, 1.0 - zeta * zeta))
        fun evalAt(s: Double) = 1.0 - exp(-zeta * omega * s) * (cos(wd * s) + ((zeta * omega) / wd) * sin(wd * s))
        val end = evalAt(0.72)
        return if (end != 0.0) evalAt(t * 0.72) / end else evalAt(t * 0.72)
    }

    fun eval(tRaw: Double, curve: String): Double {
        val t = tRaw.coerceIn(0.0, 1.0)
        return when (curve) {
            "linear" -> t
            "easeInQuad" -> t * t
            "easeInOutCubic" -> if (t < 0.5) 4 * t * t * t else 1 - (-2 * t + 2).pow(3.0) / 2.0
            "easeOutBack" -> {
                val c1 = 1.70158
                val c3 = c1 + 1.0
                1.0 + c3 * (t - 1.0).pow(3.0) + c1 * (t - 1.0).pow(2.0)
            }
            "spring" -> spring(t)
            else -> 1.0 - (1.0 - t).pow(3.0)
        }
    }
}

/**
 * Repositions & scales main video when an active Scene2D specifies `videoSlot.layout = split_bottom` or `split_top`,
 * so talking-head footage aligns cleanly in the bottom ~59% below animated 2D split panels.
 */
@UnstableApi
class SplitScreenVideoTransform(private val scenes: List<IrScene2D>) : MatrixTransformation {
    override fun getMatrix(presentationTimeUs: Long): Matrix {
        val m = Matrix()
        val tMs = presentationTimeUs / 1000.0
        val sc = scenes.firstOrNull { tMs >= it.startMs && tMs < it.endMs } ?: return m
        val slot = sc.videoSlot ?: return m
        when (slot.layout) {
            "split_bottom" -> {
                // Shift frame downward into lower region while zooming slightly so face stays framed cleanly
                val shiftY = -slot.splitRatio.toFloat() * 0.78f
                m.setScale(0.92f, 0.92f, 0f, -0.35f)
                m.postTranslate(0f, shiftY)
            }
            "split_top" -> {
                val shiftY = (1.0f - slot.splitRatio.toFloat()) * 0.78f
                m.setScale(0.92f, 0.92f, 0f, 0.35f)
                m.postTranslate(0f, shiftY)
            }
        }
        return m
    }

    override fun isNoOp(inputWidth: Int, inputHeight: Int): Boolean =
        scenes.none { it.videoSlot?.layout == "split_bottom" || it.videoSlot?.layout == "split_top" }
}

/**
 * GPU-accelerated deterministic 2D Motion Graphics CanvasOverlay rendered directly per Media3 output frame.
 * Pre-allocates Paint/Path/RectF instances so export causes zero per-frame GC allocation jitter.
 */
@UnstableApi
class Scene2DOverlay(
    private val scenes: List<IrScene2D>,
    private val typefaceFor: (String, Int) -> Typeface,
) : CanvasOverlay(/* useInputFrameSize= */ true) {
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val rectF = RectF()
    private val workPath = Path()
    private val measure = PathMeasure()
    private val svgCache = HashMap<String, Path>()

    override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
        canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        val w = canvas.width.toFloat()
        val h = canvas.height.toFloat()
        if (w <= 0f || h <= 0f) return
        val tMs = presentationTimeUs / 1000.0
        val active = scenes.firstOrNull { tMs >= it.startMs && tMs < it.endMs } ?: return
        val sceneRelMs = (tMs - active.startMs).roundToInt().toLong()
        val sceneDur = max(1L, active.endMs - active.startMs)
        val scalePx = w / 1080f

        drawBackdrop(canvas, w, h, active, scalePx)
        drawSplitWave(canvas, w, h, active, scalePx)

        for (node in active.nodes) {
            drawNode(canvas, w, h, scalePx, node, sceneRelMs, sceneDur)
        }
    }

    private fun drawBackdrop(canvas: Canvas, w: Float, h: Float, sc: IrScene2D, scalePx: Float) {
        val bd = sc.backdrop
        if (bd.mode == "transparent") return
        val slot = sc.videoSlot
        val isSplitBottom = slot?.layout == "split_bottom"
        val isSplitTop = slot?.layout == "split_top"
        val saved = canvas.save()
        if (isSplitBottom && slot != null) canvas.clipRect(0f, 0f, w, h * slot.splitRatio.toFloat())
        if (isSplitTop && slot != null) canvas.clipRect(0f, h * slot.splitRatio.toFloat(), w, h)

        fillPaint.shader = null
        fillPaint.color = bd.primaryColor
        canvas.drawRect(0f, 0f, w, h, fillPaint)

        when (bd.mode) {
            "linearGradient" -> {
                val c2 = bd.secondaryColor ?: bd.primaryColor
                fillPaint.shader = LinearGradient(0f, 0f, 0f, h, bd.primaryColor, c2, Shader.TileMode.CLAMP)
                canvas.drawRect(0f, 0f, w, h, fillPaint)
                fillPaint.shader = null
            }
            "radialGlow" -> {
                val glowCol = bd.accentColor ?: bd.secondaryColor ?: 0x44E86A33
                val gAlpha = (glowCol and 0x00FFFFFF) or 0x36000000
                fillPaint.shader = RadialGradient(
                    w * bd.glowX,
                    h * bd.glowY,
                    w * bd.glowRadius,
                    intArrayOf(gAlpha, Color.TRANSPARENT),
                    floatArrayOf(0f, 1f),
                    Shader.TileMode.CLAMP,
                )
                canvas.drawRect(0f, 0f, w, h, fillPaint)
                fillPaint.shader = null
            }
            "dotGrid" -> {
                val step = max(16f, bd.gridSpacingPx * scalePx)
                val gridCol = bd.accentColor ?: 0xFFFFFFFF.toInt()
                fillPaint.color = (gridCol and 0x00FFFFFF) or ((bd.gridOpacity * 255).roundToInt().coerceIn(8, 255) shl 24)
                var gx = step
                while (gx < w) {
                    var gy = step
                    while (gy < h) {
                        canvas.drawCircle(gx, gy, 1.8f * scalePx, fillPaint)
                        gy += step
                    }
                    gx += step
                }
            }
            "lineGrid" -> {
                val step = max(20f, bd.gridSpacingPx * scalePx)
                val gridCol = bd.accentColor ?: 0xFFFFFFFF.toInt()
                strokePaint.color = (gridCol and 0x00FFFFFF) or ((bd.gridOpacity * 255).roundToInt().coerceIn(8, 255) shl 24)
                strokePaint.strokeWidth = max(1f, 1f * scalePx)
                strokePaint.pathEffect = null
                var gx = step
                while (gx < w) {
                    canvas.drawLine(gx, 0f, gx, h, strokePaint)
                    gx += step
                }
                var gy = step
                while (gy < h) {
                    canvas.drawLine(0f, gy, w, gy, strokePaint)
                    gy += step
                }
            }
        }
        canvas.restoreToCount(saved)
    }

    private fun drawSplitWave(canvas: Canvas, w: Float, h: Float, sc: IrScene2D, scalePx: Float) {
        val slot = sc.videoSlot ?: return
        if (slot.layout != "split_bottom" && slot.layout != "split_top") return
        val y = (h * slot.splitRatio).toFloat()
        workPath.reset()
        if (slot.dividerWave) {
            workPath.moveTo(0f, y)
            workPath.cubicTo(w * 0.25f, y - 16f * scalePx, w * 0.65f, y + 16f * scalePx, w, y)
        } else {
            workPath.moveTo(0f, y)
            workPath.lineTo(w, y)
        }
        strokePaint.color = slot.dividerColor ?: Color.WHITE
        strokePaint.strokeWidth = 5f * scalePx
        strokePaint.pathEffect = null
        canvas.drawPath(workPath, strokePaint)
    }

    private fun drawNode(
        canvas: Canvas,
        cw: Float,
        ch: Float,
        scalePx: Float,
        node: IrNode2D,
        sceneRelMs: Long,
        sceneDurMs: Long,
    ) {
        val end = node.endMs ?: sceneDurMs
        if (sceneRelMs < node.startMs || sceneRelMs >= end) return
        val localMs = sceneRelMs - node.startMs
        val rawEnter = (localMs.toDouble() / node.enterDurationMs).coerceIn(0.0, 1.0)
        val eEnter = Scene2DEasing.eval(rawEnter, node.enter)

        fun interp(base: Double, pick: (IrKeyframe2D) -> Double?): Double {
            val ks = node.keyframes.filter { pick(it) != null }.sortedBy { it.atMs }
            if (ks.isEmpty()) return base
            if (localMs <= ks.first().atMs) return pick(ks.first())!!
            if (localMs >= ks.last().atMs) return pick(ks.last())!!
            for (i in 0 until ks.size - 1) {
                val a = ks[i]
                val b = ks[i + 1]
                if (localMs in a.atMs..b.atMs) {
                    val span = max(1L, b.atMs - a.atMs).toDouble()
                    val eased = Scene2DEasing.eval((localMs - a.atMs) / span, b.easing)
                    val va = pick(a)!!
                    val vb = pick(b)!!
                    return va + (vb - va) * eased
                }
            }
            return base
        }

        val cx = (interp(node.x) { it.x } * cw).toFloat()
        val cy = ((interp(node.y) { it.y } + (1.0 - eEnter) * node.enterOffsetY) * ch).toFloat()
        val sx = (interp(node.scaleX) { it.scaleX } * (0.94 + 0.06 * eEnter)).toFloat()
        val sy = (interp(node.scaleY) { it.scaleY } * (0.94 + 0.06 * eEnter)).toFloat()
        val rot = interp(node.rotationDeg) { it.rotationDeg }.toFloat()
        val alpha = (interp(node.opacity) { it.opacity } * min(1.0, rawEnter * 1.35)).coerceIn(0.0, 1.0)
        if (alpha <= 0.01) return
        val progress = interp(eEnter) { it.progress }.coerceIn(0.0, 1.0)
        val alphaInt = (alpha * 255).roundToInt()

        val bw = (node.width * cw).toFloat()
        val bh = (node.height * ch).toFloat()

        canvas.save()
        canvas.translate(cx, cy)
        if (rot != 0f) canvas.rotate(rot)
        if (sx != 1f || sy != 1f) canvas.scale(sx, sy)

        when (node.type) {
            "group" -> {
                for (kid in node.children) drawNode(canvas, cw, ch, scalePx, kid, sceneRelMs, sceneDurMs)
            }
            "rect", "card" -> {
                rectF.set(-bw / 2f, -bh / 2f, bw / 2f, bh / 2f)
                val rad = node.radiusPx * scalePx
                node.fill?.let {
                    fillPaint.shader = null
                    fillPaint.color = withAlpha(it, alphaInt)
                    if (node.shadowBlurPx > 0f && node.shadowColor != null) {
                        fillPaint.setShadowLayer(node.shadowBlurPx * scalePx, 0f, 8f * scalePx, withAlpha(node.shadowColor, alphaInt))
                    } else fillPaint.clearShadowLayer()
                    canvas.drawRoundRect(rectF, rad, rad, fillPaint)
                    fillPaint.clearShadowLayer()
                }
                if (node.stroke != null && node.strokeWidthPx > 0f) {
                    strokePaint.color = withAlpha(node.stroke, alphaInt)
                    strokePaint.strokeWidth = node.strokeWidthPx * scalePx
                    strokePaint.pathEffect = null
                    canvas.drawRoundRect(rectF, rad, rad, strokePaint)
                }
            }
            "pillBadge" -> {
                rectF.set(-bw / 2f, -bh / 2f, bw / 2f, bh / 2f)
                val rad = if (node.radiusPx > 0f) min(bh / 2f, node.radiusPx * scalePx) else 0f
                fillPaint.shader = null
                fillPaint.color = withAlpha(node.fill ?: 0xFF18181B.toInt(), alphaInt)
                canvas.drawRoundRect(rectF, rad, rad, fillPaint)
                if (node.stroke != null && node.strokeWidthPx > 0f) {
                    strokePaint.color = withAlpha(node.stroke, alphaInt)
                    strokePaint.strokeWidth = node.strokeWidthPx * scalePx
                    strokePaint.pathEffect = null
                    canvas.drawRoundRect(rectF, rad, rad, strokePaint)
                }
                node.text?.let { txt ->
                    drawCenteredSingleLine(canvas, txt, node, scalePx, alphaInt)
                }
            }
            "circle", "ring", "arc" -> {
                val r = min(bw, bh) / 2f
                if (node.type == "circle") {
                    node.fill?.let {
                        fillPaint.shader = null
                        fillPaint.color = withAlpha(it, alphaInt)
                        canvas.drawCircle(0f, 0f, r, fillPaint)
                    }
                    if (node.stroke != null && node.strokeWidthPx > 0f) {
                        strokePaint.color = withAlpha(node.stroke, alphaInt)
                        strokePaint.strokeWidth = node.strokeWidthPx * scalePx
                        strokePaint.pathEffect = null
                        canvas.drawCircle(0f, 0f, r, strokePaint)
                    }
                } else {
                    rectF.set(-r, -r, r, r)
                    strokePaint.color = withAlpha(node.stroke ?: node.accentColor ?: 0xFF3B82F6.toInt(), alphaInt)
                    strokePaint.strokeWidth = max(4f * scalePx, node.strokeWidthPx * scalePx)
                    strokePaint.pathEffect = null
                    val sweep = (if (node.type == "ring") 360f else node.sweepAngleDeg) * progress.toFloat()
                    canvas.drawArc(rectF, -90f, sweep, false, strokePaint)
                }
            }
            "svgPath" -> {
                node.pathData?.let { d ->
                    val basePath = svgCache.getOrPut(d) {
                        try { PathParser.createPathFromPathData(d) } catch (_: Exception) { Path() }
                    }
                    val m = Matrix()
                    m.setScale(bw / node.viewBoxW, bh / node.viewBoxH)
                    m.postTranslate(-bw / 2f, -bh / 2f)
                    basePath.transform(m, workPath)

                    if (node.fill != null) {
                        fillPaint.shader = null
                        fillPaint.color = withAlpha(node.fill, alphaInt)
                        canvas.drawPath(workPath, fillPaint)
                    }
                    if (node.stroke != null || node.strokeWidthPx > 0f) {
                        measure.setPath(workPath, false)
                        val partial = Path()
                        measure.getSegment(0f, measure.length * progress.toFloat(), partial, true)
                        strokePaint.color = withAlpha(node.stroke ?: 0xFFFFFFFF.toInt(), alphaInt)
                        strokePaint.strokeWidth = max(2f * scalePx, node.strokeWidthPx * scalePx)
                        strokePaint.pathEffect = null
                        canvas.drawPath(partial, strokePaint)
                    }
                }
            }
            "line", "arrow" -> {
                val tx = ((node.x2 ?: (node.x + node.width)) - node.x).toFloat() * cw
                val ty = ((node.y2 ?: node.y) - node.y).toFloat() * ch
                val ex = tx * progress.toFloat()
                val ey = ty * progress.toFloat()
                strokePaint.color = withAlpha(node.stroke ?: node.accentColor ?: Color.WHITE, alphaInt)
                strokePaint.strokeWidth = max(3f * scalePx, node.strokeWidthPx * scalePx)
                strokePaint.pathEffect = null
                canvas.drawLine(0f, 0f, ex, ey, strokePaint)
                if (node.type == "arrow" && progress > 0.25) {
                    val ang = atan2(ey.toDouble(), ex.toDouble())
                    val head = 18f * scalePx
                    val a1 = ang - 0.5
                    val a2 = ang + 0.5
                    canvas.drawLine(ex, ey, ex - (head * cos(a1)).toFloat(), ey - (head * sin(a1)).toFloat(), strokePaint)
                    canvas.drawLine(ex, ey, ex - (head * cos(a2)).toFloat(), ey - (head * sin(a2)).toFloat(), strokePaint)
                }
            }
            "text" -> {
                node.text?.let { txt -> drawWrappedText(canvas, txt, bw, node, scalePx, alphaInt) }
            }
            "typewriter" -> {
                rectF.set(-bw / 2f, -bh / 2f, bw / 2f, bh / 2f)
                val rad = node.radiusPx * scalePx
                node.fill?.let {
                    fillPaint.shader = null
                    fillPaint.color = withAlpha(it, alphaInt)
                    canvas.drawRoundRect(rectF, rad, rad, fillPaint)
                }
                if (node.stroke != null && node.strokeWidthPx > 0f) {
                    strokePaint.color = withAlpha(node.stroke, alphaInt)
                    strokePaint.strokeWidth = node.strokeWidthPx * scalePx
                    strokePaint.pathEffect = null
                    canvas.drawRoundRect(rectF, rad, rad, strokePaint)
                }
                val full = node.text ?: ""
                val count = (full.length * progress).roundToInt().coerceIn(0, full.length)
                val shown = full.substring(0, count) + (if (count < full.length && (localMs / 250L) % 2L == 0L) "|" else "")
                drawCenteredSingleLine(canvas, shown, node, scalePx, alphaInt)
            }
            "counter" -> {
                val from = node.fromValue ?: 0.0
                val to = node.toValue ?: 100.0
                val cur = from + (to - from) * progress
                val numStr = if (node.decimals > 0) "%.${node.decimals}f".format(cur) else "${cur.roundToInt()}"
                val label = "${node.prefix}$numStr${node.suffix}"
                textPaint.typeface = typefaceFor(node.fontFamily, node.fontWeight)
                textPaint.textSize = node.fontSizePx * scalePx
                textPaint.color = withAlpha(node.textColor ?: node.accentColor ?: Color.WHITE, alphaInt)
                textPaint.textAlign = Paint.Align.CENTER
                val fm = textPaint.fontMetrics
                val mainY = if (node.subtext != null) -14f * scalePx else -(fm.ascent + fm.descent) / 2f
                canvas.drawText(label, 0f, mainY, textPaint)
                node.subtext?.let { sub ->
                    textPaint.typeface = typefaceFor("Inter", 600)
                    textPaint.textSize = 24f * scalePx
                    textPaint.color = withAlpha(node.textColor ?: 0xFFA1A1AA.toInt(), (alphaInt * 0.85).roundToInt())
                    canvas.drawText(sub, 0f, mainY + 40f * scalePx, textPaint)
                }
            }
            "barChart" -> {
                drawBarChart(canvas, bw, bh, scalePx, node, progress, alphaInt)
            }
            "lineChart" -> {
                drawLineChart(canvas, bw, bh, scalePx, node, progress, alphaInt)
            }
            "checklist" -> {
                drawChecklist(canvas, bw, bh, scalePx, node, localMs, alphaInt)
            }
            "flowchart" -> {
                drawFlowchart(canvas, bw, bh, scalePx, node, localMs, alphaInt)
            }
            "cubicWave" -> {
                drawCubicWave(canvas, bw, bh, scalePx, node, progress, alphaInt)
            }
            "waveform" -> {
                val n = node.barsCount
                val gap = bw / (n * 1.8f)
                val barW = max(3f * scalePx, gap * 0.8f)
                val startX = -bw / 2f + barW / 2f
                val tSec = localMs / 1000.0
                fillPaint.shader = null
                fillPaint.color = withAlpha(node.accentColor ?: Color.WHITE, alphaInt)
                for (i in 0 until n) {
                    val phase = i * 0.55 + tSec * 5.2
                    val norm = 0.25 + 0.75 * absSin(phase)
                    val hBar = (bh * norm * progress).toFloat().coerceAtLeast(6f * scalePx)
                    val bx = startX + i * ((bw - barW) / max(1, n - 1))
                    rectF.set(bx - barW / 2f, -hBar / 2f, bx + barW / 2f, hBar / 2f)
                    canvas.drawRoundRect(rectF, barW / 2f, barW / 2f, fillPaint)
                }
            }
        }
        canvas.restore()
    }

    private fun absSin(x: Double): Double = kotlin.math.abs(sin(x))

    private fun drawBarChart(canvas: Canvas, bw: Float, bh: Float, scalePx: Float, node: IrNode2D, progress: Double, alphaInt: Int) {
        val items = node.items
        if (items.isEmpty()) return
        val maxVal = max(1.0, items.maxOf { it.value })
        val count = items.size
        val slotW = bw / count
        val barW = slotW * 0.54f
        val topPad = 48f * scalePx
        val bottomPad = 44f * scalePx
        val usableH = max(24f, bh - topPad - bottomPad)
        val rad = min(14f * scalePx, node.radiusPx * scalePx)

        items.forEachIndexed { idx, item ->
            val ratio = (item.value / maxVal).coerceIn(0.05, 1.0)
            val animH = (usableH * ratio * progress).toFloat()
            val cx = -bw / 2f + slotW * (idx + 0.5f)
            val bottomY = bh / 2f - bottomPad
            rectF.set(cx - barW / 2f, bottomY - animH, cx + barW / 2f, bottomY)
            fillPaint.shader = null
            fillPaint.color = withAlpha(
                if (item.highlight) (node.accentColor ?: 0xFF3B82F6.toInt()) else (node.fill ?: 0xFF334155.toInt()),
                alphaInt,
            )
            canvas.drawRoundRect(rectF, rad, rad, fillPaint)

            textPaint.typeface = typefaceFor("Inter", 600)
            textPaint.textSize = 22f * scalePx
            textPaint.textAlign = Paint.Align.CENTER
            textPaint.color = withAlpha(node.textColor ?: 0xFFA1A1AA.toInt(), alphaInt)
            canvas.drawText(item.label, cx, bottomY + 28f * scalePx, textPaint)

            item.displayValue?.let { dv ->
                if (progress > 0.6) {
                    textPaint.typeface = typefaceFor("Inter", 700)
                    textPaint.color = withAlpha(if (item.highlight) (node.accentColor ?: Color.WHITE) else (node.textColor ?: Color.WHITE), alphaInt)
                    canvas.drawText(dv, cx, bottomY - animH - 10f * scalePx, textPaint)
                }
            }
        }
    }

    private fun drawLineChart(canvas: Canvas, bw: Float, bh: Float, scalePx: Float, node: IrNode2D, progress: Double, alphaInt: Int) {
        rectF.set(-bw / 2f, -bh / 2f, bw / 2f, bh / 2f)
        val rad = max(10f * scalePx, node.radiusPx * scalePx)
        node.fill?.let {
            fillPaint.shader = null
            fillPaint.color = withAlpha(it, alphaInt)
            canvas.drawRoundRect(rectF, rad, rad, fillPaint)
        }
        if (node.stroke != null && node.strokeWidthPx > 0f) {
            strokePaint.color = withAlpha(node.stroke, alphaInt)
            strokePaint.strokeWidth = max(1f * scalePx, node.strokeWidthPx * scalePx)
            strokePaint.pathEffect = null
            canvas.drawRoundRect(rectF, rad, rad, strokePaint)
        }
        val pts = node.points
        if (pts.size < 2) return
        val padX = 34f * scalePx
        val padY = 28f * scalePx
        val uw = max(20f, bw - padX * 2)
        val uh = max(20f, bh - padY * 2)
        val leftX = -bw / 2f + padX
        val bottomY = bh / 2f - padY

        // Subtle horizontal baseline guides
        strokePaint.color = withAlpha(node.textColor ?: 0xFFA1A1AA.toInt(), (alphaInt * 0.14).roundToInt())
        strokePaint.strokeWidth = max(1f, 1.5f * scalePx)
        strokePaint.pathEffect = null
        for (g in 0..2) {
            val gy = bottomY - (uh * g / 2f)
            canvas.drawLine(leftX, gy, leftX + uw, gy, strokePaint)
        }

        val maxV = pts.max()
        val minV = pts.min()
        val span = max(1e-3, maxV - minV)
        workPath.reset()
        var lastPx = leftX
        var lastPy = bottomY
        pts.forEachIndexed { i, v ->
            val px = leftX + (i.toFloat() / (pts.size - 1)) * uw
            val normY = ((v - minV) / span).toFloat()
            val py = bottomY - normY * uh
            if (i == 0) workPath.moveTo(px, py) else workPath.lineTo(px, py)
            lastPx = px
            lastPy = py
        }
        measure.setPath(workPath, false)
        val targetLen = measure.length * progress.toFloat()
        val seg = Path()
        measure.getSegment(0f, targetLen, seg, true)

        val accent = node.accentColor ?: 0xFF3B82F6.toInt()
        // Translucent gradient under the progressive curve
        val pos = FloatArray(2)
        if (measure.getPosTan(targetLen, pos, null)) {
            lastPx = pos[0]
            lastPy = pos[1]
        }
        val area = Path(seg)
        area.lineTo(lastPx, bottomY)
        area.lineTo(leftX, bottomY)
        area.close()
        fillPaint.shader = LinearGradient(
            0f,
            bottomY - uh,
            0f,
            bottomY,
            withAlpha(accent, (alphaInt * 0.28).roundToInt()),
            withAlpha(accent, 0),
            Shader.TileMode.CLAMP,
        )
        canvas.drawPath(area, fillPaint)
        fillPaint.shader = null

        strokePaint.color = withAlpha(accent, alphaInt)
        strokePaint.strokeWidth = max(4f * scalePx, node.strokeWidthPx * scalePx)
        strokePaint.pathEffect = null
        canvas.drawPath(seg, strokePaint)

        // Glowing leading endpoint dot
        fillPaint.color = withAlpha(accent, (alphaInt * 0.25).roundToInt())
        canvas.drawCircle(lastPx, lastPy, 13f * scalePx, fillPaint)
        fillPaint.color = withAlpha(accent, alphaInt)
        canvas.drawCircle(lastPx, lastPy, 6.5f * scalePx, fillPaint)
    }

    private fun drawChecklist(canvas: Canvas, bw: Float, bh: Float, scalePx: Float, node: IrNode2D, localMs: Long, alphaInt: Int) {
        rectF.set(-bw / 2f, -bh / 2f, bw / 2f, bh / 2f)
        val rad = node.radiusPx * scalePx
        node.fill?.let {
            fillPaint.shader = null
            fillPaint.color = withAlpha(it, alphaInt)
            canvas.drawRoundRect(rectF, rad, rad, fillPaint)
        }
        if (node.stroke != null && node.strokeWidthPx > 0f) {
            strokePaint.color = withAlpha(node.stroke, alphaInt)
            strokePaint.strokeWidth = node.strokeWidthPx * scalePx
            strokePaint.pathEffect = null
            canvas.drawRoundRect(rectF, rad, rad, strokePaint)
        }
        val pad = 34f * scalePx
        var yCursor = -bh / 2f + pad + 26f * scalePx
        node.kicker?.let { k ->
            textPaint.typeface = typefaceFor("Inter", 800)
            textPaint.textSize = 24f * scalePx
            textPaint.textAlign = Paint.Align.LEFT
            textPaint.color = withAlpha(node.accentColor ?: 0xFF3B82F6.toInt(), alphaInt)
            canvas.drawText(k.uppercase(), -bw / 2f + pad, yCursor, textPaint)
            yCursor += 44f * scalePx
        }
        val rows = node.rows
        val rowStep = ((bh - (yCursor + bh / 2f) - pad) / max(1, rows.size)).coerceAtLeast(52f * scalePx)
        val labelMaxW = max(40, (bw - pad * 2 - 60f * scalePx).roundToInt())
        rows.forEachIndexed { idx, row ->
            val trigger = row.atMs ?: (160L + idx * 380L)
            if (localMs < trigger) return@forEachIndexed
            val rowAnim = Scene2DEasing.eval(((localMs - trigger) / 280.0).coerceIn(0.0, 1.0), "easeOutBack")
            val ra = (alphaInt * min(1.0, rowAnim * 1.4)).roundToInt()
            val dotX = -bw / 2f + pad + 18f * scalePx
            val dotY = yCursor + 8f * scalePx
            fillPaint.shader = null
            fillPaint.color = withAlpha(if (row.highlight) (node.accentColor ?: 0xFF10B981.toInt()) else (node.accentColor ?: 0xFF3B82F6.toInt()), ra)
            canvas.drawCircle(dotX, dotY, (16f * scalePx * rowAnim).toFloat(), fillPaint)

            strokePaint.color = withAlpha(Color.WHITE, ra)
            strokePaint.strokeWidth = 3.5f * scalePx
            canvas.drawLine(dotX - 6f * scalePx, dotY, dotX - 1f * scalePx, dotY + 5f * scalePx, strokePaint)
            canvas.drawLine(dotX - 1f * scalePx, dotY + 5f * scalePx, dotX + 7f * scalePx, dotY - 5f * scalePx, strokePaint)

            textPaint.typeface = typefaceFor(node.fontFamily, if (row.highlight) 700 else 500)
            textPaint.textSize = (node.fontSizePx * scalePx).coerceIn(22f * scalePx, 32f * scalePx)
            textPaint.textAlign = Paint.Align.LEFT
            textPaint.color = withAlpha(node.textColor ?: Color.WHITE, ra)
            val rowLayout = StaticLayout.Builder.obtain(row.label, 0, row.label.length, textPaint, labelMaxW)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setMaxLines(2)
                .build()
            canvas.save()
            canvas.translate(dotX + 34f * scalePx, dotY - rowLayout.height / 2f)
            rowLayout.draw(canvas)
            canvas.restore()
            yCursor += rowStep
        }
    }

    private fun drawCubicWave(canvas: Canvas, bw: Float, bh: Float, scalePx: Float, node: IrNode2D, progress: Double, alphaInt: Int) {
        val cycles = 3
        val segW = bw / cycles
        val amp = max(4f * scalePx, bh * 0.45f)
        workPath.reset()
        workPath.moveTo(-bw / 2f, 0f)
        for (c in 0 until cycles) {
            val x0 = -bw / 2f + c * segW
            workPath.cubicTo(
                x0 + segW * 0.25f, -amp,
                x0 + segW * 0.75f, amp,
                x0 + segW, 0f,
            )
        }
        measure.setPath(workPath, false)
        val seg = Path()
        measure.getSegment(0f, measure.length * progress.toFloat(), seg, true)
        strokePaint.color = withAlpha(node.stroke ?: node.accentColor ?: 0xFF3B82F6.toInt(), alphaInt)
        strokePaint.strokeWidth = max(3f * scalePx, node.strokeWidthPx * scalePx)
        strokePaint.pathEffect = null
        canvas.drawPath(seg, strokePaint)
    }

    private fun drawFlowchart(canvas: Canvas, bw: Float, bh: Float, scalePx: Float, node: IrNode2D, localMs: Long, alphaInt: Int) {
        val rows = node.rows
        if (rows.isEmpty()) return
        val gapY = 26f * scalePx
        val pad = 16f * scalePx
        val boxH = max(44f * scalePx, (bh - pad * 2 - gapY * max(0, rows.size - 1)) / rows.size)
        val boxW = max(120f * scalePx, bw - pad * 2)
        val rad = max(10f * scalePx, node.radiusPx * scalePx)
        val textMaxW = max(40, (boxW - 28f * scalePx).roundToInt())

        rows.forEachIndexed { idx, row ->
            val trigger = row.atMs ?: (idx * 280L)
            if (localMs < trigger) return@forEachIndexed
            val anim = Scene2DEasing.eval(((localMs - trigger) / 300.0).coerceIn(0.0, 1.0), "easeOutBack")
            val ra = (alphaInt * min(1.0, anim * 1.4)).roundToInt()
            val cy = -bh / 2f + pad + idx * (boxH + gapY) + boxH / 2f
            rectF.set(-boxW / 2f, cy - boxH / 2f, boxW / 2f, cy + boxH / 2f)

            fillPaint.shader = null
            fillPaint.color = withAlpha(node.fill ?: 0xFF18181B.toInt(), ra)
            canvas.drawRoundRect(rectF, rad, rad, fillPaint)

            strokePaint.color = withAlpha(if (row.highlight) (node.accentColor ?: 0xFF10B981.toInt()) else (node.stroke ?: 0xFF34343B.toInt()), ra)
            strokePaint.strokeWidth = max(2f * scalePx, node.strokeWidthPx * scalePx)
            strokePaint.pathEffect = null
            canvas.drawRoundRect(rectF, rad, rad, strokePaint)

            textPaint.typeface = typefaceFor(node.fontFamily, if (row.highlight) 700 else 600)
            textPaint.textSize = (node.fontSizePx * scalePx).coerceIn(22f * scalePx, 32f * scalePx)
            textPaint.textAlign = Paint.Align.LEFT
            textPaint.color = withAlpha(if (row.highlight) (node.accentColor ?: Color.WHITE) else (node.textColor ?: Color.WHITE), ra)
            val nodeLayout = StaticLayout.Builder.obtain(row.label, 0, row.label.length, textPaint, textMaxW)
                .setAlignment(Layout.Alignment.ALIGN_CENTER)
                .setMaxLines(2)
                .build()
            canvas.save()
            canvas.translate(-textMaxW / 2f, cy - nodeLayout.height / 2f)
            nodeLayout.draw(canvas)
            canvas.restore()

            if (idx < rows.size - 1) {
                val ay0 = cy + boxH / 2f + 2f * scalePx
                val ay1 = ay0 + gapY - 6f * scalePx
                strokePaint.color = withAlpha(node.accentColor ?: 0xFF10B981.toInt(), ra)
                strokePaint.strokeWidth = 3f * scalePx
                canvas.drawLine(0f, ay0, 0f, ay1, strokePaint)
                canvas.drawLine(0f, ay1, -7f * scalePx, ay1 - 7f * scalePx, strokePaint)
                canvas.drawLine(0f, ay1, 7f * scalePx, ay1 - 7f * scalePx, strokePaint)
            }
        }
    }

    private fun drawCenteredSingleLine(canvas: Canvas, txt: String, node: IrNode2D, scalePx: Float, alphaInt: Int) {
        textPaint.typeface = typefaceFor(node.fontFamily, node.fontWeight)
        textPaint.textSize = node.fontSizePx * scalePx
        textPaint.color = withAlpha(node.textColor ?: Color.WHITE, alphaInt)
        textPaint.textAlign = Paint.Align.CENTER
        val fm = textPaint.fontMetrics
        val baseline = -(fm.ascent + fm.descent) / 2f
        canvas.drawText(txt, 0f, baseline, textPaint)
    }

    private fun drawWrappedText(canvas: Canvas, txt: String, bw: Float, node: IrNode2D, scalePx: Float, alphaInt: Int) {
        textPaint.typeface = typefaceFor(node.fontFamily, node.fontWeight)
        textPaint.textSize = node.fontSizePx * scalePx
        textPaint.color = withAlpha(node.textColor ?: Color.WHITE, alphaInt)
        textPaint.textAlign = Paint.Align.LEFT
        val alignment = when (node.align) {
            "left" -> Layout.Alignment.ALIGN_NORMAL
            "right" -> Layout.Alignment.ALIGN_OPPOSITE
            else -> Layout.Alignment.ALIGN_CENTER
        }
        val layout = StaticLayout.Builder.obtain(txt, 0, txt.length, textPaint, max(10, bw.roundToInt()))
            .setAlignment(alignment)
            .setLineSpacing(0f, 1.15f)
            .build()
        canvas.save()
        canvas.translate(-bw / 2f, -layout.height / 2f)
        layout.draw(canvas)
        canvas.restore()
    }

    private fun withAlpha(color: Int, alpha: Int): Int {
        val baseA = Color.alpha(color)
        val combined = ((baseA / 255.0) * alpha).roundToInt().coerceIn(0, 255)
        return (color and 0x00FFFFFF) or (combined shl 24)
    }
}
