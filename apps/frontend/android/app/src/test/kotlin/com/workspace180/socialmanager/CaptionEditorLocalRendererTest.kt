package com.workspace180.socialmanager

import androidx.media3.common.util.UnstableApi
import com.workspace180.socialmanager.mediaengine.CaptionEditorLocalRenderer
import com.workspace180.socialmanager.mediaengine.CaptionEditorLocalRenderer.CaptionSeg
import com.workspace180.socialmanager.mediaengine.CaptionEditorLocalRenderer.SilenceWindow
import com.workspace180.socialmanager.mediaengine.CaptionEditorLocalRenderer.WordSpan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(UnstableApi::class)
class CaptionEditorLocalRendererTest {

    @Test
    fun `resolveFontAssetPath maps bundled Google Fonts and weights`() {
        assertEquals("fonts/Anton-400.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Anton", 800))
        assertEquals("fonts/Baloo2-800.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Baloo 2", 800))
        assertEquals("fonts/Baloo2-600.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Baloo 2", 600))
        assertEquals("fonts/BebasNeue-400.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Bebas Neue", 700))
        assertEquals("fonts/Montserrat-900.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Montserrat", 900))
        assertEquals("fonts/Inter-400.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Inter", 400))
        assertEquals("fonts/PlayfairDisplay-800.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Playfair Display", 800))
        assertEquals("fonts/Syne-800.ttf", CaptionEditorLocalRenderer.resolveFontAssetPath("Syne", 800))
    }

    @Test
    fun `buildFillerCuts detects fillers and stutters and remaps EDL segments accurately`() {
        val words = listOf(
            WordSpan("This", 0L, 300L),
            WordSpan("um", 350L, 750L),
            WordSpan("works", 800L, 1200L),
            WordSpan("works", 1250L, 1550L),
            WordSpan("fast", 1600L, 2000L),
        )
        val cuts = CaptionEditorLocalRenderer.buildFillerCuts(words)
        assertEquals(2, cuts.size)
        val segs = listOf(CaptionSeg("This um works works fast", 0L, 2000L, words))
        val remapped = CaptionEditorLocalRenderer.remapSegmentsForCuts(segs, cuts, stripFillers = true)
        assertEquals(1, remapped.size)
        assertEquals("This works fast", remapped[0].text)
        assertTrue(remapped[0].endMs < 2000L)
    }

    @Test
    fun `mergeCutWindows merges overlapping silence and filler windows`() {
        val merged = CaptionEditorLocalRenderer.mergeCutWindows(
            listOf(SilenceWindow(500L, 1200L)),
            listOf(SilenceWindow(1100L, 1600L), SilenceWindow(2200L, 2600L)),
        )
        assertEquals(2, merged.size)
        assertEquals(SilenceWindow(500L, 1600L), merged[0])
        assertEquals(SilenceWindow(2200L, 2600L), merged[1])
        assertEquals(500L, CaptionEditorLocalRenderer.remapTimestampMs(2000L, listOf(SilenceWindow(500L, 2000L))))
    }

    @Test
    fun `computeColorRgbMatrix handles presets, 0-centered safety, and enhanceVideoQuality`() {
        val identity = CaptionEditorLocalRenderer.computeColorRgbMatrix(
            preset = "none", exposure = 0.0, contrast = 1.0, saturation = 1.0, brightness = 1.0,
            clarity = 0.0, vibrance = 0.0, temperature = 0.0, tint = 0.0,
            shadows = 0.0, highlights = 0.0, whites = 0.0, blacks = 0.0, fade = 0.0,
            enhanceVideoQuality = false,
        )
        assertEquals(16, identity.size)
        assertEquals(1f, identity[0], 0.001f)
        assertEquals(1f, identity[15], 0.001f)

        // Contrast=0.0 safety guard must NOT zero out RGB channels
        val safeContrast = CaptionEditorLocalRenderer.computeColorRgbMatrix(
            preset = "none", exposure = 0.0, contrast = 0.0, saturation = 1.0, brightness = 0.0,
            clarity = 0.0, vibrance = 0.0, temperature = 0.0, tint = 0.0,
            shadows = 0.0, highlights = 0.0, whites = 0.0, blacks = 0.0, fade = 0.0,
            enhanceVideoQuality = true,
        )
        assertTrue(safeContrast[0] > 1.0f)

        val noir = CaptionEditorLocalRenderer.computeColorRgbMatrix(
            preset = "moody_noir", exposure = 0.0, contrast = 1.0, saturation = 1.0, brightness = 1.0,
            clarity = 0.0, vibrance = 0.0, temperature = 0.0, tint = 0.0,
            shadows = 0.0, highlights = 0.0, whites = 0.0, blacks = 0.0, fade = 0.0,
            enhanceVideoQuality = false,
        )
        // Luma row columns sum cleanly to grayscale
        assertEquals(noir[0], noir[1], 0.001f)
        assertEquals(noir[1], noir[2], 0.001f)
    }

    @Test
    fun `keyword emphasis and emoji lookup match Flutter CaptionTools`() {
        val money = CaptionEditorLocalRenderer.detectKeywordEmphasis(listOf("Make", "10", "crore", "profit"), 0xFFFFE600.toInt())
        assertNotNull(money)
        assertEquals(2, money!!.first)
        assertEquals(0xFF22C55E.toInt(), money.second)

        val warning = CaptionEditorLocalRenderer.detectKeywordEmphasis(listOf("Avoid", "this", "mistake"), 0xFFFFE600.toInt())
        assertNotNull(warning)
        assertEquals(0, warning!!.first)
        assertEquals(0xFFEF4444.toInt(), warning.second)

        assertNotNull(CaptionEditorLocalRenderer.suggestEmojiForWord("viral!"))
        assertNull(CaptionEditorLocalRenderer.suggestEmojiForWord("hello"))
    }

    @Test
    fun `wrapBottomHeavyLines keeps 2 lines balanced and avoidFacesY dodges face rect`() {
        val words = listOf(
            WordSpan("Stop", 0, 200),
            WordSpan("scrolling", 200, 500),
            WordSpan("and", 500, 700),
            WordSpan("build", 700, 1000),
            WordSpan("today", 1000, 1400),
        )
        val (lines, shrink) = CaptionEditorLocalRenderer.wrapBottomHeavyLines(words, maxLines = 2, maxLineW = 450f, spaceW = 16f) {
            it.length * 36f
        }
        assertEquals(2, lines.size)
        assertTrue(shrink <= 1.0f && shrink >= 0.76f)

        val movedY = CaptionEditorLocalRenderer.avoidFacesY(
            cy = 960f,
            blockH = 180f,
            left = 100f,
            right = 980f,
            faceRects = listOf(floatArrayOf(300f, 800f, 750f, 1150f)),
            safeTop = 220f,
            safeBottom = 1440f,
            h = 1920f,
        )
        assertTrue(movedY < 800f || movedY > 1150f)
    }

    @Test
    fun `safeZoneMargins1080x1920 matches CaptionV2Math kSafeZones across platforms`() {
        val reels = CaptionEditorLocalRenderer.safeZoneMargins1080x1920("reels")
        assertEquals(270f, reels[0], 0.1f)
        assertEquals(670f, reels[1], 0.1f)
        assertEquals(65f, reels[2], 0.1f)
        assertEquals(120f, reels[3], 0.1f)

        val tiktok = CaptionEditorLocalRenderer.safeZoneMargins1080x1920("tiktok")
        assertEquals(220f, tiktok[0], 0.1f)
        assertEquals(480f, tiktok[1], 0.1f)
        assertEquals(60f, tiktok[2], 0.1f)
        assertEquals(140f, tiktok[3], 0.1f)

        val none = CaptionEditorLocalRenderer.safeZoneMargins1080x1920("none")
        assertEquals(0f, none.sum(), 0.01f)
    }
}
