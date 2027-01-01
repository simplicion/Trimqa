package com.workspace180.socialmanager

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import com.workspace180.social_studio_mobile.R
import com.workspace180.socialmanager.mediaengine.MediaTools
import io.flutter.plugin.common.EventChannel
import io.flutter.util.PathUtils
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Android ForegroundService for URL Library imports that survives closing/swiping away the app.
 *
 * - Immediately posts an ongoing OS progress notification (`0% -> 100%`).
 * - Resolves media on-device first (YouTube InnerTube ANDROID/IOS/VR/TV, X/Twitter FxTwitter,
 *   Direct media files via HEAD / Range: bytes=0-0, and OpenGraph `<meta>` tags), falling back
 *   only when needed to Trimqa's stateless `POST /api/v1/social-media/library/resolve-url` endpoint.
 * - Downloads media bytes directly into `<appDocuments>/trimqa_library/<folder>/<id>_<name>`,
 *   extracts `.m4a` audio on-device via [MediaTools.extractAudioToM4a] when `extractAudio=true`,
 *   writes pending `VaultItem` JSON to `SharedPreferences` so closing/reopening Trimqa preserves
 *   every downloaded item, and posts a completion notification linking directly to `/library`.
 */
class LibraryUrlDownloadService : Service() {
    data class CandidateStream(
        val url: String,
        val type: String, // "video" | "audio" | "image"
        val ext: String,
        val mime: String,
        val title: String,
        val headers: Map<String, String> = emptyMap(),
        val durationMs: Long = 0L,
    )

    data class UrlTaskSnapshot(
        val jobId: String,
        val url: String,
        val status: String, // "downloading" | "completed" | "failed"
        val progress: Int,
        val stage: String,
        val folderId: String?,
        val extractAudio: Boolean,
        val error: String? = null,
        val updatedAtMs: Long = System.currentTimeMillis(),
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "jobId" to jobId,
            "url" to url,
            "status" to status,
            "progress" to progress,
            "stage" to stage,
            "folderId" to folderId,
            "extractAudio" to extractAudio,
            "error" to error,
        )

        fun toJsonString(): String = JSONObject().apply {
            put("jobId", jobId)
            put("url", url)
            put("status", status)
            put("progress", progress)
            put("stage", stage)
            put("folderId", folderId ?: JSONObject.NULL)
            put("extractAudio", extractAudio)
            put("error", error ?: JSONObject.NULL)
            put("updatedAtMs", updatedAtMs)
        }.toString()

