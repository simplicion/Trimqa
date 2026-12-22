package com.workspace180.socialmanager.mediaengine

import android.content.Context
import android.media.MediaMetadataRetriever
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * AI narration on the phone: supports single-line and multi-sentence chunked synthesis on-device
 * via Android TextToSpeech, stitching sentence WAV chunks into one gapless WAV and returning
 * per-sentence `{text, startMs, endMs}` timings for word/caption synchronization.
 */
object SpeechSynth {
    private const val INIT_TIMEOUT_S = 10L
    private const val SYNTH_TIMEOUT_S = 60L

    private fun resolveAndApplyLanguage(tts: TextToSpeech, languageTag: String?): Locale? {
        for (tag in TtsLocaleResolver.resolveCandidates(languageTag)) {
            val locale = if (tag == "default") Locale.getDefault() else Locale.forLanguageTag(tag)
            val result = tts.setLanguage(locale)
            if (result != TextToSpeech.LANG_MISSING_DATA && result != TextToSpeech.LANG_NOT_SUPPORTED) {
                return locale
            }
        }
        return null
    }

    fun synthesize(context: Context, text: String, outputPath: String, languageTag: String?, rate: Float, pitch: Float): Map<String, Any> {
        val clean = text.trim()
        if (clean.isEmpty()) throw MediaEngineError("INVALID_ARGS", "Type the narration text first")
        val maxLen = TextToSpeech.getMaxSpeechInputLength().coerceAtLeast(800)
        if (clean.length <= maxLen && !clean.contains('\n')) {
            return synthesizeSingle(context, clean, outputPath, languageTag, rate, pitch)
        }
        return synthesizeSegmented(context, splitSentences(clean, maxLen), outputPath, languageTag, rate, pitch)
    }

    private fun splitSentences(text: String, maxLen: Int): List<String> {
        val raw = text.split(Regex("(?<=[.!?\\n])\\s+")).map { it.trim() }.filter { it.isNotEmpty() }
        val out = mutableListOf<String>()
        for (chunk in raw) {
            if (chunk.length <= maxLen) {
                out.add(chunk)
            } else {
                var i = 0
                while (i < chunk.length) {
                    val end = minOf(chunk.length, i + maxLen)
                    out.add(chunk.substring(i, end).trim())
                    i = end
                }
            }
        }
        return out.ifEmpty { listOf(text) }
    }

    private fun synthesizeSingle(context: Context, clean: String, outputPath: String, languageTag: String?, rate: Float, pitch: Float): Map<String, Any> {
        val ready = CountDownLatch(1)
        var status = TextToSpeech.ERROR
        val tts = TextToSpeech(context.applicationContext) { s -> status = s; ready.countDown() }
        try {
            if (!ready.await(INIT_TIMEOUT_S, TimeUnit.SECONDS) || status != TextToSpeech.SUCCESS) {
                throw MediaEngineError("TTS_NOT_AVAILABLE", "This phone has no text-to-speech engine ready. Install or enable one in Settings > Accessibility > Text-to-speech.")
            }
            val locale = resolveAndApplyLanguage(tts, languageTag)
            if (locale == null) {
                throw MediaEngineError("TTS_LANGUAGE_UNAVAILABLE", "No text-to-speech voice for ${languageTag ?: "default"} on this phone. Download it in Settings > Text-to-speech.")
            }
            tts.setSpeechRate(rate.coerceIn(0.5f, 2f))
            tts.setPitch(pitch.coerceIn(0.5f, 2f))
            val out = File(outputPath)
            out.parentFile?.mkdirs()
            out.delete()
            synthChunk(tts, clean, out, "narration_0")
            val durationMs = readDurationMs(out)
            return mapOf(
                "path" to out.path,
                "durationMs" to durationMs,
                "segments" to listOf(mapOf("text" to clean, "startMs" to 0L, "endMs" to durationMs)),
            )
        } finally {
            tts.shutdown()
        }
    }

