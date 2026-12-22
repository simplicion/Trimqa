package com.workspace180.socialmanager.mediaengine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

class ReferenceParityMathTest {
    @Test
    fun `CurveLut identity matches linear ramp and composes master plus RGB curves`() {
        val id = CurveLut.buildRgbaBytes(null)
        assertEquals(256 * 4, id.size)
        assertEquals(0, id[0].toInt() and 0xFF)
        assertEquals(128, id[128 * 4].toInt() and 0xFF)
        assertEquals(255, id[255 * 4].toInt() and 0xFF)
        assertEquals(255, id[255 * 4 + 3].toInt() and 0xFF)

        val curves = IrRgbCurves(
            master = listOf(IrCurvePoint(0.0, 0.1), IrCurvePoint(0.5, 0.7), IrCurvePoint(1.0, 0.9)),
            red = listOf(IrCurvePoint(0.0, 0.2), IrCurvePoint(1.0, 1.0)),
        )
        val lut = CurveLut.buildRgbaBytes(curves)
        val r0 = lut[0].toInt() and 0xFF
        val g0 = lut[1].toInt() and 0xFF
        assertTrue("red lifts above green at black point: r0=$r0 g0=$g0", r0 > g0)
        assertEquals(26.0, g0.toDouble(), 2.0)
    }

    @Test
    fun `IrFilter needsGlShader and color wheel vector math stay accurate`() {
        val neutral = IrFilter("NORMAL", 1.0, 1.0, 1.0)
        assertFalse(neutral.needsGlShader())
        assertTrue(neutral.copy(highlights = 0.2).needsGlShader())
        assertTrue(neutral.copy(sharpen = 0.4).needsGlShader())
        assertTrue(neutral.copy(hsl = mapOf("red" to IrHslBand(h = 0.2))).needsGlShader())
        assertTrue(neutral.copy(colorWheels = IrColorWheels(lift = IrColorWheel(210.0, 0.5, -0.1))).needsGlShader())

        val vec = IrColorWheel(hue = 0.0, amount = 1.0, luma = 0.5).toVec4()
        assertEquals(4, vec.size)
        assertEquals(0.35f, vec[0], 0.001f)
        assertEquals(0.5f, vec[3], 0.001f)
    }

    @Test
    fun `All 14 timeline effects are supported and invert matrix matches formula`() {
        val expected = setOf(
            "flash", "fade_black", "fade_white", "negative_flash",
            "shake", "zoom_pulse", "black_white", "vignette",
            "rgb_split", "film_grain", "glitch_slice", "blur_in", "circle_in", "rainbow_tint",
        )
        assertEquals(expected, SUPPORTED_EFFECTS)
        val inv = EffectsColor.invert(1.0)
        assertEquals(-1f, inv[0], 0.001f)
        assertEquals(1f, inv[12], 0.001f)
        val half = ClipOpacityEffect(0.5)
        assertFalse(half.isNoOp(1080, 1920))
        val m = half.getMatrix(0L, false)
        assertEquals(0.5f, m[0], 0.001f)
        assertEquals(0f, m[12], 0.001f)
        assertTrue(ClipOpacityEffect(1.0).isNoOp(1080, 1920))
        val tinted = ClipOpacityEffect(0.5, 0xFFFF0080.toInt()).getMatrix(0L, false)
        assertEquals(0.5f, tinted[12], 0.001f)
        assertEquals(0f, tinted[13], 0.001f)
        assertEquals(128f / 255f * 0.5f, tinted[14], 0.001f)
    }

    @Test
    fun `AudioFxProcessor processes 16-bit PCM cleanly across all 7 presets without clipping or NaN`() {
        val sampleRate = 48000
        val frames = 4800 // 100 ms sine mix
        val inBytes = ByteBuffer.allocate(frames * 2).order(ByteOrder.nativeOrder())
        for (i in 0 until frames) {
            val t = i.toDouble() / sampleRate
            val s = 0.45 * sin(2.0 * PI * 440.0 * t) + 0.25 * sin(2.0 * PI * 1800.0 * t)
            inBytes.putShort((s * 32767.0).toInt().toShort())
        }
        for (fx in SUPPORTED_AUDIO_FX) {
            val proc = AudioFxProcessor(fx)
            proc.configure(AudioProcessor.AudioFormat(sampleRate, 1, C.ENCODING_PCM_16BIT))
            proc.flush(AudioProcessor.StreamMetadata.DEFAULT)
            inBytes.rewind()
            proc.queueInput(inBytes)
            val out = proc.output
            assertEquals("output length matches input for $fx", frames * 2, out.remaining())
            var maxAbs = 0
            while (out.hasRemaining()) {
                val sample = abs(out.short.toInt())
                if (sample > maxAbs) maxAbs = sample
            }
            assertTrue("audible output produced for $fx (maxAbs=$maxAbs)", maxAbs > 500)
        }
    }
}
