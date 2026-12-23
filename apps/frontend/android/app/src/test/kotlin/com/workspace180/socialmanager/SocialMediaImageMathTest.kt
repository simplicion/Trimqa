package com.workspace180.socialmanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SocialMediaImageMathTest {
    @Test
    fun `9_16 screenshot fits into 4_5 (1080x1350) without cover-cropping text`() {
        val plan = SocialMediaImageMath.computeFitPlan(1080, 1920)
        assertEquals(1080, plan.outWidth)
        assertEquals(1350, plan.outHeight)
        assertFalse(plan.useCoverCrop)
        assertTrue(plan.drawWidth <= plan.outWidth)
        assertTrue(plan.drawHeight <= plan.outHeight)
    }

    @Test
    fun `ultra-wide 2_5_1 banner clamps to ~1_91_1 with even dimensions`() {
        val plan = SocialMediaImageMath.computeFitPlan(2500, 1000)
        assertEquals(1080, plan.outWidth)
        assertEquals(0, plan.outWidth % 2)
        assertEquals(0, plan.outHeight % 2)
        val aspect = plan.outWidth.toDouble() / plan.outHeight.toDouble()
        assertTrue("Expected aspect in [1.89, 1.92], got $aspect", aspect in 1.89..1.92)
    }

    @Test
    fun `square image forced to 4_5 carousel slide 1 outputs 1080x1350`() {
        val plan = SocialMediaImageMath.computeFitPlan(1080, 1080, forceAspect = 0.8)
        assertEquals(1080, plan.outWidth)
        assertEquals(1350, plan.outHeight)
        assertFalse(plan.useCoverCrop)
    }

    @Test
    fun `close 4_5 ratio uses clean cover crop with zero border slivers`() {
        val plan = SocialMediaImageMath.computeFitPlan(1000, 1280)
        assertEquals(0, plan.outWidth % 2)
        assertEquals(0, plan.outHeight % 2)
        assertTrue(plan.useCoverCrop)
    }

    @Test
    fun `sanitizeGalleryName strips illegal path characters`() {
        assertEquals("a_b_c_d.jpg", SocialMediaImageMath.sanitizeGalleryName("a/b:c*d.jpg", "fallback.jpg"))
        assertEquals("fallback.png", SocialMediaImageMath.sanitizeGalleryName("   ", "fallback.png"))
    }
}
