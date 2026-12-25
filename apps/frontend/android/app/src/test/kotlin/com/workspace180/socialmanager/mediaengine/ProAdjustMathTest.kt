package com.workspace180.socialmanager.mediaengine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProAdjustMathTest {
    @Test
    fun parsesAll15ParametersAndHslBandsCleanly() {
        val parsed = ProAdjustParams.fromMap(
            mapOf(
                "brightness" to 1.12,
                "contrast" to 1.2,
                "saturation" to 1.15,
                "exposure" to 0.35,
                "temperature" to 0.25,
                "tint" to -0.1,
                "highlights" to -0.3,
                "shadows" to 0.4,
                "whites" to 0.15,
                "blacks" to -0.2,
                "clarity" to 0.3,
                "vibrance" to 0.25,
                "sharpen" to 0.45,
                "vignette" to 0.35,
                "fade" to 0.1,
                "noiseReduction" to 0.2,
                "opacity" to 0.85,
                "hsl" to mapOf(
                    "red" to mapOf("h" to 0.1, "s" to 0.2, "l" to -0.1),
                    "blue" to mapOf("h" to -0.2, "s" to 0.3, "l" to 0.0),
                ),
            )
        )

        assertTrue(parsed.needsShader())
        assertTrue(parsed.hasHsl)
        assertEquals(1.12f, parsed.brightness, 1e-4f)
        assertEquals(-0.2f, parsed.blacks, 1e-4f)
        assertEquals(0.3f, parsed.clarity, 1e-4f)
        assertEquals(0.85f, parsed.opacity, 1e-4f)
        assertEquals(0.1f, parsed.hsl[0], 1e-4f)
        assertEquals(-0.2f, parsed.hsl[5 * 3], 1e-4f)
    }

    @Test
    fun neutralParametersReportNoShaderNeeded() {
        val neutral = ProAdjustParams.fromMap(emptyMap())
        assertFalse(neutral.needsShader())
        assertFalse(neutral.hasHsl)
    }
}
