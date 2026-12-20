package com.workspace180.socialmanager.mediaengine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class Scene2DOverlayTest {
    private fun sampleNode() = IrNode2D(
        id = "vec",
        type = "svgPath",
        x = 0.5,
        y = 0.5,
        width = 0.25,
        height = 0.25,
        scaleX = 1.0,
        scaleY = 1.0,
        rotationDeg = 0.0,
        opacity = 1.0,
        startMs = 0L,
        endMs = null,
        enter = "easeOutCubic",
        enterDurationMs = 360L,
        enterOffsetY = 0.03,
        keyframes = emptyList(),
        fill = null,
        stroke = parseColor2D("#176B53"),
        strokeWidthPx = 6f,
        radiusPx = 0f,
        shadowBlurPx = 0f,
        shadowColor = null,
        pathData = "M 10 80 L 90 20",
        viewBoxW = 100f,
        viewBoxH = 100f,
        sweepAngleDeg = 270f,
        drawProgress = 1.0,
        x2 = null,
        y2 = null,
        text = null,
        subtext = null,
        fontFamily = "Inter",
        fontWeight = 700,
        fontSizePx = 44f,
        align = "center",
        textColor = null,
        accentColor = null,
        fromValue = null,
        toValue = null,
        prefix = "",
        suffix = "",
        decimals = 0,
        items = emptyList(),
        points = emptyList(),
        rows = emptyList(),
        barsCount = 20,
        kicker = null,
        children = emptyList(),
    )

    @Test
    fun evaluatesSpringCurvesColorsAndSplitScreenTransform() {
        val scene = IrScene2D(
            id = "sc_hook",
            startMs = 0L,
            endMs = 4000L,
            templateId = "warm_cream_editorial",
            role = "split_demo",
            backdrop = IrBackdrop2D(
                mode = "radialGlow",
                primaryColor = parseColor2D("#FBF7F2") ?: 0,
                secondaryColor = null,
                accentColor = parseColor2D("#E86A33"),
                glowX = 0.5f,
                glowY = 0.3f,
                glowRadius = 0.65f,
                gridSpacingPx = 48f,
                gridOpacity = 0.14f,
            ),
            videoSlot = IrVideoSlot2D(
                layout = "split_bottom",
                splitRatio = 0.42,
                dividerColor = parseColor2D("#E86A33"),
                dividerWave = true,
            ),
            nodes = listOf(sampleNode()),
        )

        assertEquals(0.0, Scene2DEasing.eval(0.0, "easeOutCubic"), 1e-6)
        assertEquals(1.0, Scene2DEasing.eval(1.0, "easeOutCubic"), 1e-6)
        assertTrue(Scene2DEasing.eval(0.5, "spring") > 0.4)
        assertTrue(Scene2DEasing.eval(0.85, "easeOutBack") > 0.99)

        assertEquals(0xFFFBF7F2.toInt(), parseColor2D("#FBF7F2"))
        assertNotNull(parseColor2D("rgba(232, 106, 51, 0.5)"))
        assertEquals(0xFF000000.toInt(), parseColor2D("#000000"))

        val noopTransform = SplitScreenVideoTransform(emptyList())
        assertTrue(noopTransform.isNoOp(1080, 1920))
        val splitTransform = SplitScreenVideoTransform(listOf(scene))
        assertFalse(splitTransform.isNoOp(1080, 1920))
    }

    @Test
    fun audioSynthGeneratesValid48kHzStereoWavAndBoundedPcm() {
        for (sfxType in listOf("pop", "click", "whoosh", "snap", "chime")) {
            val pcm = AudioSynth.genSfxSamples(sfxType)
            assertTrue("$sfxType should produce PCM samples", pcm.size > 1000)
            assertTrue("$sfxType peak must be finite and non-zero", pcm.maxOf { abs(it) } > 0.05f)
            assertTrue("$sfxType must not clip beyond [-1,1]", pcm.all { it in -1.0f..1.0f })

            val wav = AudioSynth.encodeStereoWav(pcm)
            assertEquals(44 + pcm.size * 4, wav.size)
            assertEquals("RIFF", String(wav.copyOfRange(0, 4)))
            assertEquals("WAVE", String(wav.copyOfRange(8, 12)))
            assertEquals("data", String(wav.copyOfRange(36, 40)))
            // Sample rate = 48000 (little endian at bytes 24..27)
            val sr = (wav[24].toInt() and 0xFF) or
                ((wav[25].toInt() and 0xFF) shl 8) or
                ((wav[26].toInt() and 0xFF) shl 16) or
                ((wav[27].toInt() and 0xFF) shl 24)
            assertEquals(48000, sr)
        }

        for (mood in listOf("lofi_rhodes", "minimal_pulse", "ambient_pulse")) {
            val music = AudioSynth.genMusicSamples(mood = mood, bpm = 100, bars = 2)
            assertTrue("$mood should generate multi-second PCM buffer", music.size > 48000 * 4)
            assertTrue("$mood must stay within [-0.95, 0.95]", music.all { it in -0.95f..0.95f })
        }
    }
}
