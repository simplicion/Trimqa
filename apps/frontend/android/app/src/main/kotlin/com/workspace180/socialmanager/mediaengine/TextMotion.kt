package com.workspace180.socialmanager.mediaengine

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

data class CaptionSafeZone(val top: Float, val bottom: Float, val left: Float, val right: Float)

val CAPTION_SAFE_ZONES: Map<String, CaptionSafeZone> = mapOf(
    "tiktok" to CaptionSafeZone(220f, 480f, 60f, 140f),
    "reels" to CaptionSafeZone(270f, 670f, 65f, 120f),
    "shorts" to CaptionSafeZone(240f, 600f, 60f, 140f),
    "none" to CaptionSafeZone(0f, 0f, 0f, 0f),
)

/** One motion setting from the caption style: `enter`/`exit` use [ms] as duration, `loop` as period. */
data class IrTextMotionSpec(val type: String, val ms: Long)

/**
 * Kalakar-class text motion (contract `MobileCaptionStyleSchema.enter/exit/loop`).
 * Mirrors `textMotionAt` in `lib/features/studio/text_motion.dart` line for line so phone preview
 * and exported video move identically.
 */
data class TextMotion(
    val opacity: Double = 1.0,
    val dx: Double = 0.0,
    val dy: Double = 0.0,
    val scale: Double = 1.0,
    val rotationDeg: Double = 0.0,
    val reveal: Double = 1.0,
    val skewXDeg: Double = 0.0,
    val blurPx: Double = 0.0,
    val hueShiftDeg: Double = 0.0,
    val weightPulse: Double = 0.0,
) {
    companion object {
        val NONE = TextMotion()
        val ENTER_TYPES = setOf(
            "fade", "pop", "zoom", "scale",
            "slide_up", "slide_down", "slide_left", "slide_right",
            "rise_up", "rise_down", "blur_rise",
            "hook_left", "hook_right", "punch", "slam", "wobble", "drop", "bounce", "spin_in",
            "typewriter", "type_on", "expand",
            "flicker", "glitch", "soft_focus",
            "spring-pop", "scale-down-in", "blur-in", "mask-wipe",
        )
        val EXIT_TYPES = ENTER_TYPES
        val LOOP_TYPES = setOf(
            "float", "pulse", "sway", "drift", "wave",
            "jitter", "shake", "jiggle", "flicker",
            "rainbow", "font_shuffle",
            "wiggle", "bounce",
        )
        private const val SLIDE_Y = 0.08
        private const val SLIDE_X = 0.15

        private fun easeOutCubic(p: Double) = 1 - (1 - p).pow(3)
        private fun easeOutQuad(p: Double) = 1 - (1 - p) * (1 - p)
        private fun easeOutQuint(p: Double) = 1 - (1 - p).pow(5)
        private fun easeOutExpo(p: Double) = if (p >= 1.0) 1.0 else 1 - 2.0.pow(-10.0 * p)
        private fun easeOutCirc(p: Double) = sqrt(max(0.0, 1 - (p - 1).pow(2)))
        private fun easeOutSine(p: Double) = sin((p * PI) / 2.0)

        private fun easeOutBack(p: Double, overshoot: Double = 1.70158): Double {
            val c3 = overshoot + 1
            return 1 + c3 * (p - 1).pow(3) + overshoot * (p - 1).pow(2)
        }

        private fun easeOutBounce(x: Double): Double {
            val n1 = 7.5625
            val d1 = 2.75
            return when {
                x < 1 / d1 -> n1 * x * x
                x < 2 / d1 -> { val t = x - 1.5 / d1; n1 * t * t + 0.75 }
                x < 2.5 / d1 -> { val t = x - 2.25 / d1; n1 * t * t + 0.9375 }
                else -> { val t = x - 2.625 / d1; n1 * t * t + 0.984375 }
            }
        }

        private fun hashWave(phase: Double): Double =
            sin(phase * 127.1 + 311.7) * 0.6 + cos(phase * 269.5 + 183.3) * 0.4

        /** Frame-rate independent damped spring easing (matches caption-style-v2.ts easeAt). */
        fun easeSpring(tSec: Double, stiffness: Double = 300.0, damping: Double = 18.0): Double {
            if (tSec <= 0.0) return 0.0
            val w0 = sqrt(stiffness)
            val zeta = damping / (2.0 * w0)
            return when {
                zeta < 1.0 -> {
                    val wd = w0 * sqrt(1.0 - zeta * zeta)
                    1.0 - exp(-zeta * w0 * tSec) * (cos(wd * tSec) + ((zeta * w0) / wd) * sin(wd * tSec))
                }
                abs(zeta - 1.0) < 1e-6 -> 1.0 - exp(-w0 * tSec) * (1.0 + w0 * tSec)
                else -> {
                    val r1 = -w0 * (zeta - sqrt(zeta * zeta - 1.0))
                    val r2 = -w0 * (zeta + sqrt(zeta * zeta - 1.0))
                    1.0 - (r2 * exp(r1 * tSec) - r1 * exp(r2 * tSec)) / (r2 - r1)
                }
            }
        }

        fun at(
            enter: IrTextMotionSpec?,
            exit: IrTextMotionSpec?,
            loop: IrTextMotionSpec?,
            startMs: Long,
            endMs: Long,
            tMs: Double,
        ): TextMotion {
            val activeEnter = enter?.takeIf { it.type != "none" && it.type in ENTER_TYPES && it.ms > 0 }
            val activeExit = exit?.takeIf { it.type != "none" && it.type in EXIT_TYPES && it.ms > 0 }
            val activeLoop = loop?.takeIf { it.type != "none" && it.type in LOOP_TYPES && it.ms > 0 }
            if (activeEnter == null && activeExit == null && activeLoop == null) return NONE

            val length = max(1L, endMs - startMs).toDouble()
            val elapsed = (tMs - startMs).coerceIn(0.0, length)
            val remaining = (endMs - tMs).coerceIn(0.0, length)
            val enterMs = if (activeEnter == null) 0.0 else min(activeEnter.ms.toDouble(), (length.toLong() / 2).toDouble())
            val exitMs = if (activeExit == null) 0.0 else min(activeExit.ms.toDouble(), length - enterMs)

            var opacity = 1.0
            var dx = 0.0
            var dy = 0.0
            var scale = 1.0
            var rot = 0.0
            var reveal = 1.0
            var skewX = 0.0
            var blur = 0.0
            var hue = 0.0
            var weightPulse = 0.0

            if (activeEnter != null && enterMs > 0 && elapsed < enterMs) {
                val p = elapsed / enterMs
                val e = easeOutCubic(p)
                when (activeEnter.type) {
                    "fade" -> opacity *= easeOutSine(p)
                    "pop" -> { scale *= 0.6 + 0.4 * easeOutBack(p); opacity *= min(1.0, p * 2.2) }
                    "zoom" -> { scale *= 0.35 + 0.65 * easeOutCirc(p); opacity *= easeOutQuad(p) }
                    "scale" -> { scale *= 0.72 + 0.28 * easeOutQuint(p); opacity *= e }
                    "spring-pop" -> {
                        val spr = easeSpring(elapsed / 1000.0, stiffness = 320.0, damping = 16.0)
                        scale *= 0.4 + 0.6 * spr
                        opacity *= min(1.0, p * 2.5)
                    }
                    "scale-down-in" -> {
                        val spr = easeSpring(elapsed / 1000.0, stiffness = 300.0, damping = 18.0)
                        scale *= 1.4 - 0.4 * spr
                        opacity *= e
                    }
                    "slide_up" -> { dy += (1 - easeOutCirc(p)) * SLIDE_Y; opacity *= e }
                    "slide_down" -> { dy -= (1 - easeOutCirc(p)) * SLIDE_Y; opacity *= e }
                    "slide_left" -> { dx += (1 - easeOutCirc(p)) * SLIDE_X; opacity *= e }
                    "slide_right" -> { dx -= (1 - easeOutCirc(p)) * SLIDE_X; opacity *= e }
                    "rise_up" -> { dy += (1 - e) * 0.14; scale *= 0.92 + 0.08 * e; opacity *= e }
                    "rise_down" -> { dy -= (1 - e) * 0.14; scale *= 0.92 + 0.08 * e; opacity *= e }
                    "blur_rise" -> {
                        val b = easeOutQuad(p)
                        dy += (1 - b) * 0.07
                        blur += (1 - b) * 10.0
                        opacity *= b
                    }
                    "blur-in" -> { dy += (1 - e) * 0.04; blur += (1 - e) * 8.0; opacity *= e }
                    "hook_left" -> {
                        val h = easeOutBack(p, 2.0)
                        dx -= (1 - h) * 0.18
                        skewX += (1 - e) * 12.0
                        opacity *= min(1.0, p * 2.0)
                    }
                    "hook_right" -> {
                        val h = easeOutBack(p, 2.0)
                        dx += (1 - h) * 0.18
                        skewX -= (1 - e) * 12.0
                        opacity *= min(1.0, p * 2.0)
                    }
                    "punch" -> {
                        val ex = easeOutExpo(p)
                        scale *= 1.65 - 0.65 * ex
                        opacity *= min(1.0, p * 3.0)
                    }
                    "slam" -> {
                        val ex = easeOutExpo(p)
                        scale *= 2.1 - 1.1 * ex
                        dy -= (1 - ex) * 0.06
                        opacity *= min(1.0, p * 4.0)
                    }
                    "wobble" -> {
                        val decay = 1 - p
                        rot += sin(p * PI * 5) * 12.0 * decay
                        scale *= 0.8 + 0.2 * e
                        opacity *= min(1.0, p * 2.2)
                    }
                    "drop" -> {
                        val b = easeOutBounce(p)
                        dy -= (1 - b) * 0.24
                        opacity *= min(1.0, p * 3.0)
                    }
                    "bounce" -> {
                        val b = easeOutBack(p, 2.6)
                        scale *= 0.55 + 0.45 * b
                        dy += (1 - b) * 0.06
                        opacity *= min(1.0, p * 2.5)
                    }
                    "spin_in" -> {
                        val s = easeOutBack(p, 1.4)
                        rot -= (1 - s) * 28.0
                        scale *= 0.65 + 0.35 * s
                        opacity *= easeOutSine(p)
                    }
                    "typewriter", "type_on" -> reveal = p
                    "expand" -> {
                        scale *= 0.25 + 0.75 * easeOutQuint(p)
                        skewX += (1 - e) * -4.0
                        opacity *= e
                    }
                    "mask-wipe" -> reveal = e
                    "flicker" -> {
                        val flick = hashWave(floor(p * 14))
                        opacity *= if (p > 0.8) 1.0 else if (flick > -0.15) 1.0 else 0.18
                    }
                    "glitch" -> {
                        val decay = 1 - p
                        val step = floor(p * 10)
                        dx += hashWave(step) * 0.035 * decay
                        skewX += hashWave(step + 3.1) * 16.0 * decay
                        opacity *= if (p < 0.1) 0.4 else 1.0
                    }
                    "soft_focus" -> {
                        val s = easeOutSine(p)
                        blur += (1 - s) * 14.0
                        scale *= 1.08 - 0.08 * s
                        opacity *= s
                    }
                }
            }

            if (activeExit != null && exitMs > 0 && remaining < exitMs) {
                val q = remaining / exitMs
                val e = easeOutCubic(q)
                when (activeExit.type) {
                    "fade" -> opacity *= easeOutSine(q)
                    "pop", "spring-pop" -> { scale *= 0.6 + 0.4 * e; opacity *= e }
                    "zoom" -> { scale *= 0.35 + 0.65 * easeOutCirc(q); opacity *= easeOutQuad(q) }
                    "scale" -> { scale *= 0.75 + 0.25 * easeOutQuint(q); opacity *= e }
                    "scale-down-in" -> { scale *= 1.0 + 0.2 * (1 - e); opacity *= e }
                    "slide_up" -> { dy -= (1 - easeOutCirc(q)) * SLIDE_Y; opacity *= e }
                    "slide_down" -> { dy += (1 - easeOutCirc(q)) * SLIDE_Y; opacity *= e }
                    "slide_left" -> { dx -= (1 - easeOutCirc(q)) * SLIDE_X; opacity *= e }
                    "slide_right" -> { dx += (1 - easeOutCirc(q)) * SLIDE_X; opacity *= e }
                    "rise_up" -> { dy -= (1 - e) * 0.12; opacity *= e }
                    "rise_down" -> { dy += (1 - e) * 0.12; opacity *= e }
                    "blur_rise", "blur-in" -> { dy -= (1 - e) * 0.06; blur += (1 - e) * 10.0; opacity *= e }
                    "hook_left" -> { dx -= (1 - e) * 0.18; skewX -= (1 - e) * 10.0; opacity *= e }
                    "hook_right" -> { dx += (1 - e) * 0.18; skewX += (1 - e) * 10.0; opacity *= e }
                    "punch", "slam" -> { scale *= 1.0 + 0.5 * (1 - easeOutExpo(q)); opacity *= e }
                    "wobble" -> { rot += sin((1 - q) * PI * 4) * 10.0 * (1 - q); opacity *= e }
                    "drop" -> { dy += (1 - q) * (1 - q) * 0.20; opacity *= e }
                    "bounce" -> { scale *= 0.65 + 0.35 * e; dy -= (1 - e) * 0.05; opacity *= e }
                    "spin_in" -> { rot += (1 - e) * 24.0; scale *= 0.7 + 0.3 * e; opacity *= e }
                    "typewriter", "type_on" -> reveal = q
                    "expand" -> { scale *= 0.35 + 0.65 * e; opacity *= e }
                    "mask-wipe" -> reveal = 1 - e
                    "flicker" -> opacity *= if (hashWave(floor((1 - q) * 12)) > 0) q else q * 0.25
                    "glitch" -> {
                        val step = floor((1 - q) * 8)
                        dx += hashWave(step) * 0.03 * (1 - q)
                        skewX += hashWave(step + 2.0) * 14.0 * (1 - q)
                        opacity *= e
                    }
                    "soft_focus" -> {
                        blur += (1 - easeOutSine(q)) * 12.0
                        opacity *= easeOutSine(q)
                    }
                }
            }

            if (activeLoop != null && activeLoop.ms > 0) {
                val phase = (elapsed % activeLoop.ms) / activeLoop.ms
                val s = sin(2 * PI * phase)
                val c = cos(2 * PI * phase)
                when (activeLoop.type) {
                    "pulse" -> scale *= 1 + 0.06 * s
                    "wiggle" -> rot += 4 * s
                    "bounce" -> dy -= 0.02 * abs(s)
                    "float" -> dy += 0.014 * s
                    "sway" -> { dx += 0.012 * s; rot += 2.2 * c }
                    "drift" -> { dx += 0.018 * s; dy += 0.008 * sin(4 * PI * phase) }
                    "wave" -> { dy += 0.012 * s; skewX += 3.5 * c }
                    "jitter" -> {
                        val step = floor(phase * 16)
                        dx += hashWave(step) * 0.009
                        dy += hashWave(step + 5.7) * 0.009
                    }
                    "shake" -> dx += sin(2 * PI * phase * 6) * 0.016
                    "jiggle" -> {
                        rot += sin(2 * PI * phase * 3) * 5.0
                        scale *= 1 + 0.035 * cos(2 * PI * phase * 3)
                    }
                    "flicker" -> opacity *= if (hashWave(floor(phase * 12)) > -0.55) 1.0 else 0.42
                    "rainbow" -> hue = (phase * 360.0) % 360.0
                    "font_shuffle" -> {
                        weightPulse = sin(2 * PI * floor(phase * 4) / 4.0)
                        scale *= 1 + 0.03 * weightPulse
                        skewX += 3.0 * weightPulse
                    }
                }
            }

            return TextMotion(
                opacity = opacity.coerceIn(0.0, 1.0),
                dx = dx,
                dy = dy,
                scale = scale,
                rotationDeg = rot,
                reveal = reveal.coerceIn(0.0, 1.0),
                skewXDeg = skewX,
                blurPx = max(0.0, blur),
                hueShiftDeg = hue,
                weightPulse = weightPulse,
            )
        }
    }
}
