package com.workspace180.socialmanager.mediaengine

import android.content.Context
import android.graphics.Color
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import org.json.JSONObject
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

val HSL_BAND_ORDER = listOf("red", "orange", "yellow", "green", "aqua", "blue", "purple", "magenta")

data class IrColorWheel(val hue: Double = 0.0, val amount: Double = 0.0, val luma: Double = 0.0) {
    val isNeutral: Boolean get() = amount == 0.0 && luma == 0.0

    fun toVec4(): FloatArray {
        val rad = hue * PI / 180.0
        val mag = amount.coerceIn(0.0, 1.0) * 0.35
        return floatArrayOf(
            (cos(rad) * mag).toFloat(),
            (cos(rad - 2.0 * PI / 3.0) * mag).toFloat(),
            (cos(rad + 2.0 * PI / 3.0) * mag).toFloat(),
            luma.coerceIn(-1.0, 1.0).toFloat(),
        )
    }

    companion object {
        fun parse(o: JSONObject?): IrColorWheel? {
            if (o == null) return null
            val w = IrColorWheel(
                hue = o.optDouble("hue", 0.0),
                amount = o.optDouble("amount", 0.0).coerceIn(0.0, 1.0),
                luma = o.optDouble("luma", 0.0).coerceIn(-1.0, 1.0),
            )
            return if (w.isNeutral) null else w
        }
    }
}

data class IrColorWheels(
    val lift: IrColorWheel? = null,
    val gamma: IrColorWheel? = null,
    val gain: IrColorWheel? = null,
) {
    val isNeutral: Boolean get() = (lift == null || lift.isNeutral) && (gamma == null || gamma.isNeutral) && (gain == null || gain.isNeutral)

    companion object {
        fun parse(o: JSONObject?): IrColorWheels? {
            if (o == null) return null
            val w = IrColorWheels(
                lift = IrColorWheel.parse(o.optNullableObject("lift")),
                gamma = IrColorWheel.parse(o.optNullableObject("gamma")),
                gain = IrColorWheel.parse(o.optNullableObject("gain")),
            )
            return if (w.isNeutral) null else w
        }
    }
}

data class IrCurvePoint(val x: Double, val y: Double)

data class IrRgbCurves(
    val master: List<IrCurvePoint> = emptyList(),
    val red: List<IrCurvePoint> = emptyList(),
    val green: List<IrCurvePoint> = emptyList(),
    val blue: List<IrCurvePoint> = emptyList(),
) {
    val isNeutral: Boolean get() = master.isEmpty() && red.isEmpty() && green.isEmpty() && blue.isEmpty()

    companion object {
        private fun parsePts(arr: org.json.JSONArray?): List<IrCurvePoint> {
            if (arr == null || arr.length() == 0) return emptyList()
            val out = mutableListOf<IrCurvePoint>()
            for (i in 0 until minOf(arr.length(), 16)) {
                val obj = arr.optJSONObject(i) ?: continue
                out.add(IrCurvePoint(obj.optDouble("x", 0.0).coerceIn(0.0, 1.0), obj.optDouble("y", 0.0).coerceIn(0.0, 1.0)))
            }
            return out.sortedBy { it.x }
        }

        fun parse(o: JSONObject?): IrRgbCurves? {
            if (o == null) return null
            val c = IrRgbCurves(
                master = parsePts(o.optJSONArray("master")),
                red = parsePts(o.optJSONArray("red")),
                green = parsePts(o.optJSONArray("green")),
                blue = parsePts(o.optJSONArray("blue")),
            )
            return if (c.isNeutral) null else c
        }
    }
}

data class IrHslBand(val h: Double = 0.0, val s: Double = 0.0, val l: Double = 0.0) {
    val isNeutral: Boolean get() = h == 0.0 && s == 0.0 && l == 0.0

    companion object {
        fun parseMap(o: JSONObject?): Map<String, IrHslBand> {
            if (o == null) return emptyMap()
            val out = mutableMapOf<String, IrHslBand>()
            for (k in HSL_BAND_ORDER) {
                val b = o.optNullableObject(k) ?: continue
                val band = IrHslBand(
                    b.optDouble("h", 0.0).coerceIn(-1.0, 1.0),
                    b.optDouble("s", 0.0).coerceIn(-1.0, 1.0),
                    b.optDouble("l", 0.0).coerceIn(-1.0, 1.0),
                )
                if (!band.isNeutral) out[k] = band
            }
            return out
        }
    }
}

