package com.workspace180.socialmanager

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import com.workspace180.social_studio_mobile.R
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Foreground service that keeps 2D/rendered video downloads running reliably even after the
 * user minimizes or switches away from Trimqa, updates an exact OS progress notification in the
 * status bar, saves the finished MP4 into Android Gallery (`Movies/Trimqa`), and broadcasts
 * live progress snapshots to Flutter when attached.
 */
class VideoDownloadService : Service() {
    data class DownloadSnapshot(
        val jobId: String,
        val title: String,
        val status: String, // "downloading" | "completed" | "failed"
        val progress: Double,
        val receivedBytes: Long,
        val totalBytes: Long,
        val savedPath: String? = null,
        val error: String? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "jobId" to jobId,
            "title" to title,
            "status" to status,
            "progress" to progress,
            "receivedBytes" to receivedBytes,
            "totalBytes" to totalBytes,
            "savedPath" to savedPath,
            "error" to error,
        )
    }

    companion object {
        private const val TAG = "VideoDownloadService"
        private const val CHANNEL_PROGRESS = "video_downloads_progress"
        private const val CHANNEL_DONE = "video_downloads_complete"
        private const val FG_NOTIF_ID = 0x1821
        private const val DONE_NOTIF_BASE = 0x1830

        private const val ACTION_START = "com.workspace180.socialmanager.action.START_VIDEO_DOWNLOAD"
        private const val EXTRA_JOB_ID = "jobId"
        private const val EXTRA_PRIMARY_URL = "primaryUrl"
        private const val EXTRA_FALLBACK_URL = "fallbackUrl"
        private const val EXTRA_AUTH_TOKEN = "authToken"
        private const val EXTRA_FILE_NAME = "fileName"
        private const val EXTRA_TITLE = "title"

        private val main = Handler(Looper.getMainLooper())
        private val pool = Executors.newFixedThreadPool(2)
        private val snapshots = ConcurrentHashMap<String, DownloadSnapshot>()
        private val activeJobIds = ConcurrentHashMap.newKeySet<String>()

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        @Volatile
        private var instance: VideoDownloadService? = null

        fun attachEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
        }

        fun getSnapshot(jobId: String): Map<String, Any?>? = snapshots[jobId]?.toMap()

        fun startDownload(
            context: Context,
            jobId: String,
            primaryUrl: String?,
            fallbackUrl: String?,
            authToken: String?,
            fileName: String,
            title: String,
        ) {
            val existing = snapshots[jobId]
            if (existing?.status == "downloading") {
                emit(existing)
                return
            }

            val initial = DownloadSnapshot(
                jobId = jobId,
                title = title,
                status = "downloading",
                progress = 0.0,
                receivedBytes = 0L,
                totalBytes = 0L,
            )
            snapshots[jobId] = initial
            activeJobIds.add(jobId)
            emit(initial)

            val intent = Intent(context, VideoDownloadService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_JOB_ID, jobId)
                putExtra(EXTRA_PRIMARY_URL, primaryUrl ?: "")
                putExtra(EXTRA_FALLBACK_URL, fallbackUrl ?: "")
                putExtra(EXTRA_AUTH_TOKEN, authToken ?: "")
                putExtra(EXTRA_FILE_NAME, fileName)
                putExtra(EXTRA_TITLE, title)
            }
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        private fun emit(snap: DownloadSnapshot) {
            main.post {
                try {
                    eventSink?.success(snap.toMap())
                } catch (_: Exception) {
                }
            }
        }

        private fun formatBytes(bytes: Long): String {
            if (bytes <= 0) return "0 MB"
            val mb = bytes / (1024.0 * 1024.0)
            return String.format("%.1f MB", mb)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureChannels()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureForeground("Starting video download...", 0, true)
        if (intent?.action != ACTION_START) {
            if (activeJobIds.isEmpty()) stopForegroundAndSelf()
            return START_NOT_STICKY
        }

        val jobId = intent.getStringExtra(EXTRA_JOB_ID).orEmpty()
        val primaryUrl = intent.getStringExtra(EXTRA_PRIMARY_URL).orEmpty().trim()
        val fallbackUrl = intent.getStringExtra(EXTRA_FALLBACK_URL).orEmpty().trim()
        val authToken = intent.getStringExtra(EXTRA_AUTH_TOKEN).orEmpty().trim()
        val fileName = intent.getStringExtra(EXTRA_FILE_NAME).orEmpty().ifBlank { "trimqa_video.mp4" }
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty().ifBlank { "Trimqa Video" }

        if (jobId.isBlank() || (primaryUrl.isBlank() && fallbackUrl.isBlank())) {
            if (activeJobIds.isEmpty()) stopForegroundAndSelf()
            return START_NOT_STICKY
        }

        pool.execute {
            runDownloadWorker(jobId, primaryUrl, fallbackUrl, authToken, fileName, title)
        }
        return START_NOT_STICKY
    }

    private fun runDownloadWorker(
        jobId: String,
        primaryUrl: String,
        fallbackUrl: String,
        authToken: String,
        fileName: String,
        title: String,
    ) {
        val safeName = SocialMediaImageMath.sanitizeGalleryName(fileName, "trimqa_video.mp4")
        val tempFile = File(cacheDir, "dl_${jobId}_${System.currentTimeMillis()}.mp4")
        var lastUiUpdateMs = 0L
        var lastPct = -1

        try {
            var downloaded = false
            var lastErr: Exception? = null

            val candidates = mutableListOf<Pair<String, Map<String, String>>>()
            if (primaryUrl.isNotEmpty()) {
                candidates.add(primaryUrl to emptyMap())
            }
            if (fallbackUrl.isNotEmpty()) {
                val headers = if (authToken.isNotEmpty()) mapOf("Authorization" to "Bearer $authToken") else emptyMap()
                candidates.add(fallbackUrl to headers)
            }

            for ((urlStr, headers) in candidates) {
                try {
                    streamToFile(urlStr, headers, tempFile) { received, total ->
                        val now = System.currentTimeMillis()
                        val fraction = if (total > 0) (received.toDouble() / total.toDouble()).coerceIn(0.0, 1.0) else 0.0
                        val pct = if (total > 0) (fraction * 100.0).roundToInt().coerceIn(0, 100) else -1
                        if (pct != lastPct || now - lastUiUpdateMs >= 300L) {
                            lastPct = pct
                            lastUiUpdateMs = now
                            val snap = DownloadSnapshot(
                                jobId = jobId,
                                title = title,
                                status = "downloading",
                                progress = fraction,
                                receivedBytes = received,
                                totalBytes = total,
                            )
                            snapshots[jobId] = snap
                            emit(snap)
                            updateForegroundProgress(title, pct, received, total)
                        }
                    }
                    if (tempFile.exists() && tempFile.length() > 1024L) {
                        downloaded = true
                        break
                    }
                } catch (e: Exception) {
                    lastErr = e
                    Log.w(TAG, "Download candidate failed ($urlStr): ${e.message}")
                    if (tempFile.exists()) tempFile.delete()
                }
            }

            if (!downloaded) {
                throw lastErr ?: IllegalStateException("Video download returned empty data.")
            }

            val savedUri = saveVideoToGallery(applicationContext, tempFile, safeName)
            val totalSize = tempFile.length()
            val doneSnap = DownloadSnapshot(
                jobId = jobId,
                title = title,
                status = "completed",
                progress = 1.0,
                receivedBytes = totalSize,
                totalBytes = totalSize,
                savedPath = savedUri,
            )
            snapshots[jobId] = doneSnap
            emit(doneSnap)
            notifyDone(jobId, "Video downloaded", "$safeName saved to Gallery (Movies/Trimqa)", false)
        } catch (e: Exception) {
            val msg = e.message ?: "Download failed"
            val failSnap = DownloadSnapshot(
                jobId = jobId,
                title = title,
                status = "failed",
                progress = 0.0,
                receivedBytes = 0L,
                totalBytes = 0L,
                error = msg,
            )
            snapshots[jobId] = failSnap
            emit(failSnap)
            notifyDone(jobId, "Video download failed", msg.take(120), true)
        } finally {
            try {
                if (tempFile.exists()) tempFile.delete()
            } catch (_: Exception) {
            }
            activeJobIds.remove(jobId)
            if (activeJobIds.isEmpty()) {
                stopForegroundAndSelf()
            }
        }
    }

    private fun streamToFile(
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
                connectTimeout = 15000
                readTimeout = 120000
                requestMethod = "GET"
                for ((k, v) in headers) setRequestProperty(k, v)
            }
            val code = conn.responseCode
            if (code in 300..399) {
                val next = conn.getHeaderField("Location")
                conn.disconnect()
                if (next.isNullOrBlank() || redirects >= 5) {
                    throw IllegalStateException("Too many redirects (HTTP $code)")
                }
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
        } finally {
            conn.disconnect()
        }
    }

    private fun saveVideoToGallery(context: Context, src: File, safeName: String): String {
        val cr = context.contentResolver
        val mime = when {
            safeName.endsWith(".mov", true) -> "video/quicktime"
            safeName.endsWith(".webm", true) -> "video/webm"
            else -> "video/mp4"
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Trimqa")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = cr.insert(collection, values)
                ?: throw IllegalStateException("Could not create gallery entry")
            try {
                cr.openOutputStream(uri)?.use { out ->
                    FileInputStream(src).use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("Could not open gallery stream")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                cr.update(uri, values, null, null)
                return uri.toString()
            } catch (e: Exception) {
                cr.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), "Trimqa")
            if (!dir.exists()) dir.mkdirs()
            val dest = File(dir, safeName)
            src.copyTo(dest, overwrite = true)
            MediaScannerConnection.scanFile(context, arrayOf(dest.absolutePath), arrayOf(mime), null)
            return dest.absolutePath
        }
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_PROGRESS) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_PROGRESS, "Video downloads", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Live progress while downloading Trimqa videos"
                    setShowBadge(false)
                },
            )
        }
        if (nm.getNotificationChannel(CHANNEL_DONE) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_DONE, "Downloaded videos", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Alerts when a video finishes saving to your device"
                    enableVibration(true)
                    setShowBadge(true)
                },
            )
        }
    }

    private fun ensureForeground(text: String, percent: Int, indeterminate: Boolean) {
        val notif = buildProgressNotification("Downloading video", text, percent, indeterminate)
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

    private fun updateForegroundProgress(title: String, pct: Int, received: Long, total: Long) {
        val count = activeJobIds.size
        val heading = if (count > 1) {
            "Downloading $count videos"
        } else if (pct >= 0) {
            "Downloading · $pct%"
        } else {
            "Downloading video"
        }
        val subtitle = if (total > 0) {
            "${formatBytes(received)} / ${formatBytes(total)}"
        } else if (received > 0) {
            "${formatBytes(received)} downloaded"
        } else {
            title.take(60)
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(FG_NOTIF_ID, buildProgressNotification(heading, subtitle, pct.coerceIn(0, 100), pct < 0))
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
                PendingIntent.getActivity(this, 10, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT),
            )
        }
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun notifyDone(jobId: String, title: String, text: String, isError: Boolean) {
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
                    (jobId.hashCode() and 0x7fff) + 20,
                    launch,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
        }
        val notifId = DONE_NOTIF_BASE + (jobId.hashCode() and 0x3ff)
        nm.notify(notifId, builder.build())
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
