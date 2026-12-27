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
import io.flutter.plugin.common.EventChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.OutputStreamWriter
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Foreground service that executes chunked R2 multipart uploads natively on Android so locking
 * the screen, switching apps, or swiping Trimqa from recents does NOT abort uploads.
 *
 * Persists completed part ETags and live job metadata in `SharedPreferences` (`trimqa_bg_uploads`)
 * and emits live snapshots to Flutter via `EventChannel`.
 */
class MediaUploadService : Service() {
    data class UploadSnapshot(
        val taskId: String,
        val title: String,
        val status: String, // "uploading" | "completed" | "failed" | "cancelled"
        val progress: Double,
        val sentBytes: Long,
        val totalBytes: Long,
        val resultJson: String? = null,
        val error: String? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "taskId" to taskId,
            "title" to title,
            "status" to status,
            "progress" to progress,
            "sentBytes" to sentBytes,
            "totalBytes" to totalBytes,
            "resultJson" to resultJson,
            "error" to error,
        )
    }

    companion object {
        private const val TAG = "MediaUploadService"
        private const val PREFS_NAME = "trimqa_bg_uploads"
        private const val CHANNEL_PROGRESS = "media_uploads_progress"
        private const val CHANNEL_DONE = "media_uploads_complete"
        private const val FG_NOTIF_ID = 0x1921
        private const val DONE_NOTIF_BASE = 0x1930

        private const val ACTION_START = "com.workspace180.socialmanager.action.START_MEDIA_UPLOAD"
        private const val EXTRA_SPEC_JSON = "specJson"

        private val main = Handler(Looper.getMainLooper())
        private val pool = Executors.newFixedThreadPool(2)
        private val snapshots = ConcurrentHashMap<String, UploadSnapshot>()
        private val activeTaskIds = ConcurrentHashMap.newKeySet<String>()
        private val cancelledTaskIds = ConcurrentHashMap.newKeySet<String>()
        private val batchLock = Any()

        private fun normalizeUploadedAsset(context: Context, taskId: String, snapMap: Map<String, Any?>): JSONObject? {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val resultRaw = snapMap["resultJson"]?.toString().orEmpty()
            val specRaw = prefs.getString("spec_$taskId", null)
            val resultJson = try {
                if (resultRaw.isNotBlank()) JSONObject(resultRaw) else JSONObject()
            } catch (_: Exception) {
                JSONObject()
            }
            val specMeta = try {
                if (!specRaw.isNullOrBlank()) JSONObject(specRaw).optJSONObject("uploadedAssetMeta") else null
            } catch (_: Exception) {
                null
            }
            val resAsset = resultJson.optJSONObject("asset")
            val key = resAsset?.optString("key")?.takeIf { it.isNotBlank() }
                ?: resAsset?.optString("r2Key")?.takeIf { it.isNotBlank() }
                ?: resultJson.optString("key").takeIf { it.isNotBlank() }
                ?: specMeta?.optString("key")?.takeIf { it.isNotBlank() }
                ?: return null
            val url = resAsset?.optString("url")?.takeIf { it.isNotBlank() }
                ?: resAsset?.optString("r2Url")?.takeIf { it.isNotBlank() }
                ?: resultJson.optString("url").takeIf { it.isNotBlank() }
                ?: specMeta?.optString("url")?.takeIf { it.isNotBlank() }
                ?: return null
            val rawType = (resAsset?.optString("category")?.takeIf { it.isNotBlank() }
                ?: resAsset?.optString("type")?.takeIf { it.isNotBlank() }
                ?: specMeta?.optString("category")?.takeIf { it.isNotBlank() }
                ?: "video").lowercase()
            val category = when (rawType) {
                "audio", "image", "video" -> rawType
                else -> "video"
            }
            val filename = resAsset?.optString("filename")?.takeIf { it.isNotBlank() }
                ?: resAsset?.optString("name")?.takeIf { it.isNotBlank() }
                ?: specMeta?.optString("filename")?.takeIf { it.isNotBlank() }
                ?: "media_$taskId"
            val mimeType = resAsset?.optString("mimeType")?.takeIf { it.isNotBlank() }
                ?: specMeta?.optString("mimeType")?.takeIf { it.isNotBlank() }
                ?: when (category) {
                    "audio" -> "audio/mpeg"
                    "image" -> "image/jpeg"
                    else -> "video/mp4"
                }
            val sizeBytes = when {
                (resAsset?.optLong("sizeBytes", 0L) ?: 0L) > 0L -> resAsset!!.optLong("sizeBytes", 0L)
                (resAsset?.optLong("fileSizeBytes", 0L) ?: 0L) > 0L -> resAsset!!.optLong("fileSizeBytes", 0L)
                (specMeta?.optLong("sizeBytes", 0L) ?: 0L) > 0L -> specMeta!!.optLong("sizeBytes", 0L)
                else -> (snapMap["totalBytes"] as? Number)?.toLong() ?: 1024L
            }
            return JSONObject().apply {
                put("key", key)
                put("url", url)
                put("category", category)
                put("filename", filename)
                put("mimeType", mimeType)
                put("sizeBytes", sizeBytes)
            }
        }

        fun attachPendingJobBatch(context: Context, batchSpecJson: String) {
            val parsed = JSONObject(batchSpecJson)
            val batchId = parsed.optString("batchId")
            if (batchId.isBlank()) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            synchronized(batchLock) {
                parsed.put("submitted", false)
                parsed.put("submitting", false)
                parsed.put("cancelled", false)
                prefs.edit().putString("batch_$batchId", parsed.toString()).apply()
            }
            pool.execute { tryAdvancePendingBatches(context.applicationContext, null) }
        }

        fun cancelPendingJobBatch(context: Context, batchId: String) {
            if (batchId.isBlank()) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            synchronized(batchLock) {
                val raw = prefs.getString("batch_$batchId", null) ?: return
                try {
                    val j = JSONObject(raw)
                    j.put("cancelled", true)
                    j.put("submitting", false)
                    prefs.edit().putString("batch_$batchId", j.toString()).apply()
                } catch (_: Exception) {
                }
            }
        }

        fun getPendingJobBatchStatus(context: Context, batchId: String): Map<String, Any?>? {
            if (batchId.isBlank()) return null
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString("batch_$batchId", null) ?: return null
            return try {
                val j = JSONObject(raw)
                mapOf(
                    "batchId" to j.optString("batchId"),
                    "submitted" to j.optBoolean("submitted", false),
                    "cancelled" to j.optBoolean("cancelled", false),
                    "createdJobJson" to (if (j.isNull("createdJobJson")) null else j.optString("createdJobJson")),
                    "error" to (if (j.isNull("error")) null else j.optString("error")),
                )
            } catch (_: Exception) {
                null
            }
        }

        private fun tryAdvancePendingBatches(context: Context, triggerTaskId: String?) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val toSubmit = mutableListOf<Triple<String, JSONObject, JSONArray>>()
            synchronized(batchLock) {
                for ((k, v) in prefs.all) {
                    if (!k.startsWith("batch_") || v !is String) continue
                    val batch = try {
                        JSONObject(v)
                    } catch (_: Exception) {
                        continue
                    }
                    if (batch.optBoolean("cancelled", false) ||
                        batch.optBoolean("submitted", false) ||
                        batch.optBoolean("submitting", false)
                    ) {
                        continue
                    }
                    val taskIds = batch.optJSONArray("taskIds") ?: JSONArray()
                    if (triggerTaskId != null) {
                        var matches = false
                        for (i in 0 until taskIds.length()) {
                            if (taskIds.optString(i) == triggerTaskId) {
                                matches = true
                                break
                            }
                        }
                        if (!matches) continue
                    }
                    var failedMsg: String? = null
                    var allDone = true
                    val collected = JSONArray()
                    val readyArr = batch.optJSONArray("readyAssets")
                    if (readyArr != null) {
                        for (i in 0 until readyArr.length()) {
                            readyArr.optJSONObject(i)?.let { collected.put(it) }
                        }
                    }
                    for (i in 0 until taskIds.length()) {
                        val tid = taskIds.optString(i)
                        if (tid.isBlank()) continue
                        val snap = getSnapshot(context, tid)
                        if (snap == null) {
                            allDone = false
                            break
                        }
                        when (snap["status"]?.toString()) {
                            "failed" -> {
                                failedMsg = snap["error"]?.toString() ?: "Upload failed."
                                break
                            }
                            "cancelled" -> {
                                failedMsg = "Upload cancelled."
                                break
                            }
                            "completed" -> {
                                val asset = normalizeUploadedAsset(context, tid, snap)
                                if (asset == null) {
                                    failedMsg = "Completed upload metadata missing for $tid."
                                    break
                                }
                                collected.put(asset)
                            }
                            else -> {
                                allDone = false
                                break
                            }
                        }
                    }
                    if (failedMsg != null) {
                        batch.put("error", failedMsg)
                        prefs.edit().putString(k, batch.toString()).apply()
                        continue
                    }
                    if (allDone) {
                        batch.put("submitting", true)
                        prefs.edit().putString(k, batch.toString()).apply()
                        toSubmit.add(Triple(k, batch, collected))
                    }
                }
            }

            for ((prefKey, batch, collected) in toSubmit) {
                try {
                    val createUrl = batch.optString("createJobUrl")
                    val authToken = batch.optString("authToken")
                    val body = JSONObject(batch.optJSONObject("createJobBody")?.toString() ?: "{}")
                    if (collected.length() > 0) {
                        body.put("sourceAssets", collected)
                    }
                    val respText = postJsonStatic(createUrl, body.toString(), authToken)
                    synchronized(batchLock) {
                        val latestRaw = prefs.getString(prefKey, null)
                        val latest = if (!latestRaw.isNullOrBlank()) JSONObject(latestRaw) else batch
                        latest.put("submitting", false)
                        latest.put("submitted", true)
                        latest.put("createdJobJson", respText)
                        latest.remove("error")
                        prefs.edit().putString(prefKey, latest.toString()).apply()
                    }
                    instance?.notifyDone(
                        prefKey,
                        "2D Video Queued",
                        "Uploaded media synced — rendering on server",
                        false,
                    )
                } catch (e: Exception) {
                    Log.e(TAG, "Pending batch job submit failed for $prefKey", e)
                    synchronized(batchLock) {
                        val latestRaw = prefs.getString(prefKey, null)
                        val latest = if (!latestRaw.isNullOrBlank()) JSONObject(latestRaw) else batch
                        latest.put("submitting", false)
                        latest.put("error", e.message ?: "Failed to queue video job on server")
                        prefs.edit().putString(prefKey, latest.toString()).apply()
                    }
                }
            }
        }

        private fun postJsonStatic(url: String, body: String, authToken: String): String {
            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 20_000
                readTimeout = 45_000
                setRequestProperty("Content-Type", "application/json")
                if (authToken.isNotBlank()) {
                    setRequestProperty(
                        "Authorization",
                        if (authToken.startsWith("Bearer ")) authToken else "Bearer $authToken",
                    )
                }
            }
            try {
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { w ->
                    w.write(body)
                    w.flush()
                }
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val text = stream?.bufferedReader()?.readText().orEmpty()
                if (code !in 200..299) {
                    throw RuntimeException("Server finalize HTTP $code: ${text.take(200)}")
                }
                return text
            } finally {
                conn.disconnect()
            }
        }

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        @Volatile
        private var instance: MediaUploadService? = null

        fun attachEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
        }

        fun getSnapshot(context: Context, taskId: String): Map<String, Any?>? {
            snapshots[taskId]?.let { return it.toMap() }
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString("snap_$taskId", null) ?: return null
            return try {
                val j = JSONObject(raw)
                mapOf(
                    "taskId" to j.optString("taskId"),
                    "title" to j.optString("title"),
                    "status" to j.optString("status"),
                    "progress" to j.optDouble("progress", 0.0),
                    "sentBytes" to j.optLong("sentBytes", 0L),
                    "totalBytes" to j.optLong("totalBytes", 0L),
                    "resultJson" to (if (j.isNull("resultJson")) null else j.optString("resultJson")),
                    "error" to (if (j.isNull("error")) null else j.optString("error")),
                )
            } catch (_: Exception) {
                null
            }
        }

        fun startUpload(context: Context, specJson: String) {
            val parsed = JSONObject(specJson)
            val taskId = parsed.optString("taskId")
            val title = parsed.optString("title", "Uploading media")
            val totalBytes = parsed.optLong("sizeBytes", 0L)
            if (taskId.isBlank()) return

            cancelledTaskIds.remove(taskId)
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString("spec_$taskId", specJson)
                .apply()
            val initial = UploadSnapshot(
                taskId = taskId,
                title = title,
                status = "uploading",
                progress = 0.0,
                sentBytes = 0L,
                totalBytes = totalBytes,
            )
            saveSnapshot(context, initial)
            activeTaskIds.add(taskId)
            emit(initial)

            val intent = Intent(context, MediaUploadService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_SPEC_JSON, specJson)
            }
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun cancelUpload(context: Context, taskId: String) {
            cancelledTaskIds.add(taskId)
            activeTaskIds.remove(taskId)
            val prev = snapshots[taskId]
            val snap = UploadSnapshot(
                taskId = taskId,
                title = prev?.title ?: "Upload cancelled",
                status = "cancelled",
                progress = prev?.progress ?: 0.0,
                sentBytes = prev?.sentBytes ?: 0L,
                totalBytes = prev?.totalBytes ?: 0L,
            )
            saveSnapshot(context, snap)
            emit(snap)
        }

        private fun saveSnapshot(context: Context, snap: UploadSnapshot) {
            snapshots[snap.taskId] = snap
            try {
                val j = JSONObject().apply {
                    put("taskId", snap.taskId)
                    put("title", snap.title)
                    put("status", snap.status)
                    put("progress", snap.progress)
                    put("sentBytes", snap.sentBytes)
                    put("totalBytes", snap.totalBytes)
                    put("resultJson", snap.resultJson ?: JSONObject.NULL)
                    put("error", snap.error ?: JSONObject.NULL)
                }
                context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putString("snap_${snap.taskId}", j.toString())
                    .apply()
            } catch (_: Exception) {
            }
        }

        private fun emit(snap: UploadSnapshot) {
            main.post {
                try {
                    eventSink?.success(snap.toMap())
                } catch (_: Exception) {
                }
            }
        }

        private fun formatBytes(bytes: Long): String {
            if (bytes <= 0) return "0 MB"
            return String.format("%.1f MB", bytes / (1024.0 * 1024.0))
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureChannels()
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Trimqa:MediaUploadWakeLock")?.apply {
                setReferenceCounted(false)
            }
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        releaseWakeLock()
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(60 * 60 * 1000L) // Max 60 min safety cap per batch
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureForeground("Preparing background upload...", 0, true)
        if (intent?.action != ACTION_START) {
            if (activeTaskIds.isEmpty()) stopForegroundAndSelf()
            return START_NOT_STICKY
        }

        val specJson = intent.getStringExtra(EXTRA_SPEC_JSON).orEmpty()
        if (specJson.isBlank()) {
            if (activeTaskIds.isEmpty()) stopForegroundAndSelf()
            return START_NOT_STICKY
        }

        acquireWakeLock()
        pool.execute {
            runUploadWorker(specJson)
        }
        return START_REDELIVER_INTENT
    }

    private fun runUploadWorker(specJson: String) {
        val spec = try {
            JSONObject(specJson)
        } catch (e: Exception) {
            if (activeTaskIds.isEmpty()) stopForegroundAndSelf()
            return
        }

        val taskId = spec.optString("taskId")
        val title = spec.optString("title", "Uploading media").ifBlank { "Uploading media" }
        val filePath = spec.optString("filePath")
        val partSizeBytes = spec.optLong("partSizeBytes", 8L * 1024L * 1024L).coerceAtLeast(1024L * 1024L)
        val partsArr = spec.optJSONArray("parts") ?: JSONArray()
        val completeApiUrl = spec.optString("completeApiUrl")
        val completeBody = spec.optJSONObject("completeBody") ?: JSONObject()
        val postCompleteApiUrl = spec.optString("postCompleteApiUrl", "")
        val postCompleteBody = spec.optJSONObject("postCompleteBody")
        val authToken = spec.optString("authToken")
        val file = File(filePath)

        if (!file.exists() || file.length() <= 0L) {
            val fail = UploadSnapshot(
                taskId = taskId,
                title = title,
                status = "failed",
                progress = 0.0,
                sentBytes = 0L,
                totalBytes = 0L,
                error = "Source file is no longer accessible on device.",
            )
            saveSnapshot(this, fail)
            emit(fail)
            activeTaskIds.remove(taskId)
            notifyDone(taskId, "Upload failed", title, true)
            if (activeTaskIds.isEmpty()) stopForegroundAndSelf()
            return
        }

        val totalBytes = file.length()
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val completedPartsJson = JSONObject(prefs.getString("parts_$taskId", "{}") ?: "{}")
        val completedList = mutableListOf<JSONObject>()
        var cumulativeSent = 0L
        var lastUiUpdateMs = 0L

        try {
            val raf = RandomAccessFile(file, "r")
            raf.use { reader ->
                for (idx in 0 until partsArr.length()) {
                    if (cancelledTaskIds.contains(taskId)) {
                        throw InterruptedException("Cancelled by user")
                    }
                    val partObj = partsArr.getJSONObject(idx)
                    val partNumber = partObj.getInt("partNumber")
                    val partUrl = partObj.getString("uploadUrl")
                    val offset = (partNumber - 1).toLong() * partSizeBytes
                    val chunkLen = minOf(partSizeBytes, (totalBytes - offset).coerceAtLeast(0L))

                    val cachedEtag = completedPartsJson.optString(partNumber.toString(), "")
                    if (cachedEtag.isNotBlank()) {
                        cumulativeSent += chunkLen
                        completedList.add(JSONObject().apply {
                            put("partNumber", partNumber)
                            put("etag", cachedEtag)
                        })
                        continue
                    }

                    var partEtag: String? = null
                    var lastErr: Exception? = null
                    for (attempt in 1..3) {
                        if (cancelledTaskIds.contains(taskId)) {
                            throw InterruptedException("Cancelled by user")
                        }
                        try {
                            partEtag = uploadSinglePart(
                                reader = reader,
                                offset = offset,
                                chunkLen = chunkLen,
                                uploadUrl = partUrl,
                                onChunkProgress = { bytesInChunk ->
                                    val totalNow = (cumulativeSent + bytesInChunk).coerceAtMost(totalBytes)
                                    val nowMs = System.currentTimeMillis()
                                    if (nowMs - lastUiUpdateMs >= 450L || totalNow >= totalBytes) {
                                        lastUiUpdateMs = nowMs
                                        val frac = (totalNow.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 0.98)
                                        val pct = (frac * 100.0).roundToInt()
                                        val snap = UploadSnapshot(
                                            taskId = taskId,
                                            title = title,
                                            status = "uploading",
                                            progress = frac,
                                            sentBytes = totalNow,
                                            totalBytes = totalBytes,
                                        )
                                        saveSnapshot(this, snap)
                                        emit(snap)
                                        updateForegroundProgress(title, pct, totalNow, totalBytes)
                                    }
                                },
                            )
                            break
                        } catch (e: Exception) {
                            lastErr = e
                            Thread.sleep(attempt * 900L)
                        }
                    }

                    if (partEtag.isNullOrBlank()) {
                        throw lastErr ?: RuntimeException("Chunk $partNumber failed to upload.")
                    }

                    cumulativeSent += chunkLen
                    completedPartsJson.put(partNumber.toString(), partEtag)
                    prefs.edit().putString("parts_$taskId", completedPartsJson.toString()).apply()
                    completedList.add(JSONObject().apply {
                        put("partNumber", partNumber)
                        put("etag", partEtag)
                    })
                }
            }

            if (cancelledTaskIds.contains(taskId)) {
                throw InterruptedException("Cancelled by user")
            }

            // Finalize multipart upload with backend so worker starts compression immediately even if app was closed
            completeBody.put("parts", JSONArray(completedList))
            completeBody.put("sizeBytes", totalBytes)
            var resultJson = postJson(completeApiUrl, completeBody.toString(), authToken)

            // Optional chained job creation (for AI 2D Studio if user swiped away app mid-upload)
            var doneTitle = "Uploaded to Library"
            if (postCompleteApiUrl.isNotBlank() && postCompleteBody != null) {
                try {
                    val completeJson = JSONObject(resultJson)
                    val assetMeta = completeJson.optJSONObject("asset")
                        ?: spec.optJSONObject("uploadedAssetMeta")
                    if (assetMeta != null && !postCompleteBody.has("sourceAssets")) {
                        val mergedAsset = JSONObject(assetMeta.toString())
                        if (completeJson.has("key") && completeJson.optString("key").isNotBlank()) {
                            mergedAsset.put("key", completeJson.optString("key"))
                        }
                        if (completeJson.has("url") && completeJson.optString("url").isNotBlank()) {
                            mergedAsset.put("url", completeJson.optString("url"))
                        }
                        mergedAsset.put("sizeBytes", totalBytes)
                        postCompleteBody.put("sourceAssets", JSONArray().put(mergedAsset))
                    }
                } catch (_: Exception) {
                }
                resultJson = postJson(postCompleteApiUrl, postCompleteBody.toString(), authToken)
                doneTitle = "2D Video Queued"
            }

            prefs.edit().remove("parts_$taskId").apply()
            val doneSnap = UploadSnapshot(
                taskId = taskId,
                title = title,
                status = "completed",
                progress = 1.0,
                sentBytes = totalBytes,
                totalBytes = totalBytes,
                resultJson = resultJson,
            )
            saveSnapshot(this, doneSnap)
            emit(doneSnap)
            tryAdvancePendingBatches(this, taskId)
            notifyDone(taskId, doneTitle, title, false)
        } catch (e: InterruptedException) {
            prefs.edit().remove("parts_$taskId").apply()
        } catch (e: Exception) {
            Log.e(TAG, "Background upload $taskId failed", e)
            val failSnap = UploadSnapshot(
                taskId = taskId,
                title = title,
                status = "failed",
                progress = if (totalBytes > 0) (cumulativeSent.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 0.99) else 0.0,
                sentBytes = cumulativeSent,
                totalBytes = totalBytes,
                error = e.message ?: "Upload failed",
            )
            saveSnapshot(this, failSnap)
            emit(failSnap)
            tryAdvancePendingBatches(this, taskId)
            notifyDone(taskId, "Upload paused / failed", "${title.take(40)}: ${e.message ?: "Network error"}", true)
        } finally {
            activeTaskIds.remove(taskId)
            if (activeTaskIds.isEmpty()) {
                stopForegroundAndSelf()
            }
        }
    }

    private fun uploadSinglePart(
        reader: RandomAccessFile,
        offset: Long,
        chunkLen: Long,
        uploadUrl: String,
        onChunkProgress: (Long) -> Unit,
    ): String {
        val conn = (URL(uploadUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "PUT"
            doOutput = true
            connectTimeout = 20_000
            readTimeout = 180_000
            setFixedLengthStreamingMode(chunkLen)
        }
        try {
            reader.seek(offset)
            val buf = ByteArray(64 * 1024)
            var remaining = chunkLen
            var sentInChunk = 0L
            conn.outputStream.use { out ->
                while (remaining > 0L) {
                    val toRead = minOf(buf.size.toLong(), remaining).toInt()
                    val n = reader.read(buf, 0, toRead)
                    if (n <= 0) break
                    out.write(buf, 0, n)
                    remaining -= n
                    sentInChunk += n
                    onChunkProgress(sentInChunk)
                }
                out.flush()
            }
            val code = conn.responseCode
            if (code !in 200..299) {
                throw RuntimeException("R2 chunk upload HTTP $code")
            }
            return (conn.getHeaderField("ETag") ?: conn.getHeaderField("etag") ?: "\"uploaded\"").trim()
        } finally {
            conn.disconnect()
        }
    }

    private fun postJson(url: String, body: String, authToken: String): String =
        postJsonStatic(url, body, authToken)

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_PROGRESS, "Background media uploads", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shows upload progress while Trimqa runs in the background or screen is off"
                    setShowBadge(false)
                },
            )
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_DONE, "Completed uploads", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Alerts when cloud Library or Studio uploads finish"
                    enableVibration(true)
                    setShowBadge(true)
                },
            )
        }
    }

    private fun ensureForeground(text: String, percent: Int, indeterminate: Boolean) {
        val notif = buildProgressNotification("Uploading media", text, percent, indeterminate)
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

    private fun updateForegroundProgress(title: String, pct: Int, sent: Long, total: Long) {
        val count = activeTaskIds.size
        val heading = if (count > 1) "Uploading $count files · $pct%" else "Uploading · $pct%"
        val subtitle = "${title.take(36)} · ${formatBytes(sent)} / ${formatBytes(total)}"
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(FG_NOTIF_ID, buildProgressNotification(heading, subtitle, pct.coerceIn(0, 100), false))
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
        packageManager.getLaunchIntentForPackage(packageName)?.let { launch ->
            builder.setContentIntent(
                PendingIntent.getActivity(this, 14, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT),
            )
        }
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun notifyDone(taskId: String, title: String, text: String, isError: Boolean) {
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
        packageManager.getLaunchIntentForPackage(packageName)?.let { launch ->
            builder.setContentIntent(
                PendingIntent.getActivity(
                    this,
                    (taskId.hashCode() and 0x7fff) + 40,
                    launch,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
        }
        nm.notify(DONE_NOTIF_BASE + (taskId.hashCode() and 0x3ff), builder.build())
    }

    private fun stopForegroundAndSelf() {
        releaseWakeLock()
        main.post {
            try {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } catch (_: Exception) {
            }
            stopSelf()
        }
    }
}