/** Deterministic curve evaluator (monotone Catmull-Rom / Fritsch-Carlson clamp) mirrored in Dart. */
object CurveLut {
    fun sampleCurve(points: List<IrCurvePoint>, x: Double): Double {
        if (points.isEmpty()) return x.coerceIn(0.0, 1.0)
        val pts = mutableListOf<IrCurvePoint>()
        if (points.first().x > 0.001) pts.add(IrCurvePoint(0.0, points.first().y))
        pts.addAll(points)
        if (pts.last().x < 0.999) pts.add(IrCurvePoint(1.0, pts.last().y))
        if (pts.size == 1) return pts[0].y.coerceIn(0.0, 1.0)
        if (x <= pts.first().x) return pts.first().y.coerceIn(0.0, 1.0)
        if (x >= pts.last().x) return pts.last().y.coerceIn(0.0, 1.0)

        var idx = 0
        while (idx < pts.size - 2 && x > pts[idx + 1].x) idx++
        val p1 = pts[idx]
        val p2 = pts[idx + 1]
        val span = (p2.x - p1.x).coerceAtLeast(1e-5)
        val t = ((x - p1.x) / span).coerceIn(0.0, 1.0)

        val p0 = pts.getOrElse(idx - 1) { p1 }
        val p3 = pts.getOrElse(idx + 2) { p2 }
        val m1 = if (idx == 0) (p2.y - p1.y) else 0.5 * ((p2.y - p0.y) / (p2.x - p0.x).coerceAtLeast(1e-5)) * span
        val m2 = if (idx + 1 == pts.size - 1) (p2.y - p1.y) else 0.5 * ((p3.y - p1.y) / (p3.x - p1.x).coerceAtLeast(1e-5)) * span

        val t2 = t * t
        val t3 = t2 * t
        val y = (2 * t3 - 3 * t2 + 1) * p1.y + (t3 - 2 * t2 + t) * m1 + (-2 * t3 + 3 * t2) * p2.y + (t3 - t2) * m2
        return y.coerceIn(0.0, 1.0)
    }

    /** 256x1 RGBA byte buffer (master composed before each R/G/B curve). */
    fun buildRgbaBytes(curves: IrRgbCurves?): ByteArray {
        val out = ByteArray(256 * 4)
        for (i in 0 until 256) {
            val x = i / 255.0
            val m = if (curves == null || curves.master.isEmpty()) x else sampleCurve(curves.master, x)
            val r = if (curves == null || curves.red.isEmpty()) m else sampleCurve(curves.red, m)
            val g = if (curves == null || curves.green.isEmpty()) m else sampleCurve(curves.green, m)
            val b = if (curves == null || curves.blue.isEmpty()) m else sampleCurve(curves.blue, m)
            out[i * 4] = (r * 255.0 + 0.5).toInt().coerceIn(0, 255).toByte()
            out[i * 4 + 1] = (g * 255.0 + 0.5).toInt().coerceIn(0, 255).toByte()
            out[i * 4 + 2] = (b * 255.0 + 0.5).toInt().coerceIn(0, 255).toByte()
            out[i * 4 + 3] = 255.toByte()
        }
        return out
    }
}

fun IrFilter.needsGlShader(): Boolean =
    highlights != 0.0 || shadows != 0.0 || whites != 0.0 || vibrance != 0.0 ||
        sharpen != 0.0 || noiseReduction != 0.0 || hsl.isNotEmpty() ||
        (colorWheels != null && !colorWheels.isNeutral) ||
        (rgbCurves != null && !rgbCurves.isNeutral)

/** GPU Pro Color Grading effect matching apps/frontend/shaders/color_grade.frag. */
@UnstableApi
class ColorGradeGlEffect(private val filter: IrFilter) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        ColorGradeGlProgram(filter, useHdr)
}

