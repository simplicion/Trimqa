package com.workspace180.socialmanager.mediaengine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TextMotionTest {
    @Test
    fun allExpandedMotionTypesAreRegistered() {
        assertTrue(TextMotion.ENTER_TYPES.containsAll(listOf(
            "fade", "pop", "zoom", "scale", "slide_up", "rise_up", "blur_rise",
            "hook_left", "hook_right", "punch", "slam", "wobble", "drop",
            "bounce", "spin_in", "typewriter", "type_on", "expand",
            "flicker", "glitch", "soft_focus",
        )))
        assertTrue(TextMotion.LOOP_TYPES.containsAll(listOf(
            "float", "pulse", "sway", "drift", "wave",
            "jitter", "shake", "jiggle", "flicker",
            "rainbow", "font_shuffle",
        )))
    }

    @Test
    fun slamStartsOversizedAndSettlesToUnity() {
        val start = TextMotion.at(IrTextMotionSpec("slam", 400), null, null, 0, 2000, 0.0)
        val mid = TextMotion.at(IrTextMotionSpec("slam", 400), null, null, 0, 2000, 100.0)
        val done = TextMotion.at(IrTextMotionSpec("slam", 400), null, null, 0, 2000, 600.0)
        assertTrue("slam starts scaled up", start.scale > 1.8)
        assertTrue("slam shrinks towards 1", mid.scale < start.scale && mid.scale >= 1.0)
        assertEquals(1.0, done.scale, 1e-6)
        assertEquals(1.0, done.opacity, 1e-6)
    }

    @Test
    fun blurRiseAppliesBlurAndVerticalOffset() {
        val start = TextMotion.at(IrTextMotionSpec("blur_rise", 400), null, null, 0, 2000, 0.0)
        val end = TextMotion.at(IrTextMotionSpec("blur_rise", 400), null, null, 0, 2000, 500.0)
        assertTrue(start.blurPx > 5.0)
        assertTrue(start.dy > 0.03)
        assertEquals(0.0, end.blurPx, 1e-6)
        assertEquals(0.0, end.dy, 1e-6)
    }

    @Test
    fun rainbowCyclesFullHueSpectrum() {
        val q1 = TextMotion.at(null, null, IrTextMotionSpec("rainbow", 1000), 0, 2000, 250.0)
        val q2 = TextMotion.at(null, null, IrTextMotionSpec("rainbow", 1000), 0, 2000, 500.0)
        assertEquals(90.0, q1.hueShiftDeg, 1e-3)
        assertEquals(180.0, q2.hueShiftDeg, 1e-3)
    }
}
