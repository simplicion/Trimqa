package com.workspace180.socialmanager.mediaengine

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.media3.common.util.UnstableApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Flutter bridge for on-device media analysis, audio extraction, TTS synthesis,
 * background segmentation, and AutoClipper task notifications.
 * Video rendering and editing are handled by `pro_video_editor`.
 */
@UnstableApi
class MediaEnginePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object {
        const val METHOD_CHANNEL = "com.workspace180.socialmanager/media_engine"
        const val EVENT_CHANNEL = "com.workspace180.socialmanager/media_engine/render_events"
    }

    private lateinit var context: Context
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())
    private val voiceRecorder by lazy { VoiceRecorder(context) }
    private val io = Executors.newFixedThreadPool(2)
    private val analysisCancel = ConcurrentHashMap<String, AtomicBoolean>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        ProAdjustGlEffect.ensureRegistered()
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also { it.setMethodCallHandler(this) }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also { it.setStreamHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        voiceRecorder.cancel()
        analysisCancel.values.forEach { it.set(true) }
        RenderForegroundService.stop()
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        io.shutdown()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    /** Cancellation flag + progress events for an analysis call; without a jobId it is neither. */
    private fun analysisControl(jobId: String?): Pair<AnalysisControl, () -> Unit> {
        if (jobId == null) return AnalysisControl() to {}
        val flag = AtomicBoolean(false)
        analysisCancel[jobId] = flag
        val control = AnalysisControl({ flag.get() }) { p ->
            main.post { eventSink?.success(mapOf("jobId" to jobId, "kind" to "analysis", "state" to "progress", "progress" to p)) }
        }
        return control to { analysisCancel.remove(jobId) }
    }

    /** Runs an analysis [block] in the background with its control, releasing the flag afterwards. */
    private fun analysis(call: MethodCall, result: MethodChannel.Result, block: (AnalysisControl) -> Any?) {
        val (control, done) = analysisControl(call.argument<String>("jobId"))
        background(result) {
            try {
                block(control)
            } finally {
                done()
            }
        }
    }

    private fun <T> MethodCall.req(name: String): T =
        argument<T>(name) ?: throw MediaEngineError("INVALID_ARGS", "Missing argument '$name'")

    /** Runs [block] on the IO pool and posts its value/error back to [result] on the main thread. */
    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        io.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (e: MediaEngineError) {
                main.post { result.error(e.code, e.message, null) }
            } catch (e: Exception) {
                main.post { result.error("NATIVE_ERROR", e.message ?: e.toString(), null) }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getVideoInfo" -> {
                    val path = call.req<String>("sourcePath")
                    background(result) { MediaTools.getVideoInfo(path) }
                }
                "extractAudio" -> {
                    val src = call.req<String>("sourcePath")
                    val dest = call.req<String>("destPath")
                    val format = call.argument<String>("format") ?: if (dest.endsWith(".wav", true)) "wav" else "m4a"
                    when (format) {
                        "wav" -> background(result) { MediaTools.extractAudioToWav(src, dest) }
                        "m4a" -> MediaTools.extractAudioToM4a(context, src, dest) { r ->
                            main.post {
                                r.fold(
                                    { result.success(it) },
                                    { e -> result.error((e as? MediaEngineError)?.code ?: "EXTRACT_FAILED", e.message, null) },
                                )
                            }
                        }
                        else -> throw MediaEngineError("INVALID_ARGS", "format must be 'wav' or 'm4a'")
                    }
                }
                "generateThumbnails" -> {
                    val src = call.req<String>("sourcePath")
                    val dir = call.req<String>("outputDir")
                    val times = call.req<List<Number>>("timesMs").map { it.toLong() }
                    val width = call.argument<Number>("maxWidth")?.toInt() ?: 0
                    val exact = call.argument<Boolean>("exact") ?: false
                    val quality = (call.argument<Number>("quality")?.toInt() ?: 88).coerceIn(1, 100)
                    background(result) { MediaTools.generateThumbnails(src, dir, times, width, exact, quality) }
                }
                "generateProxy" -> {
                    val src = call.req<String>("sourcePath")
                    val dest = call.req<String>("destPath")
                    val targetHeight = call.argument<Number>("targetHeight")?.toInt() ?: 720
                    main.post {
                        try {
                            MediaTools.generateProxy(context, src, dest, targetHeight) { r ->
                                main.post {
                                    r.fold(
                                        { result.success(it) },
                                        { e -> result.error((e as? MediaEngineError)?.code ?: "PROXY_FAILED", e.message, null) },
                                    )
                                }
                            }
                        } catch (e: Exception) {
                            result.error((e as? MediaEngineError)?.code ?: "PROXY_FAILED", e.message ?: e.toString(), null)
                        }
                    }
                }
                "compressVideoForUpload" -> {
                    val src = call.req<String>("sourcePath")
                    val dest = call.req<String>("destPath")
                    val maxBytes = call.argument<Number>("maxBytes")?.toLong() ?: (280L * 1024L * 1024L)
                    val maxChunks = (call.argument<Number>("maxChunks")?.toInt() ?: 3).coerceIn(1, 3)
                    val jobId = call.argument<String>("jobId")
                    main.post {
                        try {
                            MediaTools.compressVideoForUpload(
                                context = context,
                                sourcePath = src,
                                destPath = dest,
                                maxBytes = maxBytes,
                                maxChunks = maxChunks,
                                onProgress = { p ->
                                    if (jobId != null) {
                                        main.post {
                                            eventSink?.success(
                                                mapOf(
                                                    "jobId" to jobId,
                                                    "kind" to "compression",
                                                    "state" to "progress",
                                                    "progress" to p,
                                                )
                                            )
                                        }
                                    }
                                },
                                onDone = { r ->
                                    main.post {
                                        r.fold(
                                            { result.success(it) },
                                            { e -> result.error((e as? MediaEngineError)?.code ?: "COMPRESS_FAILED", e.message, null) },
                                        )
                                    }
                                },
                            )
                        } catch (e: Exception) {
                            result.error((e as? MediaEngineError)?.code ?: "COMPRESS_FAILED", e.message ?: e.toString(), null)
                        }
                    }
                }
                "sliceVideo" -> {
                    val src = call.req<String>("sourcePath")
                    val dest = call.req<String>("destPath")
                    val startMs = call.req<Number>("startMs").toLong()
                    val endMs = call.req<Number>("endMs").toLong()
                    background(result) { MediaTools.sliceVideo(src, dest, startMs, endMs); dest }
                }
                "detectSilences" -> {
                    val src = call.req<String>("sourcePath")
                    val minSilenceMs = call.argument<Number>("minSilenceMs")?.toLong() ?: 500L
                    val thresholdDb = call.argument<Number>("thresholdDb")?.toDouble() ?: -40.0
                    background(result) { MediaTools.detectSilences(src, minSilenceMs, thresholdDb) }
                }
                "detectFaces" -> {
                    val src = call.req<String>("sourcePath")
                    val every = call.argument<Number>("sampleEveryMs")?.toLong() ?: 500L
                    background(result) { OnDeviceAnalysis.detectFaces(src, every) }
                }
                "detectBeats" -> {
                    val src = call.req<String>("audioPath")
                    background(result) { MediaTools.detectBeats(src) }
                }
                "detectScenes" -> {
                    val src = call.req<String>("sourcePath")
                    analysis(call, result) { MediaIntelligence.detectScenes(src, it) }
                }
                "recognizeText" -> {
                    val src = call.req<String>("sourcePath")
                    val every = call.argument<Number>("sampleEveryMs")?.toLong() ?: 1000L
                    analysis(call, result) { MediaIntelligence.recognizeText(src, every, it) }
                }
                "makeSeekable" -> {
                    // Fragmented MP4 (stock clips) → regular MP4 in place, so preview scrubbing and export can seek.
                    val src = call.req<String>("path")
                    analysis(call, result) {
                        val fixed = MediaTools.ensureSeekable(src)
                        if (fixed == src) false else {
                            val target = java.io.File(src)
                            target.delete()
                            if (!java.io.File(fixed).renameTo(target)) throw MediaEngineError("REMUX_FAILED", "Could not replace ${target.name}")
                            true
                        }
                    }
                }
                "thumbnailCandidates" -> {
                    val src = call.req<String>("sourcePath")
                    val out = call.req<String>("outputDir")
                    val count = (call.argument<Number>("count")?.toInt() ?: 4).coerceIn(1, 6)
                    analysis(call, result) { ThumbnailScout.candidates(src, out, count, it) }
                }
                "labelScenes" -> {
                    val src = call.req<String>("sourcePath")
                    val every = call.argument<Number>("sampleEveryMs")?.toLong() ?: 2000L
                    analysis(call, result) { MediaIntelligence.labelScenes(src, every, it) }
                }
                "measureLoudness" -> {
                    val src = call.req<String>("sourcePath")
                    analysis(call, result) { MediaIntelligence.measureLoudness(src, it) }
                }
                "countVideoFrames" -> {
                    val src = call.req<String>("path")
                    background(result) { MediaTools.countVideoFrames(src) }
                }
                "probeExport" -> {
                    val src = call.req<String>("path")
                    analysis(call, result) { MediaIntelligence.probeExport(src, it) }
                }
                "cancelAnalysis" -> {
                    val flag = analysisCancel[call.req<String>("jobId")]
                    flag?.set(true)
                    result.success(flag != null)
                }
                "removeBackground" -> {
                    val src = call.req<String>("sourcePath")
                    val start = call.req<Number>("startMs").toLong()
                    val end = call.req<Number>("endMs").toLong()
                    val out = call.req<String>("outputPath")
                    val maxShort = call.argument<Number>("maxShortSide")?.toInt() ?: 720
                    val (control, done) = analysisControl(call.argument<String>("jobId"))
                    val work = File(context.cacheDir, "frames_${System.nanoTime()}")
                    FrameJobs.run(context, io, work, out, {
                        FrameJobs.BackgroundRemover().use { remover ->
                            val frames = FrameJobs.extractFrames(src, start, end, File(work, "v"), maxShort, reverse = false, control = control, transform = remover::apply)
                            frames to FrameJobs.audioWav(src, start, end, reverse = false, outWav = File(work, "a.wav"), control = control)
                        }
                    }) { r ->
                        done()
                        r.fold({ result.success(it) }, { e ->
                            result.error((e as? MediaEngineError)?.code ?: "BACKGROUND_REMOVAL_FAILED", e.message ?: e.toString(), null)
                        })
                    }
                }
                "removeImageBackground" -> {
                    val src = call.req<String>("sourcePath")
                    val out = call.req<String>("outputPath")
                    background(result) { FrameJobs.removeImageBackground(src, out) }
                }
                "synthesizeSpeech" -> {
                    val text = call.req<String>("text")
                    val out = call.req<String>("outputPath")
                    val lang = call.argument<String>("language")
                    val rate = call.argument<Number>("rate")?.toFloat() ?: 1f
                    val pitch = call.argument<Number>("pitch")?.toFloat() ?: 1f
                    background(result) { SpeechSynth.synthesize(context, text, out, lang, rate, pitch) }
                }
                "synthesizeAudioPack" -> {
                    val mood = call.argument<String>("mood") ?: "lofi_rhodes"
                    val bpm = call.argument<Number>("bpm")?.toInt() ?: 100
                    val bars = call.argument<Number>("bars")?.toInt() ?: 4
                    background(result) {
                        val baseDir = File(context.cacheDir, "audio_synth")
                        val sfx = AudioSynth.synthesizeSfxPack(File(baseDir, "sfx"))
                        val musicPath = AudioSynth.synthesizeMusicLoop(File(baseDir, "music_${mood}_$bpm.wav"), mood, bpm, bars)
                        mapOf("sfx" to sfx, "musicPath" to musicPath)
                    }
                }
                "ensureBaseCanvas" -> {
                    val width = call.argument<Number>("width")?.toInt() ?: 1080
                    val height = call.argument<Number>("height")?.toInt() ?: 1920
                    val colorHex = call.argument<String>("colorHex") ?: "#09090B"
                    val c = try { android.graphics.Color.parseColor(colorHex) } catch (_: Exception) { android.graphics.Color.BLACK }
                    background(result) { AudioSynth.ensureBaseCanvasPng(File(context.cacheDir, "base_canvases"), width, height, c) }
                }
                "startVoiceRecording" -> {
                    voiceRecorder.start(call.req("outputPath"))
                    result.success(null)
                }
                "stopVoiceRecording" -> result.success(voiceRecorder.stop())
                "cancelVoiceRecording" -> {
                    voiceRecorder.cancel()
                    result.success(null)
                }
                "showTaskProgress" -> {
                    val title = call.argument<String>("title") ?: "Auto Keeper"
                    val text = call.argument<String>("text") ?: "Processing video..."
                    val progress = call.argument<Number>("progress")?.toInt() ?: 0
                    RenderForegroundService.showTaskProgress(context, title, text, progress)
                    result.success(null)
                }
                "notifyTaskComplete" -> {
                    val title = call.argument<String>("title") ?: "Auto Keeper"
                    val text = call.argument<String>("text") ?: "Finished"
                    val isError = call.argument<Boolean>("isError") ?: false
                    RenderForegroundService.notifyTaskComplete(context, title, text, isError)
                    result.success(null)
                }
                "muxAudioAndVideo" -> {
                    val videoPath = call.req<String>("videoPath")
                    val audioPath = call.req<String>("audioPath")
                    val destPath = call.req<String>("destPath")
                    val useWebm = call.argument<Boolean>("useWebm") ?: false
                    background(result) { MediaTools.muxAudioAndVideo(videoPath, audioPath, destPath, useWebm) }
                }
                else -> result.notImplemented()
            }
        } catch (e: MediaEngineError) {
            result.error(e.code, e.message, null)
        } catch (e: Exception) {
            result.error("NATIVE_ERROR", e.message ?: e.toString(), null)
        }
    }
}
