package com.workspace180.socialmanager

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Pure JVM-testable geometry & safety helpers for social media JPEG normalization
 * (Instagram 4:5–1.91:1, Facebook, LinkedIn). Shared by `MainActivity.encodeImageForSocialPlatform`
 * so CI unit tests verify every ratio clamp, carousel slide lock, and filename guard without an emulator.
 */
object SocialMediaImageMath {
    const val DEFAULT_MIN_ASPECT = 0.8
    const val DEFAULT_MAX_ASPECT = 1.91
    const val COVER_CROP_TOLERANCE = 0.12
    const val DEFAULT_MAX_WIDTH = 1080
    const val DEFAULT_MAX_HEIGHT_PORTRAIT = 1350

    data class FitPlan(
        val outWidth: Int,
        val outHeight: Int,
        val useCoverCrop: Boolean,
        val drawLeft: Float,
        val drawTop: Float,
        val drawWidth: Float,
        val drawHeight: Float,
    )

    fun computeTargetSize(
        srcWidth: Int,
        srcHeight: Int,
        minAspect: Double = DEFAULT_MIN_ASPECT,
        maxAspect: Double = DEFAULT_MAX_ASPECT,
        forceAspect: Double? = null,
        maxWidth: Int = DEFAULT_MAX_WIDTH,
    ): Pair<Int, Int> {
        require(srcWidth > 0 && srcHeight > 0) { "Source dimensions must be positive" }
        val srcAspect = srcWidth.toDouble() / srcHeight.toDouble()
        val targetAspect = forceAspect ?: min(maxAspect, max(minAspect, srcAspect))

        var outW = if (forceAspect != null) min(maxWidth, 1080) else min(maxWidth, max(600, srcWidth))
        var outH = (outW / targetAspect).roundToInt()
        if (outH > DEFAULT_MAX_HEIGHT_PORTRAIT && abs(targetAspect - 0.8) < 0.02) {
            outW = 1080
            outH = DEFAULT_MAX_HEIGHT_PORTRAIT
        }
        if (outW % 2 != 0) outW += 1
        if (outH % 2 != 0) outH += 1
        return outW to outH
    }

    fun computeFitPlan(
        srcWidth: Int,
        srcHeight: Int,
        minAspect: Double = DEFAULT_MIN_ASPECT,
        maxAspect: Double = DEFAULT_MAX_ASPECT,
        forceAspect: Double? = null,
        maxWidth: Int = DEFAULT_MAX_WIDTH,
    ): FitPlan {
        val (outW, outH) = computeTargetSize(srcWidth, srcHeight, minAspect, maxAspect, forceAspect, maxWidth)
        val srcAspect = srcWidth.toDouble() / srcHeight.toDouble()
        val outAspect = outW.toDouble() / outH.toDouble()
        val ratioDiff = abs(srcAspect - outAspect) / outAspect
        val useCoverCrop = ratioDiff <= COVER_CROP_TOLERANCE
        val scale = if (useCoverCrop) {
            max(outW.toDouble() / srcWidth, outH.toDouble() / srcHeight)
        } else {
            min(outW.toDouble() / srcWidth, outH.toDouble() / srcHeight)
        }
        val drawW = (srcWidth * scale).toFloat()
        val drawH = (srcHeight * scale).toFloat()
        val drawLeft = ((outW - drawW) / 2.0).toFloat()
        val drawTop = ((outH - drawH) / 2.0).toFloat()
        return FitPlan(outW, outH, useCoverCrop, drawLeft, drawTop, drawW, drawH)
    }

    fun sanitizeGalleryName(raw: String?, fallback: String): String {
        val chosen = raw?.takeIf { it.isNotBlank() } ?: fallback
        return chosen.replace(Regex("[\\\\/:*?\"<>|]"), "_")
    }
}
