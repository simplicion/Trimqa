#include <flutter/runtime_effect.glsl>

// Pro GPU Color Grading shader (matches Android Media3 ColorGradeGl.kt line-for-line).
// Applied after the affine gradeMatrix (preset/exposure/contrast/saturation/WB/brightness/fade).
uniform vec2 uSize;
uniform float uHighlights;       // -1..1
uniform float uShadows;          // -1..1
uniform float uWhites;           // -1..1
uniform float uVibrance;         // -1..1
uniform float uSharpen;          // 0..1
uniform float uNoiseReduction;   // 0..1
uniform vec4 uWheelLift;         // rgb offset + w luma
uniform vec4 uWheelGamma;        // rgb offset + w luma
uniform vec4 uWheelGain;         // rgb offset + w luma
uniform float uHasCurves;        // 0 or 1
uniform float uHasHsl;           // 0 or 1
// 8 hue bands packed as (h, s, l) for R, O, Y, G, A, B, P, M
uniform vec3 uHsl0;
uniform vec3 uHsl1;
uniform vec3 uHsl2;
uniform vec3 uHsl3;
uniform vec3 uHsl4;
uniform vec3 uHsl5;
uniform vec3 uHsl6;
uniform vec3 uHsl7;
uniform sampler2D uTexture;
uniform sampler2D uCurveLut;     // 256x1 RGBA LUT (r,g,b channels after master curve)

out vec4 fragColor;

float lumaOf(vec3 c) {
  return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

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
  return vec3(
    hueToRgb(p, q, hsl.x + 1.0 / 3.0),
    hueToRgb(p, q, hsl.x),
    hueToRgb(p, q, hsl.x - 1.0 / 3.0)
  );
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
  vec2 uv = FlutterFragCoord().xy / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec2 px = 1.0 / max(uSize, vec2(1.0));
  vec4 src = texture(uTexture, uv);
  vec3 c = src.rgb;

  // Spatial polish: 3x3 edge-preserving soften & unsharp mask.
  if (uNoiseReduction > 0.001 || uSharpen > 0.001) {
    vec3 n = texture(uTexture, clamp(uv + vec2(0.0, -px.y), 0.0, 1.0)).rgb;
    vec3 s = texture(uTexture, clamp(uv + vec2(0.0, px.y), 0.0, 1.0)).rgb;
    vec3 e = texture(uTexture, clamp(uv + vec2(px.x, 0.0), 0.0, 1.0)).rgb;
    vec3 w = texture(uTexture, clamp(uv + vec2(-px.x, 0.0), 0.0, 1.0)).rgb;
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

  // Highlights / Shadows / Whites (luma-masked tonal shaping).
  float l = lumaOf(c);
  if (abs(uShadows) > 0.001) {
    float mask = pow(clamp(1.0 - l, 0.0, 1.0), 1.65);
    c += vec3(uShadows * 0.28 * mask);
  }
  if (abs(uHighlights) > 0.001) {
    float mask = pow(clamp(l, 0.0, 1.0), 1.65);
    c += vec3(uHighlights * 0.28 * mask);
  }
  if (abs(uWhites) > 0.001) {
    float mask = smoothstep(0.55, 1.0, l);
    c += vec3(uWhites * 0.24 * mask);
  }

  // Vibrance (protects already-saturated skin/colors).
  if (abs(uVibrance) > 0.001) {
    float mx = max(max(c.r, c.g), c.b);
    float mn = min(min(c.r, c.g), c.b);
    float sat = mx - mn;
    float amt = uVibrance * 0.75 * (1.0 - sat);
    float lum = lumaOf(c);
    c = mix(vec3(lum), c, 1.0 + amt);
  }

  // 3-Way Color Wheels: Lift (shadows), Gamma (midtones), Gain (highlights).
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

  // 8-band HSL selective color adjustment.
  if (uHasHsl > 0.5) {
    c = applyHsl(c);
  }

  // RGB Tone Curves LUT (256x1 RGBA texture: R, G, B pre-composed with Master).
  c = clamp(c, 0.0, 1.0);
  if (uHasCurves > 0.5) {
    float r = texture(uCurveLut, vec2((c.r * 255.0 + 0.5) / 256.0, 0.5)).r;
    float g = texture(uCurveLut, vec2((c.g * 255.0 + 0.5) / 256.0, 0.5)).g;
    float b = texture(uCurveLut, vec2((c.b * 255.0 + 0.5) / 256.0, 0.5)).b;
    c = vec3(r, g, b);
  }

  fragColor = vec4(clamp(c, 0.0, 1.0), src.a);
}
