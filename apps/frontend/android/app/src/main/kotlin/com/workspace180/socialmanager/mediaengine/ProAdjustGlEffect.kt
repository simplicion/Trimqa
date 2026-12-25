package com.workspace180.socialmanager.mediaengine

import ch.waio.pro_video_editor.effects.CustomVideoEffectFrame
import ch.waio.pro_video_editor.effects.CustomVideoEffectRenderer
import ch.waio.pro_video_editor.effects.CustomVideoEffectShader
import ch.waio.pro_video_editor.effects.CustomVideoEffects
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

data class ProAdjustParams(
    val preset: String = "NORMAL",
    val brightness: Float = 1f,
    val contrast: Float = 1f,
    val saturation: Float = 1f,
    val exposure: Float = 0f,
    val temperature: Float = 0f,
    val tint: Float = 0f,
    val highlights: Float = 0f,
    val shadows: Float = 0f,
    val whites: Float = 0f,
    val blacks: Float = 0f,
    val clarity: Float = 0f,
    val vibrance: Float = 0f,
    val sharpen: Float = 0f,
    val vignette: Float = 0f,
    val fade: Float = 0f,
    val noiseReduction: Float = 0f,
    val opacity: Float = 1f,
    val hsl: FloatArray = FloatArray(24), // 8 bands * (h, s, l)
) {
    companion object {
        val HSL_ORDER = listOf("red", "orange", "yellow", "green", "aqua", "blue", "purple", "magenta")

        private fun num(map: Map<String, Any?>, key: String, fallback: Float): Float {
            val v = map[key]
            return if (v is Number && v.toFloat().isFinite()) v.toFloat() else fallback
        }

        fun fromMap(map: Map<String, Any?>): ProAdjustParams {
            val hslArr = FloatArray(24)
            val rawHsl = map["hsl"]
            if (rawHsl is Map<*, *>) {
                HSL_ORDER.forEachIndexed { idx, band ->
                    val b = rawHsl[band] as? Map<*, *> ?: return@forEachIndexed
                    hslArr[idx * 3] = ((b["h"] as? Number)?.toFloat() ?: 0f).coerceIn(-1f, 1f)
                    hslArr[idx * 3 + 1] = ((b["s"] as? Number)?.toFloat() ?: 0f).coerceIn(-1f, 1f)
                    hslArr[idx * 3 + 2] = ((b["l"] as? Number)?.toFloat() ?: 0f).coerceIn(-1f, 1f)
                }
            }
            return ProAdjustParams(
                preset = (map["preset"] as? String)?.takeIf { it.isNotEmpty() } ?: "NORMAL",
                brightness = num(map, "brightness", 1f).coerceIn(0f, 3f),
                contrast = num(map, "contrast", 1f).coerceIn(0f, 3f),
                saturation = num(map, "saturation", 1f).coerceIn(0f, 3f),
                exposure = num(map, "exposure", 0f).coerceIn(-2f, 2f),
                temperature = num(map, "temperature", 0f).coerceIn(-1f, 1f),
                tint = num(map, "tint", 0f).coerceIn(-1f, 1f),
                highlights = num(map, "highlights", 0f).coerceIn(-1f, 1f),
                shadows = num(map, "shadows", 0f).coerceIn(-1f, 1f),
                whites = num(map, "whites", 0f).coerceIn(-1f, 1f),
                blacks = num(map, "blacks", 0f).coerceIn(-1f, 1f),
                clarity = num(map, "clarity", 0f).coerceIn(-1f, 1f),
                vibrance = num(map, "vibrance", 0f).coerceIn(-1f, 1f),
                sharpen = num(map, "sharpen", 0f).coerceIn(0f, 1f),
                vignette = num(map, "vignette", 0f).coerceIn(0f, 1f),
                fade = num(map, "fade", 0f).coerceIn(0f, 1f),
                noiseReduction = num(map, "noiseReduction", 0f).coerceIn(0f, 1f),
                opacity = num(map, "opacity", 1f).coerceIn(0f, 1f),
                hsl = hslArr,
            )
        }
    }

    val hasHsl: Boolean get() = hsl.any { kotlin.math.abs(it) > 1e-4f }

    fun needsShader(): Boolean =
        preset != "NORMAL" ||
            kotlin.math.abs(brightness - 1f) > 1e-4f ||
            kotlin.math.abs(contrast - 1f) > 1e-4f ||
            kotlin.math.abs(saturation - 1f) > 1e-4f ||
            kotlin.math.abs(exposure) > 1e-4f ||
            kotlin.math.abs(temperature) > 1e-4f ||
            kotlin.math.abs(tint) > 1e-4f ||
            kotlin.math.abs(highlights) > 1e-4f ||
            kotlin.math.abs(shadows) > 1e-4f ||
            kotlin.math.abs(whites) > 1e-4f ||
            kotlin.math.abs(blacks) > 1e-4f ||
            kotlin.math.abs(clarity) > 1e-4f ||
            kotlin.math.abs(vibrance) > 1e-4f ||
            sharpen > 1e-4f ||
            vignette > 1e-4f ||
            fade > 1e-4f ||
            noiseReduction > 1e-4f ||
            opacity < 0.999f ||
            hasHsl
}

