package com.workspace180.socialmanager

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.webkit.MimeTypeMap
import java.io.File
import java.util.UUID

/**
 * Pure helper utilities for OS Share Sheet intake (ACTION_SEND / ACTION_SEND_MULTIPLE).
 * Safe on cold start & warm resume; validates MIME/size (250 MB cap per file).
 */
object ShareIntakeHelper {
    const val MAX_SHARE_FILE_BYTES: Long = 250L * 1024L * 1024L
    const val MAX_SHARE_FILES: Int = 12
    private val URL_REGEX = Regex("""https?://[^\s<>"')\]}]+""", RegexOption.IGNORE_CASE)

    fun extractFirstUrl(text: String?): String? {
        if (text.isNullOrBlank()) return null
        val m = URL_REGEX.find(text) ?: return null
        return m.value.trimEnd('.', ',', ';', '!', '?')
    }

    fun detectPlatform(url: String?, sharedText: String?): String {
        val hay = "${url.orEmpty()} ${sharedText.orEmpty()}".lowercase()
        return when {
            hay.contains("youtube.com") || hay.contains("youtu.be") -> "youtube"
            hay.contains("instagram.com") || hay.contains("ig.me") -> "instagram"
            hay.contains("facebook.com") || hay.contains("fb.watch") -> "facebook"
            hay.contains("linkedin.com") || hay.contains("lnkd.in") -> "linkedin"
            else -> "unknown"
        }
    }

    fun isShareIntent(intent: Intent?): Boolean {
        val action = intent?.action ?: return false
        return action == Intent.ACTION_SEND || action == Intent.ACTION_SEND_MULTIPLE
    }

    data class FastShareMeta(
        val text: String?,
        val url: String?,
        val mimeType: String,
        val platformHint: String,
        val uris: List<Uri>,
    ) {
        fun toPreparingMap(): Map<String, Any?> = mapOf(
            "preparing" to true,
            "text" to text,
            "url" to url,
            "mimeType" to mimeType,
            "platformHint" to platformHint,
            "files" to emptyList<Map<String, String>>(),
            "receivedAtMs" to System.currentTimeMillis(),
        )
    }

    @Suppress("DEPRECATION")
    fun extractFastMeta(intent: Intent?): FastShareMeta? {
        if (intent == null || !isShareIntent(intent)) return null
        val mime = intent.type ?: "*/*"
        val extraText = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val extraSubject = intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val combinedText = listOfNotNull(extraSubject, extraText)
            .distinct()
            .joinToString("\n")
            .takeIf { it.isNotEmpty() }
        val firstUrl = extractFirstUrl(combinedText)

        val uris = mutableListOf<Uri>()
        if (intent.action == Intent.ACTION_SEND) {
            val stream = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (stream != null) uris.add(stream)
        } else if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            val streams = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            if (streams != null) uris.addAll(streams.take(MAX_SHARE_FILES))
        }

        if (combinedText == null && uris.isEmpty()) return null
        return FastShareMeta(
            text = combinedText,
            url = firstUrl,
            mimeType = mime,
            platformHint = detectPlatform(firstUrl, combinedText),
            uris = uris.take(MAX_SHARE_FILES),
        )
    }

    fun buildPayloadFromMeta(context: Context, meta: FastShareMeta): Map<String, Any?>? {
        val copiedFiles = mutableListOf<Map<String, String>>()
        val cacheDir = File(context.cacheDir, "shared_intake").apply { mkdirs() }
        for (uri in meta.uris.take(MAX_SHARE_FILES)) {
            val copied = copyUriToCache(context, uri, meta.mimeType, cacheDir) ?: continue
            copiedFiles.add(copied)
        }
        if (meta.text == null && copiedFiles.isEmpty()) return null
        return mapOf(
            "text" to meta.text,
            "url" to meta.url,
            "mimeType" to meta.mimeType,
            "platformHint" to meta.platformHint,
            "files" to copiedFiles,
            "receivedAtMs" to System.currentTimeMillis(),
        )
    }

    fun extractPayload(context: Context, intent: Intent?): Map<String, Any?>? {
        val meta = extractFastMeta(intent) ?: return null
        return buildPayloadFromMeta(context, meta)
    }

    private fun copyUriToCache(context: Context, uri: Uri, fallbackMime: String, cacheDir: File): Map<String, String>? {
        return try {
            val resolver = context.contentResolver
            val resolvedMime = resolver.getType(uri) ?: fallbackMime
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolvedMime)
                ?: when {
                    resolvedMime.startsWith("image/") -> "jpg"
                    resolvedMime.startsWith("video/") -> "mp4"
                    resolvedMime.contains("pdf") -> "pdf"
                    else -> "bin"
                }
            val dest = File(cacheDir, "share_${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(8)}.$ext")
            var total = 0L
            resolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        total += read
                        if (total > MAX_SHARE_FILE_BYTES) {
                            dest.delete()
                            return null
                        }
                        output.write(buf, 0, read)
                    }
                }
            } ?: return null
            if (total == 0L) {
                dest.delete()
                return null
            }
            mapOf(
                "path" to dest.absolutePath,
                "name" to dest.name,
                "mimeType" to resolvedMime,
            )
        } catch (_: Throwable) {
            null
        }
    }
}
