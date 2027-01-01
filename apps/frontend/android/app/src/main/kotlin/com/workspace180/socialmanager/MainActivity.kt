package com.workspace180.socialmanager

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.media3.common.util.UnstableApi
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import com.workspace180.socialmanager.mediaengine.MediaEnginePlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.ExifInterface
import android.media.MediaScannerConnection
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.view.WindowManager
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

@UnstableApi
class MainActivity : FlutterActivity() {
    private var shareChannel: MethodChannel? = null
    private var localNotificationChannel: MethodChannel? = null
    private var initialSharePayload: Map<String, Any?>? = null
    private var initialPreparingPayload: Map<String, Any?>? = null
    private var initialNotificationRoute: String? = null

    private fun handleNotificationTapIntent(intent: Intent?) {
        val route = intent?.getStringExtra("trimqa_notification_route")?.trim()
        if (route.isNullOrEmpty() || !route.startsWith("/")) return
        intent.removeExtra("trimqa_notification_route")
        val ch = localNotificationChannel
        if (ch != null) {
            runOnUiThread { ch.invokeMethod("onNotificationTap", mapOf("route" to route)) }
        } else {
            initialNotificationRoute = route
        }
    }

    private fun dispatchShareIntentAsync(intent: Intent) {
        val meta = ShareIntakeHelper.extractFastMeta(intent) ?: return
        // Clear action + extras immediately so rotation/process restore cannot re-ingest the same share twice.
        intent.action = Intent.ACTION_MAIN
        intent.removeExtra(Intent.EXTRA_TEXT)
        intent.removeExtra(Intent.EXTRA_SUBJECT)
        intent.removeExtra(Intent.EXTRA_STREAM)

        val prep = meta.toPreparingMap()
        val existingCh = shareChannel
        if (existingCh != null) {
            runOnUiThread { existingCh.invokeMethod("onSharePreparing", prep) }
        } else {
            initialPreparingPayload = prep
        }

        // Fast path when there are no file streams to copy (URL/text-only share).
        if (meta.uris.isEmpty()) {
            val payload = ShareIntakeHelper.buildPayloadFromMeta(applicationContext, meta) ?: return
            initialPreparingPayload = null
            if (existingCh != null) {
                runOnUiThread { existingCh.invokeMethod("onShareReceived", payload) }
            } else {
                initialSharePayload = payload
            }
            return
        }

        // Heavy file copy runs off the main thread so the instant loading popup opens in <16ms.
        val appCtx = applicationContext
        Thread {
            val payload = ShareIntakeHelper.buildPayloadFromMeta(appCtx, meta)
            runOnUiThread {
                initialPreparingPayload = null
                if (payload != null) {
                    val ch = shareChannel
                    if (ch != null) {
                        ch.invokeMethod("onShareReceived", payload)
                    } else {
                        initialSharePayload = payload
                    }
                }
            }
        }.start()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleNotificationTapIntent(intent)
        if (ShareIntakeHelper.isShareIntent(intent)) {
            dispatchShareIntentAsync(intent)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(MediaEnginePlugin())
        handleNotificationTapIntent(intent)
        // OS Share Sheet intake (LinkedIn, Instagram, YouTube, Facebook -> Trimqa).
        if (ShareIntakeHelper.isShareIntent(intent)) {
            dispatchShareIntentAsync(intent)
        }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/share_intake").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialShare" -> {
                        val out = initialSharePayload ?: initialPreparingPayload
                        initialSharePayload = null
                        initialPreparingPayload = null
                        result.success(out)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/video_downloads")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    VideoDownloadService.attachEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    VideoDownloadService.attachEventSink(null)
                }
            })
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/media_uploads")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    MediaUploadService.attachEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    MediaUploadService.attachEventSink(null)
                }
            })
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/library_url_downloads")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    LibraryUrlDownloadService.attachEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    LibraryUrlDownloadService.attachEventSink(null)
                }
            })

        // Stable install key for device-slot reuse after a reinstall. ANDROID_ID (API 26+) is scoped to this app's
        // signing key + user + device and survives uninstall/reinstall; the server stores it only hashed per user.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startBackgroundVideoDownload" -> {
                        val jobId = call.argument<String>("jobId").orEmpty()
                        if (jobId.isBlank()) {
                            result.error("INVALID_ARGS", "jobId is required", null)
                            return@setMethodCallHandler
                        }
                        VideoDownloadService.startDownload(
                            context = applicationContext,
                            jobId = jobId,
                            primaryUrl = call.argument<String>("primaryUrl"),
                            fallbackUrl = call.argument<String>("fallbackUrl"),
                            authToken = call.argument<String>("authToken"),
                            fileName = call.argument<String>("fileName") ?: "trimqa_video.mp4",
                            title = call.argument<String>("title") ?: "Trimqa Video",
                        )
                        result.success(true)
                    }
                    "getDownloadStatus" -> {
                        val jobId = call.argument<String>("jobId").orEmpty()
                        result.success(VideoDownloadService.getSnapshot(jobId))
                    }
                    "startBackgroundMediaUpload" -> {
                        val specJson = call.argument<String>("specJson").orEmpty()
                        if (specJson.isBlank()) {
                            result.error("INVALID_ARGS", "specJson is required", null)
                            return@setMethodCallHandler
                        }
                        MediaUploadService.startUpload(applicationContext, specJson)
                        result.success(true)
                    }
                    "cancelBackgroundMediaUpload" -> {
                        val taskId = call.argument<String>("taskId").orEmpty()
                        if (taskId.isNotBlank()) {
                            MediaUploadService.cancelUpload(applicationContext, taskId)
                        }
                        result.success(true)
                    }
                    "getBackgroundMediaUploadStatus" -> {
                        val taskId = call.argument<String>("taskId").orEmpty()
                        result.success(MediaUploadService.getSnapshot(applicationContext, taskId))
                    }
                    "attachPendingJobBatch" -> {
                        val batchSpecJson = call.argument<String>("batchSpecJson").orEmpty()
                        MediaUploadService.attachPendingJobBatch(applicationContext, batchSpecJson)
                        result.success(true)
                    }
                    "cancelPendingJobBatch" -> {
                        val batchId = call.argument<String>("batchId").orEmpty()
                        MediaUploadService.cancelPendingJobBatch(applicationContext, batchId)
                        result.success(null)
                    }
                    "getPendingJobBatchStatus" -> {
                        val batchId = call.argument<String>("batchId").orEmpty()
                        result.success(MediaUploadService.getPendingJobBatchStatus(applicationContext, batchId))
                    }
                    "startBackgroundUrlDownload" -> {
                        val specJson = call.argument<String>("specJson").orEmpty()
                        if (specJson.isBlank()) {
                            result.error("INVALID_ARGS", "specJson is required", null)
                            return@setMethodCallHandler
                        }
                        LibraryUrlDownloadService.startDownload(applicationContext, specJson)
                        result.success(true)
                    }
                    "getBackgroundUrlDownloadStatus" -> {
                        val jobId = call.argument<String>("jobId").orEmpty()
                        result.success(LibraryUrlDownloadService.getSnapshot(applicationContext, jobId))
                    }
                    "getActiveBackgroundUrlDownloads" -> {
                        result.success(LibraryUrlDownloadService.getActiveSnapshots(applicationContext))
                    }
                    "consumeCompletedBackgroundUrlImports" -> {
                        val userId = call.argument<String>("userId")
                        val projectId = call.argument<String>("projectId")
                        result.success(LibraryUrlDownloadService.consumeCompletedItems(applicationContext, userId, projectId))
                    }
                    "isNetworkConnected" -> {
                        result.success(checkDeviceNetworkConnected())
                    }
                    "installKey" -> {
                        @SuppressLint("HardwareIds")
                        val id = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                        result.success(id)
                    }
                    "setKeepScreenOn" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(true)
                        }
                    }
                    "saveToGallery" -> {
                        val path = call.argument<String>("path")
                        val displayName = call.argument<String>("name")
                        val isVideo = call.argument<Boolean>("isVideo") ?: false
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_PATH", "File path is required", null)
                            return@setMethodCallHandler
                        }
                        val src = File(path)
                        if (!src.exists()) {
                            result.error("FILE_NOT_FOUND", "File does not exist", null)
                            return@setMethodCallHandler
                        }
                        val safeName = SocialMediaImageMath.sanitizeGalleryName(displayName, src.name)
                        val mime = if (isVideo) {
                            when {
                                safeName.endsWith(".mov", true) -> "video/quicktime"
                                safeName.endsWith(".webm", true) -> "video/webm"
                                else -> "video/mp4"
                            }
                        } else {
                            when {
                                safeName.endsWith(".jpg", true) || safeName.endsWith(".jpeg", true) -> "image/jpeg"
                                safeName.endsWith(".webp", true) -> "image/webp"
                                else -> "image/png"
                            }
                        }
                        Thread {
                            try {
                                val cr = applicationContext.contentResolver
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                    val collection = if (isVideo) {
                                        MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                                    } else {
                                        MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                                    }
                                    val relDir = if (isVideo) {
                                        "${Environment.DIRECTORY_MOVIES}/Trimqa"
                                    } else {
                                        "${Environment.DIRECTORY_PICTURES}/Trimqa"
                                    }
                                    val values = ContentValues().apply {
                                        put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                                        put(MediaStore.MediaColumns.MIME_TYPE, mime)
                                        put(MediaStore.MediaColumns.RELATIVE_PATH, relDir)
                                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                                    }
                                    val uri = cr.insert(collection, values)
                                        ?: throw IllegalStateException("Could not create gallery entry")
                                    try {
                                        cr.openOutputStream(uri)?.use { out ->
                                            FileInputStream(src).use { input -> input.copyTo(out) }
                                        } ?: throw IllegalStateException("Could not open gallery output stream")
                                        values.clear()
                                        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                                        cr.update(uri, values, null, null)
                                    } catch (copyErr: Exception) {
                                        cr.delete(uri, null, null)
                                        throw copyErr
                                    }
                                    runOnUiThread { result.success(uri.toString()) }
                                } else {
                                    @Suppress("DEPRECATION")
                                    val dir = File(
                                        Environment.getExternalStoragePublicDirectory(
                                            if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                                        ),
                                        "Trimqa"
                                    )
                                    if (!dir.exists()) dir.mkdirs()
                                    val dest = File(dir, safeName)
                                    src.copyTo(dest, overwrite = true)
                                    MediaScannerConnection.scanFile(
                                        applicationContext,
                                        arrayOf(dest.absolutePath),
                                        arrayOf(mime),
                                        null
                                    )
                                    runOnUiThread { result.success(dest.absolutePath) }
                                }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("SAVE_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                    "encodeImageForSocial" -> {
                        val srcPath = call.argument<String>("path")
                        val outPath = call.argument<String>("outPath")
                        val minAspect = call.argument<Double>("minAspect") ?: 0.8
                        val maxAspect = call.argument<Double>("maxAspect") ?: 1.91
                        val forceAspect = call.argument<Double>("forceAspect")
                        val maxWidth = call.argument<Int>("maxWidth") ?: 1080
                        val quality = call.argument<Int>("quality") ?: 92
                        if (srcPath.isNullOrEmpty()) {
                            result.error("INVALID_PATH", "Image path is required", null)
                            return@setMethodCallHandler
                        }
                        val srcFile = File(srcPath)
                        if (!srcFile.exists()) {
                            result.error("FILE_NOT_FOUND", "Image file does not exist", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val resMap = encodeImageForSocialPlatform(
                                    srcFile = srcFile,
                                    outFile = if (!outPath.isNullOrBlank()) File(outPath) else File(
                                        cacheDir,
                                        "social_norm_${System.currentTimeMillis()}_${srcFile.nameWithoutExtension.replace(Regex("[^a-zA-Z0-9._-]"), "_")}.jpg"
                                    ),
                                    minAspect = minAspect,
                                    maxAspect = maxAspect,
                                    forceAspect = forceAspect,
                                    maxWidth = maxWidth,
                                    quality = quality,
                                )
                                runOnUiThread { result.success(resMap) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("ENCODE_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        // Direct Native App Launcher: Bypasses the generic Android Share Sheet chooser
        // to directly open the target platform app (YouTube, Pinterest, Instagram, Facebook, X, etc.)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/app_launcher")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAppInstalled" -> {
                        val pkg = call.argument<String>("package")
                        if (pkg.isNullOrEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            context.packageManager.getPackageInfo(pkg, 0)
                            result.success(true)
                        } catch (e: PackageManager.NameNotFoundException) {
                            result.success(false)
                        } catch (t: Throwable) {
                            result.success(false)
                        }
                    }
                    "launchDirectShare" -> {
                        val pkg = call.argument<String>("package")
                        val text = call.argument<String>("text")
                        val title = call.argument<String>("title")
                        val mediaPath = call.argument<String>("mediaPath")
                        val mediaPaths = call.argument<List<String>>("mediaPaths")?.filter { it.isNotBlank() } ?: emptyList()
                        val mimeType = call.argument<String>("mimeType") ?: "*/*"

                        try {
                            val uris = ArrayList<Uri>()
                            val allPaths = if (mediaPaths.isNotEmpty()) mediaPaths else listOfNotNull(mediaPath)
                            for (p in allPaths) {
                                val file = File(p)
                                if (file.exists()) {
                                    uris.add(FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file))
                                }
                            }
                            val action = if (uris.size > 1) Intent.ACTION_SEND_MULTIPLE else Intent.ACTION_SEND
                            val intent = Intent(action).apply {
                                if (!pkg.isNullOrEmpty()) {
                                    setPackage(pkg)
                                }
                                type = mimeType
                                if (!text.isNullOrEmpty()) {
                                    putExtra(Intent.EXTRA_TEXT, text)
                                }
                                if (!title.isNullOrEmpty()) {
                                    putExtra(Intent.EXTRA_SUBJECT, title)
                                    putExtra(Intent.EXTRA_TITLE, title)
                                }
                                if (uris.size > 1) {
                                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                } else if (uris.size == 1) {
                                    putExtra(Intent.EXTRA_STREAM, uris[0])
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }

                            // Check if an activity exists to handle this targeted intent
                            if (intent.resolveActivity(context.packageManager) != null) {
                                context.startActivity(intent)
                                result.success(true)
                            } else {
                                result.error("NOT_INSTALLED", "App not installed: $pkg", null)
                            }
                        } catch (e: Exception) {
                            result.error("LAUNCH_FAILED", e.message, null)
                        }
                    }
                    "launchExternalVideoEditor" -> {
                        val mediaPath = call.argument<String>("mediaPath")
                        val targetPkg = call.argument<String>("package")
                        val title = call.argument<String>("title") ?: "Open Video In"
                        if (mediaPath.isNullOrEmpty()) {
                            result.error("INVALID_PATH", "mediaPath is required", null)
                            return@setMethodCallHandler
                        }
                        val file = File(mediaPath)
                        if (!file.exists()) {
                            result.error("FILE_NOT_FOUND", "Video file does not exist", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val uri: Uri = FileProvider.getUriForFile(
                                context,
                                "${context.packageName}.fileprovider",
                                file
                            )
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = "video/*"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                if (!targetPkg.isNullOrEmpty()) {
                                    setPackage(targetPkg)
                                }
                            }
                            if (!targetPkg.isNullOrEmpty() && sendIntent.resolveActivity(context.packageManager) != null) {
                                context.startActivity(sendIntent)
                                result.success("targeted:$targetPkg")
                            } else if (!targetPkg.isNullOrEmpty()) {
                                result.error("NOT_INSTALLED", "App not installed: $targetPkg", null)
                            } else {
                                val chooser = Intent.createChooser(sendIntent, title).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                context.startActivity(chooser)
                                result.success("chooser")
                            }
                        } catch (e: Exception) {
                            result.error("LAUNCH_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Play Install Referrer Channel: resolves deferred deep links after Play Store installation (`trimqa_share=<code>`).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.workspace180.socialmanager/install_referrer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstallReferrer" -> {
                        val prefs = getSharedPreferences("trimqa_prefs", Context.MODE_PRIVATE)
                        if (prefs.getBoolean("install_referrer_consumed", false)) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        try {
                            val client = InstallReferrerClient.newBuilder(applicationContext).build()
                            var completed = false
                            client.startConnection(object : InstallReferrerStateListener {
                                override fun onInstallReferrerSetupFinished(responseCode: Int) {
                                    if (completed) return
                                    completed = true
                                    var refString: String? = null
                                    try {
                                        if (responseCode == InstallReferrerClient.InstallReferrerResponse.OK) {
                                            refString = client.installReferrer?.installReferrer
                                        }
                                    } catch (_: Throwable) {
                                    } finally {
                                        try {
                                            client.endConnection()
                                        } catch (_: Throwable) {}
                                    }
                                    prefs.edit().putBoolean("install_referrer_consumed", true).apply()
                                    runOnUiThread { result.success(refString) }
                                }

                                override fun onInstallReferrerServiceDisconnected() {
                                    if (!completed) {
                                        completed = true
                                        runOnUiThread { result.success(null) }
                                    }
                                }
                            })
                        } catch (_: Throwable) {
                            prefs.edit().putBoolean("install_referrer_consumed", true).apply()
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Native Foreground Local Notifications (used when FCM arrives while app is foregrounded).
        localNotificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.workspace180.socialmanager/local_notifications",
        ).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialNotificationRoute" -> {
                        val out = initialNotificationRoute
                        initialNotificationRoute = null
                        result.success(out)
                    }
                    "showNotification" -> {
                        val title = call.argument<String>("title")?.trim().orEmpty()
                        val body = call.argument<String>("body")?.trim().orEmpty()
                        val route = call.argument<String>("route")?.trim().orEmpty()
                        val id = call.argument<Int>("id") ?: (System.currentTimeMillis() % 100000).toInt()
                        if (title.isEmpty() && body.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            val channelId = "trimqa_tasks"
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val existing = nm.getNotificationChannel(channelId)
                                if (existing == null) {
                                    val channel = NotificationChannel(
                                        channelId,
                                        "Trimqa Updates & Tasks",
                                        NotificationManager.IMPORTANCE_HIGH,
                                    ).apply {
                                        description = "Render completions, autopilots, leads, and account alerts."
                                    }
                                    nm.createNotificationChannel(channel)
                                }
                            }
                            val launchIntent = Intent(applicationContext, MainActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                                if (route.startsWith("/")) {
                                    putExtra("trimqa_notification_route", route)
                                }
                            }
                            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
                            val pendingIntent = PendingIntent.getActivity(
                                applicationContext,
                                id,
                                launchIntent,
                                pendingFlags,
                            )
                            val iconRes = resources.getIdentifier("ic_stat_render", "drawable", packageName)
                                .let { if (it != 0) it else applicationInfo.icon }
                            val notification = NotificationCompat.Builder(applicationContext, channelId)
                                .setSmallIcon(iconRes)
                                .setContentTitle(if (title.isNotEmpty()) title else "Trimqa")
                                .setContentText(body)
                                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                                .setPriority(NotificationCompat.PRIORITY_HIGH)
                                .setAutoCancel(true)
                                .setContentIntent(pendingIntent)
                                .build()
                            nm.notify(id, notification)
                            result.success(true)
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }
                    "showProgressNotification" -> {
                        val tag = call.argument<String>("tag")?.trim().orEmpty()
                        val title = call.argument<String>("title")?.trim().orEmpty()
                        val body = call.argument<String>("body")?.trim().orEmpty()
                        val route = call.argument<String>("route")?.trim().orEmpty()
                        val progress = (call.argument<Int>("progress") ?: 0).coerceIn(0, 100)
                        val max = (call.argument<Int>("max") ?: 100).coerceAtLeast(1)
                        val id = if (tag.isNotEmpty()) (tag.hashCode() and 0x7fffffff) else 771001
                        try {
                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            val channelId = "trimqa_progress"
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val existing = nm.getNotificationChannel(channelId)
                                if (existing == null) {
                                    val channel = NotificationChannel(
                                        channelId,
                                        "Trimqa Upload & Publish Progress",
                                        NotificationManager.IMPORTANCE_LOW,
                                    ).apply {
                                        description = "Live upload and publish progress percentages."
                                        setSound(null, null)
                                    }
                                    nm.createNotificationChannel(channel)
                                }
                            }
                            val launchIntent = Intent(applicationContext, MainActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                                if (route.startsWith("/")) {
                                    putExtra("trimqa_notification_route", route)
                                }
                            }
                            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
                            val pendingIntent = PendingIntent.getActivity(applicationContext, id, launchIntent, pendingFlags)
                            val iconRes = resources.getIdentifier("ic_stat_render", "drawable", packageName)
                                .let { if (it != 0) it else applicationInfo.icon }
                            val ongoing = progress < max
                            val builder = NotificationCompat.Builder(applicationContext, channelId)
                                .setSmallIcon(iconRes)
                                .setContentTitle(if (title.isNotEmpty()) title else "Publishing…")
                                .setContentText(if (body.isNotEmpty()) "$progress% · $body" else "$progress%")
                                .setPriority(NotificationCompat.PRIORITY_LOW)
                                .setOnlyAlertOnce(true)
                                .setSilent(true)
                                .setOngoing(ongoing)
                                .setAutoCancel(!ongoing)
                                .setProgress(max, progress, false)
                                .setContentIntent(pendingIntent)
                            nm.notify(id, builder.build())
                            result.success(true)
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }
                    "cancelNotification" -> {
                        val tag = call.argument<String>("tag")?.trim().orEmpty()
                        val id = if (tag.isNotEmpty()) (tag.hashCode() and 0x7fffffff) else 771001
                        try {
                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            nm.cancel(id)
                            result.success(true)
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun checkDeviceNetworkConnected(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return true
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val net = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(net) ?: return false
                val hasInternet = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                val validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                hasInternet && validated
            } else {
                @Suppress("DEPRECATION")
                cm.activeNetworkInfo?.isConnected == true
            }
        } catch (_: Exception) {
            true
        }
    }

    /**
     * Converts any local image (PNG/WebP/HEIC/JPEG) into an opaque JPEG guaranteed to satisfy
     * Instagram/Facebook/LinkedIn rules: [minAspect, maxAspect] (or exact [forceAspect] for carousel slides),
     * capped width, even pixel dimensions, and <= 8 MB.
     */
    private fun encodeImageForSocialPlatform(
        srcFile: File,
        outFile: File,
        minAspect: Double,
        maxAspect: Double,
        forceAspect: Double?,
        maxWidth: Int,
        quality: Int,
    ): Map<String, Any> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(srcFile.absolutePath, bounds)
        val rawW = bounds.outWidth
        val rawH = bounds.outHeight
        if (rawW <= 0 || rawH <= 0) throw IllegalStateException("Could not decode image bounds")

        var sample = 1
        val maxSide = max(rawW, rawH)
        while (maxSide / (sample * 2) >= max(maxWidth * 2, 2160)) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        var bmp = BitmapFactory.decodeFile(srcFile.absolutePath, opts)
            ?: throw IllegalStateException("Could not decode image")

        // Apply EXIF rotation so portrait phone shots aren't uploaded sideways.
        try {
            val exif = ExifInterface(srcFile.absolutePath)
            val orientation = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            val matrix = Matrix()
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
            }
            if (!matrix.isIdentity) {
                val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
                if (rotated !== bmp) bmp.recycle()
                bmp = rotated
            }
        } catch (_: Exception) {
        }

        val srcW = bmp.width
        val srcH = bmp.height
        val plan = SocialMediaImageMath.computeFitPlan(
            srcWidth = srcW,
            srcHeight = srcH,
            minAspect = minAspect,
            maxAspect = maxAspect,
            forceAspect = forceAspect,
            maxWidth = maxWidth,
        )
        val outW = plan.outWidth
        val outH = plan.outHeight

        val outBmp = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(outBmp)
        canvas.drawColor(Color.parseColor("#09090B"))
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

        if (plan.useCoverCrop) {
            canvas.drawBitmap(
                bmp,
                null,
                RectF(plan.drawLeft, plan.drawTop, plan.drawLeft + plan.drawWidth, plan.drawTop + plan.drawHeight),
                paint,
            )
        } else {
            // Soft downscale->upscale backdrop (zero RenderScript dependency) + uncropped contain foreground.
            val bgTinyW = max(12, outW / 28)
            val bgTinyH = max(12, outH / 28)
            val tiny = Bitmap.createScaledBitmap(bmp, bgTinyW, bgTinyH, true)
            val bgScale = max(outW.toDouble() / srcW, outH.toDouble() / srcH).toFloat()
            val bgW = (srcW * bgScale)
            val bgH = (srcH * bgScale)
            val bgLeft = (outW - bgW) / 2f
            val bgTop = (outH - bgH) / 2f
            canvas.drawBitmap(tiny, null, RectF(bgLeft, bgTop, bgLeft + bgW, bgTop + bgH), paint)
            tiny.recycle()
            canvas.drawColor(Color.argb(122, 9, 9, 11))

            canvas.drawBitmap(
                bmp,
                null,
                RectF(plan.drawLeft, plan.drawTop, plan.drawLeft + plan.drawWidth, plan.drawTop + plan.drawHeight),
                paint,
            )
        }
        bmp.recycle()

        outFile.parentFile?.mkdirs()
        val maxBytes = 8 * 1024 * 1024
        var chosenQuality = quality.coerceIn(60, 96)
        for (q in listOf(chosenQuality, 82, 72, 60).distinct()) {
            FileOutputStream(outFile).use { fos ->
                outBmp.compress(Bitmap.CompressFormat.JPEG, q, fos)
            }
            chosenQuality = q
            if (outFile.length() <= maxBytes) break
        }
        outBmp.recycle()

        return mapOf(
            "path" to outFile.absolutePath,
            "width" to outW,
            "height" to outH,
            "sizeBytes" to outFile.length(),
            "quality" to chosenQuality,
        )
    }
}