    private fun synthesizeSegmented(context: Context, parts: List<String>, outputPath: String, languageTag: String?, rate: Float, pitch: Float): Map<String, Any> {
        val ready = CountDownLatch(1)
        var status = TextToSpeech.ERROR
        val tts = TextToSpeech(context.applicationContext) { s -> status = s; ready.countDown() }
        val tmpDir = File(context.cacheDir, "tts_seg_${System.nanoTime()}").apply { mkdirs() }
        try {
            if (!ready.await(INIT_TIMEOUT_S, TimeUnit.SECONDS) || status != TextToSpeech.SUCCESS) {
                throw MediaEngineError("TTS_NOT_AVAILABLE", "This phone has no text-to-speech engine ready.")
            }
            val locale = resolveAndApplyLanguage(tts, languageTag)
            if (locale == null) {
                throw MediaEngineError("TTS_LANGUAGE_UNAVAILABLE", "No text-to-speech voice for ${languageTag ?: "default"} on this phone.")
            }
            tts.setSpeechRate(rate.coerceIn(0.5f, 2f))
            tts.setPitch(pitch.coerceIn(0.5f, 2f))

            val pcmOut = ByteArrayOutputStream()
            var headerInfo: WavHeader? = null
            val segments = mutableListOf<Map<String, Any>>()
            var cursorMs = 0L
            val pauseMs = 90L

            parts.forEachIndexed { idx, line ->
                val chunkFile = File(tmpDir, "seg_$idx.wav")
                synthChunk(tts, line, chunkFile, "seg_$idx")
                val dur = readDurationMs(chunkFile)
                val parsed = readWavPcm(chunkFile)
                if (headerInfo == null) headerInfo = parsed.first
                pcmOut.write(parsed.second)
                segments.add(mapOf("text" to line, "startMs" to cursorMs, "endMs" to cursorMs + dur))
                cursorMs += dur
                if (idx < parts.lastIndex) {
                    val hdr = headerInfo
                    if (hdr != null) {
                        val gapBytes = ((hdr.sampleRate * hdr.channels * (hdr.bitsPerSample / 8)) * pauseMs / 1000L).toInt()
                        pcmOut.write(ByteArray(gapBytes))
                    }
                    cursorMs += pauseMs
                }
            }

            val hdr = headerInfo ?: throw MediaEngineError("TTS_FAILED", "No narration audio generated")
            val finalOut = File(outputPath).also { it.parentFile?.mkdirs(); it.delete() }
            writeWav(finalOut, hdr, pcmOut.toByteArray())
            val finalDur = readDurationMs(finalOut)
            return mapOf("path" to finalOut.path, "durationMs" to finalDur, "segments" to segments)
        } finally {
            tts.shutdown()
            tmpDir.deleteRecursively()
        }
    }

    private fun synthChunk(tts: TextToSpeech, text: String, out: File, uttId: String) {
        val done = CountDownLatch(1)
        var error: String? = null
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {}
            override fun onDone(utteranceId: String?) { done.countDown() }
            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) { error = "synthesis failed"; done.countDown() }
            override fun onError(utteranceId: String?, errorCode: Int) { error = "synthesis failed ($errorCode)"; done.countDown() }
        })
        if (tts.synthesizeToFile(text, Bundle(), out, uttId) != TextToSpeech.SUCCESS) {
            throw MediaEngineError("TTS_FAILED", "The voice could not be generated")
        }
        if (!done.await(SYNTH_TIMEOUT_S, TimeUnit.SECONDS)) throw MediaEngineError("TTS_FAILED", "Generating the voice took too long")
        error?.let { throw MediaEngineError("TTS_FAILED", "The voice could not be generated: $it") }
        if (!out.isFile || out.length() < 256) throw MediaEngineError("TTS_FAILED", "The voice engine produced no audio")
    }

    private fun readDurationMs(out: File): Long =
        MediaMetadataRetriever().run {
            try {
                setDataSource(out.path)
                extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            } finally {
                release()
            }
        } ?: throw MediaEngineError("TTS_FAILED", "The generated voice file cannot be read")

    private data class WavHeader(val sampleRate: Int, val channels: Int, val bitsPerSample: Int)

    private fun readWavPcm(file: File): Pair<WavHeader, ByteArray> {
        val bytes = file.readBytes()
        if (bytes.size < 44) return WavHeader(24000, 1, 16) to bytes
        fun u32(off: Int) = (bytes[off].toInt() and 0xFF) or ((bytes[off + 1].toInt() and 0xFF) shl 8) or ((bytes[off + 2].toInt() and 0xFF) shl 16) or ((bytes[off + 3].toInt() and 0xFF) shl 24)
        fun u16(off: Int) = (bytes[off].toInt() and 0xFF) or ((bytes[off + 1].toInt() and 0xFF) shl 8)
        val channels = u16(22).coerceIn(1, 2)
        val sampleRate = u32(24).coerceIn(8000, 48000)
        val bits = u16(34).coerceIn(8, 32)
        // Scan for "data" chunk cleanly
        var pos = 12
        while (pos + 8 <= bytes.size) {
            val id = String(bytes, pos, 4)
            val len = u32(pos + 4).coerceAtLeast(0)
            if (id == "data") {
                val end = minOf(bytes.size, pos + 8 + len)
                return WavHeader(sampleRate, channels, bits) to bytes.copyOfRange(pos + 8, end)
            }
            pos += 8 + len
        }
        return WavHeader(sampleRate, channels, bits) to bytes.copyOfRange(44, bytes.size)
    }

    private fun writeWav(out: File, hdr: WavHeader, pcm: ByteArray) {
        val header = ByteArrayOutputStream(44)
        fun w32(v: Int) { header.write(v and 0xFF); header.write((v shr 8) and 0xFF); header.write((v shr 16) and 0xFF); header.write((v shr 24) and 0xFF) }
        fun w16(v: Int) { header.write(v and 0xFF); header.write((v shr 8) and 0xFF) }
        header.write("RIFF".toByteArray())
        w32(36 + pcm.size)
        header.write("WAVEfmt ".toByteArray())
        w32(16)
        w16(1)
        w16(hdr.channels)
        w32(hdr.sampleRate)
        w32(hdr.sampleRate * hdr.channels * (hdr.bitsPerSample / 8))
        w16(hdr.channels * (hdr.bitsPerSample / 8))
        w16(hdr.bitsPerSample)
        header.write("data".toByteArray())
        w32(pcm.size)
        FileOutputStream(out).use {
            it.write(header.toByteArray())
            it.write(pcm)
        }
    }
}