@UnstableApi
private class ColorGradeGlProgram(private val f: IrFilter, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
    private val program = try {
        GlProgram(STD_VERTEX, FRAGMENT)
    } catch (e: GlUtil.GlException) {
        throw VideoFrameProcessingException(e)
    }
    private var width = 1
    private var height = 1
    private val lutTexId: Int

    init {
        program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        val texIds = IntArray(1)
        GLES20.glGenTextures(1, texIds, 0)
        lutTexId = texIds[0]
        val bytes = CurveLut.buildRgbaBytes(f.rgbCurves)
        val buf = ByteBuffer.allocateDirect(bytes.size).put(bytes).apply { flip() }
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, lutTexId)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, 256, 1, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        width = inputWidth.coerceAtLeast(1)
        height = inputHeight.coerceAtLeast(1)
        return Size(width, height)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            program.setSamplerTexIdUniform("uCurveLut", lutTexId, 1)
            program.setFloatsUniform("uSize", floatArrayOf(width.toFloat(), height.toFloat()))
            program.setFloatUniform("uHighlights", f.highlights.toFloat())
            program.setFloatUniform("uShadows", f.shadows.toFloat())
            program.setFloatUniform("uWhites", f.whites.toFloat())
            program.setFloatUniform("uVibrance", f.vibrance.toFloat())
            program.setFloatUniform("uSharpen", f.sharpen.toFloat())
            program.setFloatUniform("uNoiseReduction", f.noiseReduction.toFloat())
            val zero4 = floatArrayOf(0f, 0f, 0f, 0f)
            program.setFloatsUniform("uWheelLift", f.colorWheels?.lift?.toVec4() ?: zero4)
            program.setFloatsUniform("uWheelGamma", f.colorWheels?.gamma?.toVec4() ?: zero4)
            program.setFloatsUniform("uWheelGain", f.colorWheels?.gain?.toVec4() ?: zero4)
            program.setFloatUniform("uHasCurves", if (f.rgbCurves != null && !f.rgbCurves.isNeutral) 1f else 0f)
            program.setFloatUniform("uHasHsl", if (f.hsl.isNotEmpty()) 1f else 0f)
            HSL_BAND_ORDER.forEachIndexed { idx, key ->
                val b = f.hsl[key]
                program.setFloatsUniform("uHsl$idx", if (b == null) floatArrayOf(0f, 0f, 0f) else floatArrayOf(b.h.toFloat(), b.s.toFloat(), b.l.toFloat()))
            }
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun release() {
        super.release()
        GLES20.glDeleteTextures(1, intArrayOf(lutTexId), 0)
        try {
            program.delete()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
    }

    companion object {
        const val STD_VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vTexSamplingCoord;
void main() {
  gl_Position = aFramePosition;
  vTexSamplingCoord = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
}
"""

        const val FRAGMENT = """
precision mediump float;
uniform sampler2D uTexSampler;
uniform sampler2D uCurveLut;
uniform vec2 uSize;
uniform float uHighlights;
uniform float uShadows;
uniform float uWhites;
uniform float uVibrance;
uniform float uSharpen;
uniform float uNoiseReduction;
uniform vec4 uWheelLift;
uniform vec4 uWheelGamma;
uniform vec4 uWheelGain;
uniform float uHasCurves;
uniform float uHasHsl;
uniform vec3 uHsl0;
uniform vec3 uHsl1;
uniform vec3 uHsl2;
uniform vec3 uHsl3;
uniform vec3 uHsl4;
uniform vec3 uHsl5;
uniform vec3 uHsl6;
uniform vec3 uHsl7;
varying vec2 vTexSamplingCoord;

float lumaOf(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

vec3 rgbToHsl(vec3 c) {
  float mx = max(max(c.r, c.g), c.b);
  float mn = min(min(c.r, c.g), c.b);
  float l = 0.5 * (mx + mn);
  float d = mx - mn;
  if (d < 1e-5) return vec3(0.0, 0.0, l);
  float s = l > 0.5 ? d / (2.0 - mx - mn) : d / (mx + mn);
  float h;
  if (mx == c.r) h = (c.g - c.b) / d + (c.g < c.b ? 6.0 : 0.0);
  else if (mx == c.g) h = (c.b - c.r) / d + 2.0;
  else h = (c.r - c.g) / d + 4.0;
  return vec3(h / 6.0, s, l);
}

float hueToRgb(float p, float q, float t) {
  if (t < 0.0) t += 1.0;
  if (t > 1.0) t -= 1.0;
  if (t < 1.0 / 6.0) return p + (q - p) * 6.0 * t;
  if (t < 0.5) return q;
  if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
  return p;
}

vec3 hslToRgb(vec3 hsl) {
  if (hsl.y < 1e-5) return vec3(hsl.z);
  float q = hsl.z < 0.5 ? hsl.z * (1.0 + hsl.y) : hsl.z + hsl.y - hsl.z * hsl.y;
  float p = 2.0 * hsl.z - q;
  return vec3(hueToRgb(p, q, hsl.x + 1.0 / 3.0), hueToRgb(p, q, hsl.x), hueToRgb(p, q, hsl.x - 1.0 / 3.0));
}

float hueWeight(float hDeg, float centerDeg, float widthDeg) {
  float d = abs(hDeg - centerDeg);
  d = min(d, 360.0 - d);
  return max(0.0, 1.0 - d / widthDeg);
}

vec3 applyHsl(vec3 rgb) {
  vec3 hsl = rgbToHsl(clamp(rgb, 0.0, 1.0));
  if (hsl.y < 0.02) return rgb;
  float hDeg = hsl.x * 360.0;
  vec3 adj = vec3(0.0);
  adj += uHsl0 * hueWeight(hDeg, 0.0, 32.0);
  adj += uHsl1 * hueWeight(hDeg, 30.0, 28.0);
  adj += uHsl2 * hueWeight(hDeg, 60.0, 30.0);
  adj += uHsl3 * hueWeight(hDeg, 120.0, 48.0);
  adj += uHsl4 * hueWeight(hDeg, 180.0, 36.0);
  adj += uHsl5 * hueWeight(hDeg, 225.0, 42.0);
  adj += uHsl6 * hueWeight(hDeg, 275.0, 38.0);
  adj += uHsl7 * hueWeight(hDeg, 325.0, 34.0);
  hsl.x = fract(hsl.x + adj.x * (30.0 / 360.0));
  hsl.y = clamp(hsl.y * (1.0 + adj.y * 0.85), 0.0, 1.0);
  hsl.z = clamp(hsl.z + adj.z * 0.28 * hsl.y, 0.0, 1.0);
  return hslToRgb(hsl);
}

void main() {
  vec2 uv = vTexSamplingCoord;
  vec2 px = 1.0 / max(uSize, vec2(1.0));
  vec4 src = texture2D(uTexSampler, uv);
  vec3 c = src.rgb;

  if (uNoiseReduction > 0.001 || uSharpen > 0.001) {
    vec3 n = texture2D(uTexSampler, clamp(uv + vec2(0.0, -px.y), 0.0, 1.0)).rgb;
    vec3 s = texture2D(uTexSampler, clamp(uv + vec2(0.0, px.y), 0.0, 1.0)).rgb;
    vec3 e = texture2D(uTexSampler, clamp(uv + vec2(px.x, 0.0), 0.0, 1.0)).rgb;
    vec3 w = texture2D(uTexSampler, clamp(uv + vec2(-px.x, 0.0), 0.0, 1.0)).rgb;
    if (uNoiseReduction > 0.001) {
      float lc = lumaOf(c);
      float wn = exp(-abs(lumaOf(n) - lc) * 14.0);
      float ws = exp(-abs(lumaOf(s) - lc) * 14.0);
      float we = exp(-abs(lumaOf(e) - lc) * 14.0);
      float ww = exp(-abs(lumaOf(w) - lc) * 14.0);
      vec3 smoothC = (c + n * wn + s * ws + e * we + w * ww) / (1.0 + wn + ws + we + ww);
      c = mix(c, smoothC, uNoiseReduction * 0.85);
    }
    if (uSharpen > 0.001) {
      vec3 blur = 0.25 * (n + s + e + w);
      c = clamp(c + (c - blur) * (uSharpen * 1.35), 0.0, 1.0);
    }
  }

  float l = lumaOf(c);
  if (abs(uShadows) > 0.001) c += vec3(uShadows * 0.28 * pow(clamp(1.0 - l, 0.0, 1.0), 1.65));
  if (abs(uHighlights) > 0.001) c += vec3(uHighlights * 0.28 * pow(clamp(l, 0.0, 1.0), 1.65));
  if (abs(uWhites) > 0.001) c += vec3(uWhites * 0.24 * smoothstep(0.55, 1.0, l));

  if (abs(uVibrance) > 0.001) {
    float mx = max(max(c.r, c.g), c.b);
    float mn = min(min(c.r, c.g), c.b);
    float amt = uVibrance * 0.75 * (1.0 - (mx - mn));
    c = mix(vec3(lumaOf(c)), c, 1.0 + amt);
  }

  c = clamp(c, 0.0, 1.0);
  float l2 = lumaOf(c);
  float wShadow = pow(1.0 - l2, 1.5);
  float wMid = max(0.0, 1.0 - abs(l2 * 2.0 - 1.0));
  float wHigh = pow(l2, 1.5);
  c += (uWheelLift.rgb + vec3(uWheelLift.w * 0.22)) * wShadow;
  c = clamp(c, 0.0, 1.0);
  vec3 gammaTint = uWheelGamma.rgb + vec3(uWheelGamma.w * 0.22);
  c = pow(max(c, vec3(1e-4)), clamp(vec3(1.0) - gammaTint * 0.55 * (0.4 + 0.6 * wMid), 0.25, 3.0));
  c *= clamp(vec3(1.0) + (uWheelGain.rgb + vec3(uWheelGain.w * 0.22)) * (0.35 + 0.65 * wHigh), 0.2, 2.2);

  if (uHasHsl > 0.5) c = applyHsl(c);

  c = clamp(c, 0.0, 1.0);
  if (uHasCurves > 0.5) {
    float r = texture2D(uCurveLut, vec2((c.r * 255.0 + 0.5) / 256.0, 0.5)).r;
    float g = texture2D(uCurveLut, vec2((c.g * 255.0 + 0.5) / 256.0, 0.5)).g;
    float b = texture2D(uCurveLut, vec2((c.b * 255.0 + 0.5) / 256.0, 0.5)).b;
    c = vec3(r, g, b);
  }
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), src.a);
}
"""
    }
}

/** Main clip opacity blend toward canvas background color (matches Dart preview Opacity over canvas.background). */
@UnstableApi
class ClipOpacityEffect(private val opacity: Double, bgColor: Int = Color.BLACK) : androidx.media3.effect.RgbMatrix {
    private val k = opacity.coerceIn(0.0, 1.0).toFloat()
    private val br = (Color.red(bgColor) / 255f) * (1f - k)
    private val bg = (Color.green(bgColor) / 255f) * (1f - k)
    private val bb = (Color.blue(bgColor) / 255f) * (1f - k)
    private val matrix = floatArrayOf(
        k, 0f, 0f, 0f,
        0f, k, 0f, 0f,
        0f, 0f, k, 0f,
        br, bg, bb, 1f,
    )

    override fun getMatrix(presentationTimeUs: Long, useHdr: Boolean): FloatArray = matrix
    override fun isNoOp(inputWidth: Int, inputHeight: Int): Boolean = k >= 0.999f
}

/** GPU shader effects for rgb_split, film_grain, glitch_slice, blur_in, circle_in, rainbow_tint. */
val GPU_TIMELINE_EFFECTS = setOf("rgb_split", "film_grain", "glitch_slice", "blur_in", "circle_in", "rainbow_tint")

@UnstableApi
class ExtendedEffectsGlEffect(private val effects: List<IrEffect>) : GlEffect {
    private val active = effects.filter { it.type in GPU_TIMELINE_EFFECTS }
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        ExtendedEffectsGlProgram(active, useHdr)
}

@UnstableApi
private class ExtendedEffectsGlProgram(private val active: List<IrEffect>, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
    private val program = try {
        GlProgram(ColorGradeGlProgram.STD_VERTEX, FRAGMENT)
    } catch (e: GlUtil.GlException) {
        throw VideoFrameProcessingException(e)
    }
    private var width = 1
    private var height = 1

    init {
        program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        width = inputWidth.coerceAtLeast(1)
        height = inputHeight.coerceAtLeast(1)
        return Size(width, height)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        val t = presentationTimeUs / 1000.0
        var rgbSplit = 0.0
        var grain = 0.0
        var glitch = 0.0
        var blurIn = 0.0
        var circleIn = 0.0
        var rainbow = 0.0
        for (e in active) {
            val p = progress(e, t) ?: continue
            val env = holdEnvelope(e, t, 120.0)
            when (e.type) {
                "rgb_split" -> rgbSplit = maxOf(rgbSplit, e.intensity * env)
                "film_grain" -> grain = maxOf(grain, e.intensity * env)
                "glitch_slice" -> glitch = maxOf(glitch, e.intensity * env)
                "blur_in" -> blurIn = maxOf(blurIn, (1.0 - p) * (0.4 + 0.6 * e.intensity))
                "circle_in" -> circleIn = maxOf(circleIn, (1.0 - p).coerceIn(0.0, 1.0))
                "rainbow_tint" -> rainbow = maxOf(rainbow, e.intensity * env)
            }
        }
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            program.setFloatsUniform("uSize", floatArrayOf(width.toFloat(), height.toFloat()))
            program.setFloatUniform("uTime", (t / 1000.0).toFloat())
            program.setFloatUniform("uRgbSplit", rgbSplit.toFloat())
            program.setFloatUniform("uGrain", grain.toFloat())
            program.setFloatUniform("uGlitch", glitch.toFloat())
            program.setFloatUniform("uBlur", blurIn.toFloat())
            program.setFloatUniform("uCircleClose", circleIn.toFloat())
            program.setFloatUniform("uRainbow", rainbow.toFloat())
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun release() {
        super.release()
        try {
            program.delete()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
    }

    companion object {
        const val FRAGMENT = """
precision mediump float;
uniform sampler2D uTexSampler;
uniform vec2 uSize;
uniform float uTime;
uniform float uRgbSplit;
uniform float uGrain;
uniform float uGlitch;
uniform float uBlur;
uniform float uCircleClose;
uniform float uRainbow;
varying vec2 vTexSamplingCoord;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void main() {
  vec2 uv = vTexSamplingCoord;
  if (uGlitch > 0.001) {
    float band = floor(uv.y * 18.0);
    float rnd = hash(vec2(band, floor(uTime * 20.0)));
    if (rnd > 0.65) uv.x = fract(uv.x + (rnd - 0.8) * 0.14 * uGlitch);
  }
  vec4 src;
  if (uRgbSplit > 0.001 || uGlitch > 0.001) {
    float shift = (uRgbSplit * 0.016) + (uGlitch * 0.012);
    float r = texture2D(uTexSampler, clamp(uv + vec2(shift, 0.0), 0.0, 1.0)).r;
    vec4 g = texture2D(uTexSampler, uv);
    float b = texture2D(uTexSampler, clamp(uv - vec2(shift, 0.0), 0.0, 1.0)).b;
    src = vec4(r, g.g, b, g.a);
  } else {
    src = texture2D(uTexSampler, uv);
  }
  if (uBlur > 0.001) {
    vec2 px = (uBlur * 10.0) / max(uSize, vec2(1.0));
    vec3 acc = src.rgb * 0.25;
    acc += texture2D(uTexSampler, clamp(uv + vec2(px.x, 0.0), 0.0, 1.0)).rgb * 0.125;
    acc += texture2D(uTexSampler, clamp(uv - vec2(px.x, 0.0), 0.0, 1.0)).rgb * 0.125;
    acc += texture2D(uTexSampler, clamp(uv + vec2(0.0, px.y), 0.0, 1.0)).rgb * 0.125;
    acc += texture2D(uTexSampler, clamp(uv - vec2(0.0, px.y), 0.0, 1.0)).rgb * 0.125;
    acc += texture2D(uTexSampler, clamp(uv + px, 0.0, 1.0)).rgb * 0.0625;
    acc += texture2D(uTexSampler, clamp(uv - px, 0.0, 1.0)).rgb * 0.0625;
    acc += texture2D(uTexSampler, clamp(uv + vec2(px.x, -px.y), 0.0, 1.0)).rgb * 0.0625;
    acc += texture2D(uTexSampler, clamp(uv + vec2(-px.x, px.y), 0.0, 1.0)).rgb * 0.0625;
    src.rgb = acc;
  }
  if (uGrain > 0.001) {
    float n = (hash(uv * uSize + vec2(uTime * 113.0, uTime * 59.0)) - 0.5) * 0.22 * uGrain;
    src.rgb += vec3(n);
  }
  if (uRainbow > 0.001) {
    float a = uv.x * 3.14159 + uTime * 3.2;
    vec3 tint = 0.5 + 0.5 * cos(a + vec3(0.0, 2.094, 4.188));
    src.rgb = mix(src.rgb, src.rgb * tint * 1.45, uRainbow * 0.55);
  }
  if (uCircleClose > 0.001) {
    vec2 centered = (vTexSamplingCoord - 0.5) * vec2(uSize.x / max(uSize.y, 1.0), 1.0);
    float dist = length(centered);
    float radius = mix(0.95, 0.01, uCircleClose);
    float mask = smoothstep(radius, radius - 0.025, dist);
    src.rgb *= mask;
  }
  gl_FragColor = vec4(clamp(src.rgb, 0.0, 1.0), src.a);
}
"""
    }
}
