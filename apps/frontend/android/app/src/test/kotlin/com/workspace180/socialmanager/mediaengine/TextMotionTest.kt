package com.workspace180.socialmanager.mediaengine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TextMotionTest {
    @Test
    fun allExpandedMotionTypesAreRegistered() {
        assertTrue(TextMotion.ENTER_TYPES.containsAll(listOf(
            "fade", "pop", "zoom", "scale", "slide_up", "slide_down", "slide_left", "slide_right",
            "rise_up", "rise_down", "blur_rise",
            "hook_left", "hook_right", "punch", "slam", "wobble", "drop",
            "bounce", "spin_in", "typewriter", "type_on", "expand",
            "flicker", "glitch", "soft_focus",
            "spring-pop", "scale-down-in", "blur-in", "mask-wipe",
        )))
        assertTrue(TextMotion.LOOP_TYPES.containsAll(listOf(
            "float", "pulse", "sway", "drift", "wave",
            "jitter", "shake", "jiggle", "flicker",
            "rainbow", "font_shuffle", "wiggle", "bounce",
        )))
    }

    @Test
    fun everyEnterExitAndLoopMotionProducesFiniteClampedValues() {
        val sampleTimes = listOf(0.0, 50.0, 200.0, 400.0, 1000.0, 1600.0, 1800.0, 2000.0)
        for (enter in TextMotion.ENTER_TYPES) {
            for (t in sampleTimes) {
                val m = TextMotion.at(IrTextMotionSpec(enter, 400), null, null, 0, 2000, t)
                assertFinite(enter, t, m)
            }
            val settled = TextMotion.at(IrTextMotionSpec(enter, 400), null, null, 0, 2000, 1000.0)
            assertEquals("$enter settled opacity", 1.0, settled.opacity, 1e-4)
            assertEquals("$enter settled scale", 1.0, settled.scale, 1e-4)
        }
        for (exit in TextMotion.EXIT_TYPES) {
            for (t in sampleTimes) {
                val m = TextMotion.at(null, IrTextMotionSpec(exit, 400), null, 0, 2000, t)
                assertFinite("exit:$exit", t, m)
            }
        }
        for (loop in TextMotion.LOOP_TYPES) {
            for (t in sampleTimes) {
                val m = TextMotion.at(null, null, IrTextMotionSpec(loop, 1000), 0, 2000, t)
                assertFinite("loop:$loop", t, m)
            }
        }
    }

    private fun assertFinite(name: String, t: Double, m: TextMotion) {
        assertTrue("$name@$t opacity finite", m.opacity.isFinite() && m.opacity in 0.0..1.0)
        assertTrue("$name@$t dx finite", m.dx.isFinite())
        assertTrue("$name@$t dy finite", m.dy.isFinite())
        assertTrue("$name@$t scale finite", m.scale.isFinite() && m.scale >= 0.0)
        assertTrue("$name@$t rot finite", m.rotationDeg.isFinite())
        assertTrue("$name@$t reveal finite", m.reveal.isFinite())
        assertTrue("$name@$t skew finite", m.skewXDeg.isFinite())
        assertTrue("$name@$t blur finite", m.blurPx.isFinite() && m.blurPx >= 0.0)
        assertTrue("$name@$t hue finite", m.hueShiftDeg.isFinite())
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