/**
 * Registers Trimqa's 15-parameter + 8-band HSL + Opacity shader with `pro_video_editor`
 * under `trimqa.pro_adjust` so every Adjust control exports identically to preview.
 */
object ProAdjustGlEffect {
    const val EFFECT_ID = "trimqa.pro_adjust"

    @Volatile
    private var registered = false

    @JvmStatic
    fun ensureRegistered() {
        if (registered && CustomVideoEffects.isRegistered(EFFECT_ID)) return
        synchronized(this) {
            CustomVideoEffects.register(EFFECT_ID) { params ->
                ProAdjustRenderer(ProAdjustParams.fromMap(params))
            }
            registered = true
        }
    }
}

private class ProAdjustRenderer(private val p: ProAdjustParams) : CustomVideoEffectRenderer() {
    private val shader = CustomVideoEffectShader(FRAGMENT_SHADER)
    private var width = 1080f
    private var height = 1920f

    override fun configure(width: Int, height: Int) {
        this.width = width.coerceAtLeast(1).toFloat()
        this.height = height.coerceAtLeast(1).toFloat()
    }

    override fun render(frame: CustomVideoEffectFrame) {
        val w = frame.width.coerceAtLeast(1).toFloat()
        val h = frame.height.coerceAtLeast(1).toFloat()
        shader.use()
        shader.setTexture("uFrame", frame.textureId, 0)
        shader.setFloats("uSize", floatArrayOf(w, h))
        shader.setFloat("uExposureMult", 2.0.pow(p.exposure.toDouble()).toFloat())
        shader.setFloat("uBrightness", p.brightness)
        shader.setFloat("uContrast", p.contrast)
        shader.setFloat("uSaturation", p.saturation)
        shader.setFloat("uTemperature", p.temperature)
        shader.setFloat("uTint", p.tint)
        shader.setFloat("uHighlights", p.highlights)
        shader.setFloat("uShadows", p.shadows)
        shader.setFloat("uWhites", p.whites)
        shader.setFloat("uBlacks", p.blacks)
        shader.setFloat("uClarity", p.clarity)
        shader.setFloat("uVibrance", p.vibrance)
        shader.setFloat("uSharpen", p.sharpen)
        shader.setFloat("uVignette", p.vignette)
        shader.setFloat("uFade", p.fade)
        shader.setFloat("uNoiseReduction", p.noiseReduction)
        shader.setFloat("uOpacity", p.opacity)
        shader.setFloat("uHasHsl", if (p.hasHsl) 1f else 0f)
        for (i in 0 until 8) {
            shader.setFloats(
                "uHsl$i",
                floatArrayOf(p.hsl[i * 3], p.hsl[i * 3 + 1], p.hsl[i * 3 + 2]),
            )
        }
        shader.draw()
    }

    override fun release() {
        shader.release()
    }