        companion object {
            fun fromJsonString(raw: String): UrlTaskSnapshot? = try {
                val j = JSONObject(raw)
                val fId = if (j.isNull("folderId")) null else j.optString("folderId").takeIf { it.isNotBlank() }
                val err = if (j.isNull("error")) null else j.optString("error").takeIf { it.isNotBlank() }
                UrlTaskSnapshot(
                    jobId = j.optString("jobId"),
                    url = j.optString("url"),
                    status = j.optString("status", "downloading"),
                    progress = j.optInt("progress", 0),
                    stage = j.optString("stage", "Downloading..."),
                    folderId = fId,
                    extractAudio = j.optBoolean("extractAudio", false),
                    error = err,
                    updatedAtMs = j.optLong("updatedAtMs", System.currentTimeMillis()),
                )
            } catch (_: Exception) {
                null
            }
        }
    }

    companion object {
        private const val TAG = "LibraryUrlDownloadSvc"
        private const val PREFS_NAME = "trimqa_bg_url_imports"
        private const val KEY_COMPLETED_ITEMS = "completed_items_json"
        private const val CHANNEL_PROGRESS = "library_url_downloads_progress"
        private const val CHANNEL_DONE = "library_url_downloads_complete"
        private const val FG_NOTIF_ID = 0x1A21
        private const val DONE_NOTIF_BASE = 0x1A30

        private const val ACTION_START = "com.workspace180.socialmanager.action.START_LIBRARY_URL_DOWNLOAD"
        private const val EXTRA_SPEC_JSON = "specJson"

        private const val DESKTOP_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36"
        private const val ANDROID_YT_UA =
            "com.google.android.youtube/20.10.38 (Linux; U; Android 15) gzip"
        private const val IOS_YT_UA =
            "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        private const val ANDROID_VR_UA =
            "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"

        private val main = Handler(Looper.getMainLooper())
        private val pool = Executors.newFixedThreadPool(2)
        private val snapshots = ConcurrentHashMap<String, UrlTaskSnapshot>()
        private val activeJobIds = ConcurrentHashMap.newKeySet<String>()
        private val prefsLock = Any()

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        fun attachEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
        }

        fun startDownload(context: Context, specJson: String) {
            val spec = try {
                JSONObject(specJson)
            } catch (_: Exception) {
                return
            }
            val jobId = spec.optString("jobId").trim()
            val url = spec.optString("url").trim()
            if (jobId.isEmpty() || url.isEmpty()) return
            if (snapshots[jobId]?.status == "downloading") return

            val folderId = if (spec.isNull("folderId")) null else spec.optString("folderId").takeIf { it.isNotBlank() }
            val extractAudio = spec.optBoolean("extractAudio", false)
            val snap = UrlTaskSnapshot(
                jobId = jobId,
                url = url,
                status = "downloading",
                progress = 10,
                stage = if (extractAudio) "Extracting audio link..." else "Resolving media link...",
                folderId = folderId,
                extractAudio = extractAudio,
            )
            saveSnapshot(context, snap)
            activeJobIds.add(jobId)
            emit(snap)

            val intent = Intent(context, LibraryUrlDownloadService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_SPEC_JSON, specJson)
            }
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun getSnapshot(context: Context, jobId: String): Map<String, Any?>? {
            snapshots[jobId]?.let { return it.toMap() }
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString("snap_$jobId", null) ?: return null
            val parsed = UrlTaskSnapshot.fromJsonString(raw) ?: return null
            snapshots[jobId] = parsed
            return parsed.toMap()
        }

        fun getActiveSnapshots(context: Context): List<Map<String, Any?>> {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            val result = mutableListOf<Map<String, Any?>>()
            for ((k, v) in prefs.all) {
                if (!k.startsWith("snap_") || v !is String) continue
                val parsed = UrlTaskSnapshot.fromJsonString(v) ?: continue
                if (parsed.status == "downloading" && now - parsed.updatedAtMs < 30 * 60_000L) {
                    result.add(parsed.toMap())
                }
            }
            return result
        }

        fun consumeCompletedItems(context: Context, userId: String?, projectId: String?): List<Map<String, Any?>> {
            synchronized(prefsLock) {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val raw = prefs.getString(KEY_COMPLETED_ITEMS, null) ?: return emptyList()
                val arr = try {
                    JSONArray(raw)
                } catch (_: Exception) {
                    return emptyList()
                }
                val matched = mutableListOf<Map<String, Any?>>()
                val remaining = JSONArray()
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val itemUser = if (obj.isNull("userId")) null else obj.optString("userId").takeIf { it.isNotBlank() }
                    val itemProj = if (obj.isNull("projectId")) null else obj.optString("projectId").takeIf { it.isNotBlank() }
                    val userOk = userId == null || itemUser == null || itemUser == userId
                    val projOk = projectId == null || itemProj == null || itemProj == projectId
                    if (userOk && projOk) {
                        val map = mutableMapOf<String, Any?>()
                        val keys = obj.keys()
                        while (keys.hasNext()) {
                            val key = keys.next()
                            val value = obj.get(key)
                            map[key] = when (value) {
                                JSONObject.NULL -> null
                                is JSONArray -> (0 until value.length()).map { idx -> value.get(idx) }
                                else -> value
                            }
                        }
                        matched.add(map)
                    } else {
                        remaining.put(obj)
                    }
                }
                prefs.edit().putString(KEY_COMPLETED_ITEMS, remaining.toString()).apply()
                return matched
            }
        }

        private fun saveSnapshot(context: Context, snap: UrlTaskSnapshot) {
            snapshots[snap.jobId] = snap
            try {
                context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putString("snap_${snap.jobId}", snap.toJsonString())
                    .apply()
            } catch (_: Exception) {
            }
        }

        private fun appendCompletedItem(context: Context, itemJson: JSONObject) {
            synchronized(prefsLock) {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val raw = prefs.getString(KEY_COMPLETED_ITEMS, null)
                val arr = try {
                    if (!raw.isNullOrBlank()) JSONArray(raw) else JSONArray()
                } catch (_: Exception) {
                    JSONArray()
                }
                arr.put(itemJson)
                prefs.edit().putString(KEY_COMPLETED_ITEMS, arr.toString()).apply()
            }
        }

        private fun emit(snap: UrlTaskSnapshot) {
            main.post {
                try {
                    eventSink?.success(snap.toMap())
                } catch (_: Exception) {
                }
            }
        }

        private fun formatMb(bytes: Long): String {
            if (bytes <= 0L) return "0 MB"
            return String.format("%.1f MB", bytes / (1024.0 * 1024.0))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureForeground("Preparing URL import...", 10, false)
        if (intent?.action != ACTION_START) {
            if (activeJobIds.isEmpty()) stopForegroundAndSelf()
            return START_NOT_STICKY
        }
        val specJson = intent.getStringExtra(EXTRA_SPEC_JSON).orEmpty()
        if (specJson.isBlank()) {
            if (activeJobIds.isEmpty()) stopForegroundAndSelf()
            return START_NOT_STICKY
        }
        pool.execute { runImportWorker(specJson) }
        return START_NOT_STICKY
    }

    private fun runImportWorker(specJson: String) {
        val spec = JSONObject(specJson)
        val jobId = spec.optString("jobId").trim()
        val url = spec.optString("url").trim()
        val userId = if (spec.isNull("userId")) null else spec.optString("userId").takeIf { it.isNotBlank() }
        val projectId = if (spec.isNull("projectId")) null else spec.optString("projectId").takeIf { it.isNotBlank() }
        val folderId = if (spec.isNull("folderId")) null else spec.optString("folderId").takeIf { it.isNotBlank() }
        val extractAudio = spec.optBoolean("extractAudio", false)
        val apiBaseUrl = spec.optString("apiBaseUrl").trim().trimEnd('/')
        val authToken = spec.optString("authToken").trim()

        val wakeLock = try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "trimqa:UrlDownloadWakeLock").apply {
                acquire(15 * 60_000L)
            }
        } catch (_: Exception) {
            null
        }

        val workDir = File(cacheDir, "url_bg_${jobId}_${System.currentTimeMillis()}").apply { mkdirs() }
        var lastNotifMs = 0L

        fun report(pct: Int, stage: String, forceNotif: Boolean = false) {
            val clamped = pct.coerceIn(5, 99)
            val snap = UrlTaskSnapshot(
                jobId = jobId,
                url = url,
                status = "downloading",
                progress = clamped,
                stage = stage,
                folderId = folderId,
                extractAudio = extractAudio,
            )
            saveSnapshot(applicationContext, snap)
            emit(snap)
            val now = System.currentTimeMillis()
            if (forceNotif || now - lastNotifMs >= 350L) {
                lastNotifMs = now
                val title = if (activeJobIds.size > 1) {
                    "Importing ${activeJobIds.size} URLs · $clamped%"
                } else {
                    (if (extractAudio) "Extracting audio" else "Downloading from URL") + " · $clamped%"
                }
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(FG_NOTIF_ID, buildProgressNotification(title, stage, clamped, false))
            }
        }

        try {
            report(15, "Resolving media on device...", forceNotif = true)

            // 1) Try 100% On-Device Extraction (YouTube InnerTube, X FxTwitter, Direct File, OpenGraph)
            val importedItems = mutableListOf<JSONObject>()
            val ytId = extractYouTubeVideoId(url)
            if (ytId != null) {
                val ytItems = downloadYouTubeToLibrary(
                    videoId = ytId,
                    workDir = workDir,
                    folderId = folderId,
                    userId = userId,
                    projectId = projectId,
                    extractAudio = extractAudio,
                    report = ::report,
                )
                if (ytItems.isNotEmpty()) {
                    importedItems.addAll(ytItems)
                }
            }

            if (importedItems.isEmpty()) {
                var candidates: List<CandidateStream> = extractDeviceCandidates(url, extractAudio)
                if (candidates.isEmpty() && apiBaseUrl.isNotEmpty()) {
                    report(25, "Resolving stream via Trimqa...", forceNotif = true)
                    candidates = resolveCandidatesViaBackend(apiBaseUrl, authToken, url, extractAudio)
                }
                if (candidates.isEmpty()) {
                    throw IllegalStateException("Could not download media from this link (it may be private or require sign-in).")
                }

                val activeList = if (extractAudio) {
                    candidates.filter { it.type != "image" }.take(1)
                } else {
                    candidates.take(20)
                }
                if (activeList.isEmpty()) {
                    throw IllegalStateException("No downloadable video or audio track found at that link.")
                }

                for (idx in activeList.indices) {
                    val c = activeList[idx]
                    val safeBase = sanitizeName(c.title, "imported_media")
                    val ext = c.ext.removePrefix(".").ifBlank {
                        when (c.type) {
                            "image" -> "jpg"
                            "audio" -> "m4a"
                            else -> "mp4"
                        }
                    }
                    val dlName = if (activeList.size > 1) "${safeBase}_${idx + 1}.$ext" else "$safeBase.$ext"
                    val rawFile = File(workDir, dlName)
                    streamUrlToFile(c.url, c.headers, rawFile) { rec, total ->
                        val frac = if (total > 0) (rec.toDouble() / total.toDouble()).coerceIn(0.0, 1.0) else 0.5
                        val pct = 30 + (((idx + frac) / activeList.size.toDouble()) * 50.0).roundToInt()
                        val sub = if (total > 0) "${formatMb(rec)} / ${formatMb(total)}" else "${formatMb(rec)} downloaded"
                        report(pct, sub)
                    }

                    var finalFile = rawFile
                    var finalType = c.type
                    var finalMime = c.mime
                    var finalName = dlName
                    var durationMs = c.durationMs

                    if (extractAudio && c.type == "video") {
                        report(84, "Extracting audio on device...", forceNotif = true)
                        val m4aName = if (activeList.size > 1) "${safeBase}_${idx + 1}.m4a" else "$safeBase.m4a"
                        val m4aDest = File(workDir, m4aName)
                        val extractRes = runExtractAudioOnMainBlocking(rawFile.absolutePath, m4aDest.absolutePath)
                        rawFile.delete()
                        finalFile = File(extractRes["path"]?.toString() ?: m4aDest.absolutePath)
                        finalType = "audio"
                        finalMime = "audio/mp4"
                        finalName = m4aName
                        durationMs = (extractRes["durationMs"] as? Number)?.toLong() ?: durationMs
                    } else if (finalType == "video" || finalType == "audio") {
                        try {
                            val info = MediaTools.getVideoInfo(finalFile.absolutePath)
                            val probed = (info["durationMs"] as? Number)?.toLong() ?: 0L
                            if (probed > 0L) durationMs = probed
                        } catch (_: Exception) {
                        }
                    }

                    if ((finalType == "video" || finalType == "audio") && durationMs > 605_000L) {
                        finalFile.delete()
                        throw IllegalStateException("\"$finalName\" exceeds the 10-minute (600s) maximum import limit.")
                    }

                    report(92, "Saving to Library...", forceNotif = true)
                    val itemObj = persistToDurableLibrary(
                        srcFile = finalFile,
                        folderId = folderId,
                        userId = userId,
                        projectId = projectId,
                        preferredName = finalName,
                        type = finalType,
                        mimeType = finalMime,
                        durationMs = durationMs,
                    )
                    importedItems.add(itemObj)
                }
            }

            for (itemObj in importedItems) {
                appendCompletedItem(applicationContext, itemObj)
            }

            val firstName = importedItems.firstOrNull()?.optString("name").orEmpty().ifBlank { "Media" }
            val doneSnap = UrlTaskSnapshot(
                jobId = jobId,
                url = url,
                status = "completed",
                progress = 100,
                stage = if (extractAudio) "Audio extracted to Library" else "Saved to Library",
                folderId = folderId,
                extractAudio = extractAudio,
            )
            saveSnapshot(applicationContext, doneSnap)
            emit(doneSnap)

            val doneTitle = if (extractAudio) "Audio imported to Library" else "Saved to Library"
            val doneBody = if (importedItems.size > 1) {
                "${importedItems.size} items downloaded and saved to your Library."
            } else {
                "$firstName is ready in your Library."
            }
            notifyDone(jobId, doneTitle, doneBody)
        } catch (e: Exception) {
            val msg = (e.message ?: "URL download failed").take(220)
            Log.w(TAG, "URL import failed ($url): $msg")
            val failSnap = UrlTaskSnapshot(
                jobId = jobId,
                url = url,
                status = "failed",
                progress = 0,
                stage = "Download failed",
                folderId = folderId,
                extractAudio = extractAudio,
                error = msg,
            )
            saveSnapshot(applicationContext, failSnap)
            emit(failSnap)
            notifyDone(jobId, "URL download failed", msg)
        } finally {
            try {
                workDir.deleteRecursively()
            } catch (_: Exception) {
            }
            try {
                if (wakeLock?.isHeld == true) wakeLock.release()
            } catch (_: Exception) {
            }
            activeJobIds.remove(jobId)
            if (activeJobIds.isEmpty()) stopForegroundAndSelf()
        }
    }

    private fun downloadYouTubeToLibrary(
        videoId: String,
        workDir: File,
        folderId: String?,
        userId: String?,
        projectId: String?,
        extractAudio: Boolean,
        report: (Int, String, Boolean) -> Unit,
    ): List<JSONObject> {
        val clients = listOf(
            Triple("3", "20.10.38", ANDROID_YT_UA) to JSONObject().apply {
                put("clientName", "ANDROID")
                put("clientVersion", "20.10.38")
                put("androidSdkVersion", 35)
                put("osName", "Android")
                put("osVersion", "15")
                put("hl", "en")
                put("gl", "US")
            },
            Triple("5", "20.10.4", IOS_YT_UA) to JSONObject().apply {
                put("clientName", "IOS")
                put("clientVersion", "20.10.4")
                put("deviceMake", "Apple")
                put("deviceModel", "iPhone16,2")
                put("osName", "iOS")
                put("osVersion", "18.3.2")
                put("hl", "en")
                put("gl", "US")
            },
            Triple("28", "1.60.19", ANDROID_VR_UA) to JSONObject().apply {
                put("clientName", "ANDROID_VR")
                put("clientVersion", "1.60.19")
                put("androidSdkVersion", 32)
                put("osName", "Android")
                put("osVersion", "12L")
                put("hl", "en")
                put("gl", "US")
            },
        )

        for ((meta, clientObj) in clients) {
            val (cId, cVer, ua) = meta
            try {
                val payload = JSONObject().apply {
                    put("videoId", videoId)
                    put("context", JSONObject().apply { put("client", clientObj) })
                }.toString()
                val resText = httpPostJson(
                    urlStr = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false",
                    body = payload,
                    headers = mapOf(
                        "User-Agent" to ua,
                        "X-YouTube-Client-Name" to cId,
                        "X-YouTube-Client-Version" to cVer,
                    ),
                )
                val root = JSONObject(resText)
                val playStatus = root.optJSONObject("playabilityStatus")?.optString("status")
                if (playStatus != "OK") continue

                val details = root.optJSONObject("videoDetails") ?: JSONObject()
                val rawTitle = details.optString("title", "YouTube Video")
                val safeTitle = sanitizeName(rawTitle, "youtube_$videoId")
                val durMs = (details.optString("lengthSeconds", "0").toLongOrNull() ?: 0L) * 1000L
                if (durMs > 605_000L) {
                    throw IllegalStateException("\"$safeTitle\" exceeds the 10-minute (600s) maximum import limit.")
                }

                val streaming = root.optJSONObject("streamingData") ?: continue
                val adaptive = streaming.optJSONArray("adaptiveFormats") ?: JSONArray()
                val muxed = streaming.optJSONArray("formats") ?: JSONArray()

                val bestAudio = (0 until adaptive.length())
                    .map { adaptive.getJSONObject(it) }
                    .filter { it.optString("mimeType").contains("audio/mp4") && it.has("url") }
                    .maxByOrNull { it.optInt("bitrate", 0) }

                if (extractAudio && bestAudio != null) {
                    val out = File(workDir, "$safeTitle.m4a")
                    streamUrlToFile(bestAudio.getString("url"), mapOf("User-Agent" to ua), out) { rec, tot ->
                        val frac = if (tot > 0) (rec.toDouble() / tot.toDouble()).coerceIn(0.0, 1.0) else 0.5
                        report(25 + (frac * 65.0).roundToInt(), "Downloading audio (${(frac * 100).roundToInt()}%)...", false)
                    }
                    report(94, "Saving audio to Library...", true)
                    return listOf(
                        persistToDurableLibrary(
                            srcFile = out,
                            folderId = folderId,
                            userId = userId,
                            projectId = projectId,
                            preferredName = "$safeTitle.m4a",
                            type = "audio",
                            mimeType = "audio/mp4",
                            durationMs = durMs,
                        ),
                    )
                }

                fun shortEdge(f: JSONObject): Int {
                    val w = f.optInt("width", 0)
                    val h = f.optInt("height", 0)
                    return if (w <= 0 || h <= 0) max(w, h) else min(w, h)
                }

                val bestMp4Video = (0 until adaptive.length())
                    .map { adaptive.getJSONObject(it) }
                    .filter {
                        val m = it.optString("mimeType")
                        val e = shortEdge(it)
                        m.contains("video/mp4") && it.has("url") && e in 1..1080
                    }
                    .maxWithOrNull(compareBy<JSONObject> { shortEdge(it) }
                        .thenBy { if (it.optString("mimeType").contains("avc1")) 1 else 0 }
                        .thenBy { it.optInt("bitrate", 0) })

                if (bestMp4Video != null && bestAudio != null) {
                    val vTmp = File(workDir, "v_part.mp4")
                    val aTmp = File(workDir, "a_part.m4a")
                    val out = File(workDir, "$safeTitle.mp4")
                    streamUrlToFile(bestMp4Video.getString("url"), mapOf("User-Agent" to ua), vTmp) { rec, tot ->
                        val frac = if (tot > 0) (rec.toDouble() / tot.toDouble()).coerceIn(0.0, 1.0) else 0.5
                        report(25 + (frac * 45.0).roundToInt(), "Downloading 1080p video...", false)
                    }
                    streamUrlToFile(bestAudio.getString("url"), mapOf("User-Agent" to ua), aTmp) { rec, tot ->
                        val frac = if (tot > 0) (rec.toDouble() / tot.toDouble()).coerceIn(0.0, 1.0) else 0.5
                        report(70 + (frac * 15.0).roundToInt(), "Downloading audio track...", false)
                    }
                    report(88, "Merging audio & video...", true)
                    MediaTools.muxAudioAndVideo(vTmp.absolutePath, aTmp.absolutePath, out.absolutePath, false)
                    vTmp.delete()
                    aTmp.delete()
                    report(95, "Saving video to Library...", true)
                    return listOf(
                        persistToDurableLibrary(
                            srcFile = out,
                            folderId = folderId,
                            userId = userId,
                            projectId = projectId,
                            preferredName = "$safeTitle.mp4",
                            type = "video",
                            mimeType = "video/mp4",
                            durationMs = durMs,
                        ),
                    )
                }

                val bestMuxed = (0 until muxed.length())
                    .map { muxed.getJSONObject(it) }
                    .filter { it.has("url") && shortEdge(it) <= 1080 }
                    .maxByOrNull { shortEdge(it) }
                if (bestMuxed != null) {
                    val out = File(workDir, "$safeTitle.mp4")
                    streamUrlToFile(bestMuxed.getString("url"), mapOf("User-Agent" to ua), out) { rec, tot ->
                        val frac = if (tot > 0) (rec.toDouble() / tot.toDouble()).coerceIn(0.0, 1.0) else 0.5
                        report(25 + (frac * 65.0).roundToInt(), "Downloading video...", false)
                    }
                    report(95, "Saving video to Library...", true)
                    return listOf(
                        persistToDurableLibrary(
                            srcFile = out,
                            folderId = folderId,
                            userId = userId,
                            projectId = projectId,
                            preferredName = "$safeTitle.mp4",
                            type = "video",
                            mimeType = "video/mp4",
                            durationMs = durMs,
                        ),
                    )
                }
            } catch (e: IllegalStateException) {
                if (e.message?.contains("maximum import limit") == true) throw e
            } catch (_: Exception) {
            }
        }
        return emptyList()
    }

    private fun extractDeviceCandidates(url: String, extractAudio: Boolean): List<CandidateStream> {
        val lower = url.lowercase()
        // X / Twitter via FxTwitter / VxTwitter JSON
        if (lower.contains("x.com/") || lower.contains("twitter.com/")) {
            val m = Regex("""^https?://(?:(?:www|mobile)\.)?(?:twitter\.com|x\.com)/([^/?#]+)/status/(\d+)""", RegexOption.IGNORE_CASE).find(url)
            if (m != null) {
                val handle = m.groupValues[1]
                val statusId = m.groupValues[2]
                for (ep in listOf("https://api.fxtwitter.com/$handle/status/$statusId", "https://api.vxtwitter.com/$handle/status/$statusId")) {
                    try {
                        val txt = httpGetText(ep, mapOf("User-Agent" to DESKTOP_UA, "Accept" to "application/json"))
                        val data = JSONObject(txt)
                        val tweet = data.optJSONObject("tweet") ?: data
                        val title = tweet.optString("text", "X Post $statusId")
                        val media = tweet.optJSONObject("media") ?: continue
                        val list = mutableListOf<CandidateStream>()
                        val videos = media.optJSONArray("videos") ?: JSONArray()
                        for (i in 0 until videos.length()) {
                            val v = videos.getJSONObject(i)
                            val variants = v.optJSONArray("variants") ?: JSONArray()
                            var bestUrl: String? = null
                            var bestBr = -1
                            for (j in 0 until variants.length()) {
                                val vr = variants.getJSONObject(j)
                                val br = vr.optInt("bitrate", 0)
                                if (vr.optString("content_type").contains("mp4") && vr.has("url") && br >= bestBr) {
                                    bestBr = br
                                    bestUrl = vr.getString("url")
                                }
                            }
                            val finalUrl = bestUrl ?: v.optString("url").takeIf { it.startsWith("http") }
                            if (finalUrl != null) {
                                list.add(CandidateStream(finalUrl, "video", "mp4", "video/mp4", title))
                            }
                        }
                        if (!extractAudio) {
                            val photos = media.optJSONArray("photos") ?: JSONArray()
                            for (i in 0 until photos.length()) {
                                val u = photos.getJSONObject(i).optString("url")
                                if (u.startsWith("http")) list.add(CandidateStream(u, "image", "jpg", "image/jpeg", title))
                            }
                        }
                        if (list.isNotEmpty()) return list
                    } catch (_: Exception) {
                    }
                }
            }
            return emptyList()
        }

        // Direct media file extension or Range: bytes=0-0 sniff
        val path = try { URL(url).path.lowercase() } catch (_: Exception) { "" }
        val isVideoExt = Regex("""\.(mp4|mov|webm|mkv|m4v)$""").containsMatchIn(path)
        val isAudioExt = Regex("""\.(mp3|m4a|wav|aac|ogg|flac)$""").containsMatchIn(path)
        val isImageExt = Regex("""\.(png|jpg|jpeg|webp|gif)$""").containsMatchIn(path)
        if (isVideoExt || isAudioExt || (!extractAudio && isImageExt)) {
            val type = when {
                isImageExt -> "image"
                isAudioExt -> "audio"
                else -> "video"
            }
            val ext = path.substringAfterLast('.', if (type == "image") "jpg" else if (type == "audio") "m4a" else "mp4")
            val mime = if (type == "image") "image/jpeg" else if (type == "audio") "audio/mp4" else "video/mp4"
            return listOf(CandidateStream(url, type, ext, mime, path.substringAfterLast('/').ifBlank { "Imported Media" }))
        }
        // Generic OpenGraph HTML check on public web pages
        val isSocialBackoffHost = listOf("instagram.com", "facebook.com", "fb.watch", "tiktok.com", "snapchat.com", "linkedin.com", "threads.net", "threads.com").any { lower.contains(it) }
        if (!isSocialBackoffHost) {
            try {
                val html = httpGetText(url, mapOf("User-Agent" to DESKTOP_UA))
                val title = Regex("""<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']""", RegexOption.IGNORE_CASE).find(html)?.groupValues?.get(1) ?: "Imported Media"
                val ogVid = Regex("""<meta[^>]+(?:property|name)=["'](?:og:video(?::secure_url|:url)?|twitter:player:stream)["'][^>]+content=["']([^"']+)["']""", RegexOption.IGNORE_CASE).find(html)?.groupValues?.get(1)
                if (!ogVid.isNullOrBlank() && ogVid.startsWith("http")) {
                    return listOf(CandidateStream(ogVid.replace("&amp;", "&"), "video", "mp4", "video/mp4", title))
                }
                if (!extractAudio) {
                    val ogImg = Regex("""<meta[^>]+(?:property|name)=["'](?:og:image(?::secure_url)?|twitter:image)["'][^>]+content=["']([^"']+)["']""", RegexOption.IGNORE_CASE).find(html)?.groupValues?.get(1)
                    if (!ogImg.isNullOrBlank() && ogImg.startsWith("http")) {
                        return listOf(CandidateStream(ogImg.replace("&amp;", "&"), "image", "jpg", "image/jpeg", title))
                    }
                }
            } catch (_: Exception) {
            }
        }
        return emptyList()
    }

    private fun resolveCandidatesViaBackend(
        apiBaseUrl: String,
        authToken: String,
        url: String,
        extractAudio: Boolean,
    ): List<CandidateStream> {
        return try {
            val reqBody = JSONObject().apply {
                put("url", url)
                put("extractAudio", extractAudio)
            }.toString()
            val hdrs = mutableMapOf("User-Agent" to DESKTOP_UA)
            if (authToken.isNotEmpty()) hdrs["Authorization"] = "Bearer $authToken"
            val text = httpPostJson("$apiBaseUrl/api/v1/social-media/library/resolve-url", reqBody, hdrs)
            val root = JSONObject(text)
            val arr = root.optJSONArray("items") ?: return emptyList()
            val out = mutableListOf<CandidateStream>()
            val defaultTitle = root.optString("title", "Imported Media")
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                val u = obj.optString("url")
                if (!u.startsWith("http")) continue
                val headersMap = mutableMapOf<String, String>()
                obj.optJSONObject("headers")?.let { ho ->
                    val keys = ho.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        headersMap[k] = ho.optString(k)
                    }
                }
                out.add(
                    CandidateStream(
                        url = u,
                        type = obj.optString("type", "video"),
                        ext = obj.optString("ext", "mp4"),
                        mime = obj.optString("mime", "video/mp4"),
                        title = obj.optString("title", defaultTitle).ifBlank { defaultTitle },
                        headers = headersMap,
                        durationMs = obj.optLong("durationMs", 0L),
                    ),
                )
            }
            out
        } catch (e: Exception) {
            Log.w(TAG, "Backend resolve-url failed: ${e.message}")
            emptyList()
        }
    }

    private fun runExtractAudioOnMainBlocking(srcPath: String, destPath: String): Map<String, Any?> {
        val latch = CountDownLatch(1)
        var outMap: Map<String, Any?> = emptyMap()
        var err: Throwable? = null
        main.post {
            try {
                MediaTools.extractAudioToM4a(applicationContext, srcPath, destPath) { res ->
                    res.onSuccess { outMap = it }.onFailure { err = it }
                    latch.countDown()
                }
            } catch (t: Throwable) {
                err = t
                latch.countDown()
            }
        }
        if (!latch.await(180, TimeUnit.SECONDS)) {
            throw IllegalStateException("Audio extraction timed out on device.")
        }
        err?.let { throw IllegalStateException(it.message ?: "Audio extraction failed.") }
        return outMap
    }

    private fun persistToDurableLibrary(
        srcFile: File,
        folderId: String?,
        userId: String?,
        projectId: String?,
        preferredName: String,
        type: String,
        mimeType: String,
        durationMs: Long,
    ): JSONObject {
        val docsPath = PathUtils.getDataDirectory(applicationContext)
        val folderSeg = (folderId ?: "root").replace(Regex("[^A-Za-z0-9_-]"), "_")
        val itemId = UUID.randomUUID().toString().replace("-", "").take(16)
        val cleanName = preferredName.replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "media.mp4" }
        val destDir = File(docsPath, "trimqa_library/$folderSeg").apply { mkdirs() }
        val destFile = File(destDir, "${itemId}_$cleanName")
        srcFile.copyTo(destFile, overwrite = true)
        srcFile.delete()
        val nowIso = java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", java.util.Locale.US).apply {
            timeZone = java.util.TimeZone.getTimeZone("UTC")
        }.format(java.util.Date())

        return JSONObject().apply {
            put("id", itemId)
            put("userId", userId ?: JSONObject.NULL)
            put("projectId", projectId ?: JSONObject.NULL)
            put("folderId", folderId ?: JSONObject.NULL)
            put("name", cleanName)
            put("type", type)
            put("localPath", destFile.absolutePath)
            put("mimeType", mimeType)
            put("fileSizeBytes", destFile.length())
            put("durationMs", durationMs)
            put("compressionStatus", "none")
            put("tags", JSONArray().apply {
                put("url-import")
                put("local-only")
            })
            put("createdAt", nowIso)
            put("updatedAt", nowIso)
        }
    }

    private fun sanitizeName(raw: String, fallback: String): String {
        val cleaned = raw.replace(Regex("""[^\w\s.-]+"""), "_").replace(Regex("""\s+"""), " ").trim()
        if (cleaned.isEmpty()) return fallback
        return if (cleaned.length > 72) cleaned.substring(0, 72).trim() else cleaned
    }

    private fun extractYouTubeVideoId(rawUrl: String): String? {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return null
        if (Regex("^[A-Za-z0-9_-]{11}$").matches(trimmed)) return trimmed
        val uri = try { android.net.Uri.parse(trimmed) } catch (_: Exception) { return null }
        val host = uri.host?.lowercase() ?: return null
        if (host == "youtu.be" || host.endsWith(".youtu.be")) {
            val seg = uri.pathSegments.firstOrNull() ?: ""
            return if (Regex("^[A-Za-z0-9_-]{11}$").matches(seg)) seg else null
        }
        if (host == "youtube.com" || host.endsWith(".youtube.com")) {
            val v = uri.getQueryParameter("v") ?: ""
            if (Regex("^[A-Za-z0-9_-]{11}$").matches(v)) return v
            val segs = uri.pathSegments
            for (marker in listOf("shorts", "live", "embed")) {
                val idx = segs.indexOf(marker)
                if (idx >= 0 && idx + 1 < segs.size) {
                    val id = segs[idx + 1]
                    if (Regex("^[A-Za-z0-9_-]{11}$").matches(id)) return id
                }
            }
        }
        return null
    }

    private fun httpGetText(urlStr: String, headers: Map<String, String>): String {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15000
            readTimeout = 20000
            for ((k, v) in headers) setRequestProperty(k, v)
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299) throw IllegalStateException("HTTP $code")
            return conn.inputStream.bufferedReader().use { it.readText() }
        } finally {
            conn.disconnect()
        }
    }

    private fun httpPostJson(urlStr: String, body: String, headers: Map<String, String>): String {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 15000
            readTimeout = 30000
            setRequestProperty("Content-Type", "application/json")
            for ((k, v) in headers) setRequestProperty(k, v)
        }
        try {
            OutputStreamWriter(conn.outputStream).use { it.write(body) }
            val code = conn.responseCode
            if (code !in 200..299) throw IllegalStateException("HTTP $code")
            return conn.inputStream.bufferedReader().use { it.readText() }
        } finally {
            conn.disconnect()
        }
    }

    private fun streamUrlToFile(
        urlStr: String,
        headers: Map<String, String>,
        destFile: File,
        onProgress: (received: Long, total: Long) -> Unit,
    ) {
        var currentUrl = urlStr
        var redirects = 0
        var conn: HttpURLConnection
        while (true) {
            conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = 20000
                readTimeout = 120000
                requestMethod = "GET"
                setRequestProperty("User-Agent", DESKTOP_UA)
                for ((k, v) in headers) setRequestProperty(k, v)
            }
            val code = conn.responseCode
            if (code in 300..399) {
                val next = conn.getHeaderField("Location")
                conn.disconnect()
                if (next.isNullOrBlank() || redirects >= 5) throw IllegalStateException("Too many redirects (HTTP $code)")
                currentUrl = URL(URL(currentUrl), next).toString()
                redirects++
                continue
            }
            if (code !in 200..299) {
                conn.disconnect()
                throw IllegalStateException("Server returned HTTP $code")
            }
            break
        }
        try {
            val total = conn.contentLengthLong
            var received = 0L
            val buf = ByteArray(64 * 1024)
            conn.inputStream.use { input ->
                FileOutputStream(destFile).use { output ->
                    while (true) {
                        val read = input.read(buf)
                        if (read < 0) break
                        output.write(buf, 0, read)
                        received += read
                        onProgress(received, total)
                    }
                    output.flush()
                }
            }
            if (!destFile.exists() || destFile.length() < 512L) {
                throw IllegalStateException("Downloaded media file was empty.")
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_PROGRESS) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_PROGRESS, "Library URL downloads", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Live download progress while importing media links to your Library"
                    setShowBadge(false)
                },
            )
        }
        if (nm.getNotificationChannel(CHANNEL_DONE) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_DONE, "Library downloads complete", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Alerts when a URL import finishes saving to your Library"
                    enableVibration(true)
                    setShowBadge(true)
                },
            )
        }
    }

    private fun ensureForeground(text: String, percent: Int, indeterminate: Boolean) {
        val notif = buildProgressNotification("Downloading from URL", text, percent, indeterminate)
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(FG_NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(FG_NOTIF_ID, notif)
            }
        } catch (e: Exception) {
            Log.w(TAG, "startForeground failed", e)
        }
    }

    private fun buildProgressNotification(
        title: String,
        text: String,
        percent: Int,
        indeterminate: Boolean,
    ): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_PROGRESS)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_render)
            .setContentTitle(title)
            .setContentText(text)
            .setProgress(100, percent.coerceIn(0, 100), indeterminate)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
        val launch = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("trimqa_notification_route", "/library")
        }
        builder.setContentIntent(
            PendingIntent.getActivity(this, 31, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT),
        )
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun notifyDone(jobId: String, title: String, text: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_DONE)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_render)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .setOnlyAlertOnce(false)
        val launch = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("trimqa_notification_route", "/library")
        }
        builder.setContentIntent(
            PendingIntent.getActivity(
                this,
                (jobId.hashCode() and 0x7fff) + 40,
                launch,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            ),
        )
        nm.notify(DONE_NOTIF_BASE + (jobId.hashCode() and 0x3ff), builder.build())
    }

    private fun stopForegroundAndSelf() {
        main.post {
            try {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } catch (_: Exception) {
            }
            stopSelf()
        }
    }
}
