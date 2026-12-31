package dev.agapa.folioagent

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

/**
 * Handles Android `ACTION_SEND`, `ACTION_SEND_MULTIPLE`, and `ACTION_VIEW` intents
 * for FolioAgent's Mobile Share-Sheet & Quick Capture.
 *
 * Copies incoming `content://` streams into a bounded app-private staging cache
 * so Flutter can inspect them immediately for Quick Ask AI or copy them into
 * FolioAgent's indexed `Inbox/` folder without retaining external URI grants.
 */
class ShareCaptureHandler(
    private val activity: Activity,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/share_capture"
        private const val MAX_STAGED_BYTES = 100L * 1024L * 1024L // 100 MB safety guard
        private val URL_REGEX = Regex("""https?://[^\s<>"]+""", RegexOption.IGNORE_CASE)
    }

    private var pendingInitialPayload: Map<String, Any?>? = null

    fun handleIncomingIntent(intent: Intent?, isWarmStart: Boolean) {
        if (intent == null) return
        val payload = extractPayload(intent) ?: return
        if (isWarmStart) {
            channel.invokeMethod("onShareReceived", payload)
        } else {
            pendingInitialPayload = payload
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "consumeInitialShare" -> {
                val payload = pendingInitialPayload
                pendingInitialPayload = null
                result.success(payload)
            }
            else -> result.notImplemented()
        }
    }

    private fun extractPayload(intent: Intent): Map<String, Any?>? {
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND &&
            action != Intent.ACTION_SEND_MULTIPLE &&
            action != Intent.ACTION_VIEW
        ) {
            return null
        }

        val items = mutableListOf<Map<String, Any?>>()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        val extraText = intent.getStringExtra(Intent.EXTRA_TEXT)
        val mimeType = intent.type ?: "application/octet-stream"

        when (action) {
            Intent.ACTION_SEND -> {
                val streamUri = getParcelableUri(intent, Intent.EXTRA_STREAM)
                if (streamUri != null) {
                    stageUri(streamUri, mimeType)?.let { items.add(it) }
                } else if (!extraText.isNullOrBlank()) {
                    val matchedUrl = URL_REGEX.find(extraText)?.value
                    items.add(
                        mapOf(
                            "fileName" to (subject?.takeIf { it.isNotBlank() } ?: "shared_note.md"),
                            "mimeType" to "text/plain",
                            "textContent" to extraText,
                            "sourceUrl" to matchedUrl,
                            "byteSize" to extraText.toByteArray().size,
                        )
                    )
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris = getParcelableUriList(intent, Intent.EXTRA_STREAM)
                for (uri in uris) {
                    stageUri(uri, mimeType)?.let { items.add(it) }
                }
                if (items.isEmpty() && !extraText.isNullOrBlank()) {
                    val matchedUrl = URL_REGEX.find(extraText)?.value
                    items.add(
                        mapOf(
                            "fileName" to (subject?.takeIf { it.isNotBlank() } ?: "shared_note.md"),
                            "mimeType" to "text/plain",
                            "textContent" to extraText,
                            "sourceUrl" to matchedUrl,
                            "byteSize" to extraText.toByteArray().size,
                        )
                    )
                }
            }
            Intent.ACTION_VIEW -> {
                val dataUri = intent.data
                if (dataUri != null && (dataUri.scheme == "content" || dataUri.scheme == "file")) {
                    stageUri(dataUri, mimeType)?.let { items.add(it) }
                }
            }
        }

        if (items.isEmpty()) return null

        val sourceApp = resolveReferrerApp()
        return mapOf(
            "id" to "android_share_${UUID.randomUUID()}",
            "items" to items,
            "sourceApp" to sourceApp,
            "subject" to subject,
            "receivedAtMs" to System.currentTimeMillis(),
        )
    }

    private fun stageUri(uri: Uri, fallbackMime: String): Map<String, Any?>? {
        return try {
            val resolver = activity.contentResolver
            val resolvedMime = resolver.getType(uri) ?: fallbackMime
            var displayName = queryDisplayName(uri) ?: uri.lastPathSegment?.substringAfterLast('/') ?: "shared_file"
            displayName = displayName.replace(Regex("""[^A-Za-z0-9._ -]+"""), "_").take(120).ifBlank { "shared_file" }

            val stagingDir = File(activity.cacheDir, "shared_capture").apply { mkdirs() }
            val stagedFile = File(stagingDir, "${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(8)}_$displayName")

            var totalBytes = 0L
            resolver.openInputStream(uri)?.use { input ->
                FileOutputStream(stagedFile).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        totalBytes += read
                        if (totalBytes > MAX_STAGED_BYTES) {
                            stagedFile.delete()
                            return null
                        }
                        output.write(buffer, 0, read)
                    }
                }
            } ?: return null

            mapOf(
                "fileName" to displayName,
                "mimeType" to resolvedMime,
                "stagedFilePath" to stagedFile.absolutePath,
                "byteSize" to totalBytes,
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveReferrerApp(): String? {
        return try {
            val ref = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) activity.referrer else null
            ref?.host?.takeIf { it.isNotBlank() && it != activity.packageName }
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUri(intent: Intent, key: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Uri::class.java)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUriList(intent: Intent, key: String): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(key, Uri::class.java) ?: emptyList()
        } else {
            intent.getParcelableArrayListExtra(key) ?: emptyList()
        }
    }

    fun dispose() {
        pendingInitialPayload = null
    }
}