    companion object {
        const val FRAGMENT_SHADER = """
precision highp float;
uniform sampler2D uFrame;
uniform vec2 uSize;
uniform float uExposureMult;
uniform float uBrightness;
uniform float uContrast;
uniform float uSaturation;
uniform float uTemperature;
uniform float uTint;
uniform float uHighlights;
uniform float uShadows;
uniform float uWhites;
uniform float uBlacks;
uniform float uClarity;
uniform float uVibrance;
uniform float uSharpen;
uniform float uVignette;
uniform float uFade;
uniform float uNoiseReduction;
uniform float uOpacity;
uniform float uHasHsl;
uniform vec3 uHsl0;
uniform vec3 uHsl1;
uniform vec3 uHsl2;
uniform vec3 uHsl3;
uniform vec3 uHsl4;
uniform vec3 uHsl5;
uniform vec3 uHsl6;
uniform vec3 uHsl7;
varying vec2 vTexCoord;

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
  vec2 uv = vTexCoord;
  vec2 px = 1.0 / max(uSize, vec2(1.0));
  vec4 src = texture2D(uFrame, uv);
  vec3 c = src.rgb;

  // Spatial noise reduction, sharpening & midtone clarity
  if (uNoiseReduction > 0.001 || uSharpen > 0.001 || abs(uClarity) > 0.001) {
    vec3 n = texture2D(uFrame, clamp(uv + vec2(0.0, -px.y), 0.0, 1.0)).rgb;
    vec3 s = texture2D(uFrame, clamp(uv + vec2(0.0, px.y), 0.0, 1.0)).rgb;
    vec3 e = texture2D(uFrame, clamp(uv + vec2(px.x, 0.0), 0.0, 1.0)).rgb;
    vec3 w = texture2D(uFrame, clamp(uv + vec2(-px.x, 0.0), 0.0, 1.0)).rgb;
    if (uNoiseReduction > 0.001) {
      float lc = lumaOf(c);
      float wn = exp(-abs(lumaOf(n) - lc) * 14.0);
      float ws = exp(-abs(lumaOf(s) - lc) * 14.0);
      float we = exp(-abs(lumaOf(e) - lc) * 14.0);
      float ww = exp(-abs(lumaOf(w) - lc) * 14.0);
      vec3 smoothC = (c + n * wn + s * ws + e * we + w * ww) / (1.0 + wn + ws + we + ww);
      c = mix(c, smoothC, uNoiseReduction * 0.85);
    }
    vec3 blur = 0.25 * (n + s + e + w);
    if (uSharpen > 0.001) {
      c = clamp(c + (c - blur) * (uSharpen * 1.35), 0.0, 1.0);
    }
    if (abs(uClarity) > 0.001) {
      float midWeight = max(0.0, 1.0 - abs(lumaOf(c) * 2.0 - 1.0));
      c = clamp(c + (c - blur) * (uClarity * 1.2 * (0.35 + 0.65 * midWeight)), 0.0, 1.0);
    }
  }

  // Exposure, Contrast, Brightness, White Balance, Saturation
  c *= uExposureMult;
  c = (c - 0.5) * uContrast + 0.5;
  c += 0.5 * (uBrightness - 1.0);
  c *= vec3(
    1.0 + 0.12 * uTemperature + 0.05 * uTint,
    1.0 - 0.10 * uTint,
    1.0 - 0.12 * uTemperature + 0.05 * uTint
  );
  c = mix(vec3(lumaOf(c)), c, uSaturation);
  c = clamp(c, 0.0, 1.0);

  // Tonal regions: Blacks, Shadows, Highlights, Whites
  float l = lumaOf(c);
  if (abs(uBlacks) > 0.001) c += vec3(uBlacks * 0.22 * smoothstep(0.35, 0.0, l));
  if (abs(uShadows) > 0.001) c += vec3(uShadows * 0.28 * pow(clamp(1.0 - l, 0.0, 1.0), 1.65));
  if (abs(uHighlights) > 0.001) c += vec3(uHighlights * 0.28 * pow(clamp(l, 0.0, 1.0), 1.65));
  if (abs(uWhites) > 0.001) c += vec3(uWhites * 0.24 * smoothstep(0.55, 1.0, l));

  // Vibrance
  if (abs(uVibrance) > 0.001) {
    float mx = max(max(c.r, c.g), c.b);
    float mn = min(min(c.r, c.g), c.b);
    float amt = uVibrance * 0.75 * (1.0 - (mx - mn));
    c = mix(vec3(lumaOf(c)), c, 1.0 + amt);
  }

  c = clamp(c, 0.0, 1.0);
  if (uHasHsl > 0.5) c = applyHsl(c);

  // Film Fade & Vignette & Clip Opacity
  if (uFade > 0.001) {
    float lift = 0.18 * uFade;
    c = c * (1.0 - lift) + lift;
  }
  if (uVignette > 0.001) {
    float d = length((uv - 0.5) * 1.4142);
    float edge = smoothstep(0.55, 1.0, d);
    c *= 1.0 - edge * (uVignette * 0.85);
  }
  c *= clamp(uOpacity, 0.0, 1.0);
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), src.a);
}
"""
    }
}
