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
import java.util.concurrent.Executors

/**
 * Flutter bridge for on-device media inspection, upload compression, muxing, thumbnails,
 * and foreground task notifications.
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
    private val io = Executors.newFixedThreadPool(2)

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also { it.setMethodCallHandler(this) }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also { it.setStreamHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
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
                "makeSeekable" -> {
                    // Fragmented MP4 (stock clips) -> regular MP4 in place, so scrubbing & upload compression can seek.
                    val src = call.req<String>("path")
                    background(result) {
                        val fixed = MediaTools.ensureSeekable(src)
                        if (fixed == src) false else {
                            val target = java.io.File(src)
                            target.delete()
                            if (!java.io.File(fixed).renameTo(target)) throw MediaEngineError("REMUX_FAILED", "Could not replace ${target.name}")
                            true
                        }
                    }
                }
                "countVideoFrames" -> {
                    val src = call.req<String>("path")
                    background(result) { MediaTools.countVideoFrames(src) }
                }
                "showTaskProgress" -> {
                    val title = call.argument<String>("title") ?: "Trimqa Studio"
                    val text = call.argument<String>("text") ?: "Processing video..."
                    val progress = call.argument<Number>("progress")?.toInt() ?: 0
                    RenderForegroundService.showTaskProgress(context, title, text, progress)
                    result.success(null)
                }
                "notifyTaskComplete" -> {
                    val title = call.argument<String>("title") ?: "Trimqa Studio"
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
                "exportCaptionEditorLocal" -> {
                    val specJson = call.req<String>("specJson")
                    val destPath = call.req<String>("destPath")
                    val jobId = call.argument<String>("jobId") ?: "caption_local"
                    main.post {
                        try {
                            CaptionEditorLocalRenderer.export(
                                context = context,
                                specJson = specJson,
                                destPath = destPath,
                                onProgress = { p ->
                                    main.post {
                                        eventSink?.success(
                                            mapOf(
                                                "jobId" to jobId,
                                                "kind" to "caption_export",
                                                "state" to "progress",
                                                "progress" to p,
                                            )
                                        )
                                    }
                                },
                                onDone = { r ->
                                    main.post {
                                        r.fold(
                                            { result.success(it) },
                                            { e -> result.error((e as? MediaEngineError)?.code ?: "CAPTION_EXPORT_FAILED", e.message, null) },
                                        )
                                    }
                                },
                            )
                        } catch (e: Exception) {
                            result.error((e as? MediaEngineError)?.code ?: "CAPTION_EXPORT_FAILED", e.message ?: e.toString(), null)
                        }
                    }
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
