package dev.agapa.folioagent

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.nio.channels.FileChannel
import java.security.MessageDigest
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream

/**
 * Storage Access Framework (SAF) channel handler for FolioAgent.
 *
 * Uses Android's scoped-storage SAF APIs exclusively (zero `MANAGE_EXTERNAL_STORAGE`)
 * and queries `DocumentsContract` directly with minimal column projections on a
 * background executor so large folder trees remain fast and never block the UI thread.
 */
class SafHandler(
    private val activity: Activity,
    private val channel: MethodChannel? = null,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/saf"
        private const val REQUEST_PICK_FOLDER = 4101
        private const val REQUEST_PICK_FILES = 4102
        private const val REQUEST_SAVE_FILE = 4103
    }

    private val ioExecutor: ExecutorService = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val openFileDescriptors = ConcurrentHashMap<String, ParcelFileDescriptor>()

    private var pendingFolderResult: MethodChannel.Result? = null
    private var pendingFilesResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveSourcePath: String? = null
    private var pendingSaveTransferId: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickFolder" -> {
                val initialUri = call.argument<String>("initialUri")
                handlePickFolder(initialUri, result)
            }
            "pickFiles" -> {
                val allowMultiple = call.argument<Boolean>("allowMultiple") ?: false
                val mimeTypes = call.argument<List<String>>("mimeTypes") ?: emptyList()
                handlePickFiles(allowMultiple, mimeTypes, result)
            }
            "checkFolderAccess" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing folder uri", null)
                    return
                }
                runAsync(result) { checkFolderAccess(Uri.parse(uri)) }
            }
            "checkFileAvailability" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { checkFileAvailability(Uri.parse(uri)) }
            }
            "releaseFolderPermission" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                runAsync(result) {
                    releaseFolderPermission(Uri.parse(uri))
                    null
                }
            }
            "listFilesRecursively" -> {
                val treeUri = call.argument<String>("treeUri")
                if (treeUri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing treeUri", null)
                    return
                }
                runAsync(result) { listFilesRecursively(Uri.parse(treeUri)) }
            }
            "getFileMetadata" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { getFileMetadata(Uri.parse(uri)) }
            }
            "readChunk" -> {
                val uri = call.argument<String>("uri")
                val offset = (call.argument<Number>("offset") ?: 0L).toLong()
                val length = (call.argument<Number>("length") ?: 65536).toInt().coerceIn(1, 2 * 1024 * 1024)
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { readChunk(Uri.parse(uri), offset, length) }
            }
            "copyToFile" -> {
                val uri = call.argument<String>("uri")
                val destPath = call.argument<String>("destPath")
                val transferId = call.argument<String>("transferId")
                if (uri.isNullOrBlank() || destPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing uri or destPath", null)
                    return
                }
                runAsync(result) { copyToFile(Uri.parse(uri), destPath, transferId) }
            }
            "extractZipFromUri" -> {
                val uri = call.argument<String>("uri")
                val destDir = call.argument<String>("destDir")
                val transferId = call.argument<String>("transferId")
                val maxEntries = (call.argument<Number>("maxEntries") ?: 256).toInt().coerceIn(1, 4096)
                val maxTotalBytes = (call.argument<Number>("maxTotalBytes") ?: (32L * 1024 * 1024 * 1024)).toLong()
                    .coerceAtLeast(1024L * 1024L)
                if (uri.isNullOrBlank() || destDir.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing uri or destDir", null)
                    return
                }
                runAsync(result) { extractZipFromUri(Uri.parse(uri), destDir, transferId, maxEntries, maxTotalBytes) }
            }
            "saveFromFile" -> {
                val sourcePath = call.argument<String>("sourcePath")
                val suggestedName = call.argument<String>("suggestedName") ?: "export.bin"
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val transferId = call.argument<String>("transferId")
                if (sourcePath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing sourcePath", null)
                    return
                }
                handleSaveFromFile(sourcePath, suggestedName, mimeType, transferId, result)
            }
            "computeSha256" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { computeSha256(Uri.parse(uri)) }
            }
            "openDocument" -> {
                val uri = call.argument<String>("uri")
                val mimeType = call.argument<String>("mimeType")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                handleOpenDocument(Uri.parse(uri), mimeType, result)
            }
            "openFileDescriptor" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { openFileDescriptor(Uri.parse(uri)) }
            }
            "openReadOnlyFd" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { openReadOnlyDetachedFd(Uri.parse(uri)) }
            }
            "closeFileDescriptor" -> {
                val handleId = call.argument<String>("handleId")
                if (handleId.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                runAsync(result) {
                    closeFileDescriptor(handleId)
                    null
                }
            }
            "hasPersistedReadPermission" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                runAsync(result) { hasPersistedReadPermission(Uri.parse(uri)) }
            }
            "releaseDocumentPermission" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                runAsync(result) {
                    releaseDocumentPermission(Uri.parse(uri))
                    null
                }
            }
            "deleteDocument" -> {
                val uri = call.argument<String>("uri")
                if (uri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing document uri", null)
                    return
                }
                runAsync(result) { deleteDocument(Uri.parse(uri)) }
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQUEST_PICK_FOLDER -> {
                val callback = pendingFolderResult ?: return false
                pendingFolderResult = null
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    callback.success(null)
                    return true
                }
                val treeUri = data.data!!
                runAsync(callback) {
                    val rwFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    try {
                        activity.contentResolver.takePersistableUriPermission(treeUri, rwFlags)
                    } catch (_: SecurityException) {
                        activity.contentResolver.takePersistableUriPermission(treeUri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    val displayName = resolveTreeDisplayName(treeUri)
                    mapOf("uri" to treeUri.toString(), "displayName" to displayName)
                }
                return true
            }
            REQUEST_PICK_FILES -> {
                val callback = pendingFilesResult ?: return false
                pendingFilesResult = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    callback.success(emptyList<Map<String, Any?>>())
                    return true
                }
                val uris = mutableListOf<Uri>()
                data.clipData?.let { clip ->
                    for (i in 0 until clip.itemCount) {
                        clip.getItemAt(i)?.uri?.let { uris.add(it) }
                    }
                } ?: data.data?.let { uris.add(it) }

                runAsync(callback) {
                    uris.map { uri ->
                        try {
                            activity.contentResolver.takePersistableUriPermission(
                                uri,
                                Intent.FLAG_GRANT_READ_URI_PERMISSION,
                            )
                        } catch (_: SecurityException) {
                            // Some document providers only grant temporary read access for single-file picks.
                        }
                        val meta = getFileMetadata(uri)
                        mapOf(
                            "uri" to uri.toString(),
                            "displayName" to (meta?.get("fileName") ?: uri.lastPathSegment ?: "document"),
                            "mimeType" to meta?.get("mimeType"),
                            "sizeBytes" to meta?.get("fileSize"),
                        )
                    }
                }
                return true
            }
            REQUEST_SAVE_FILE -> {
                val callback = pendingSaveResult ?: return false
                val sourcePath = pendingSaveSourcePath
                val transferId = pendingSaveTransferId
                pendingSaveResult = null
                pendingSaveSourcePath = null
                pendingSaveTransferId = null

                if (resultCode != Activity.RESULT_OK || data?.data == null || sourcePath.isNullOrBlank()) {
                    callback.success(null)
                    return true
                }
                val destUri = data.data!!
                runAsync(callback) { copyFileToUri(File(sourcePath), destUri, transferId) }
                return true
            }
        }
        return false
    }

    fun dispose() {
        for (pfd in openFileDescriptors.values) {
            try {
                pfd.close()
            } catch (_: Exception) {
            }
        }
        openFileDescriptors.clear()
        ioExecutor.shutdownNow()
    }

    private fun handleOpenDocument(documentUri: Uri, mimeType: String?, result: MethodChannel.Result) {
        val resolvedMime = mimeType?.takeIf { it.isNotBlank() }
            ?: activity.contentResolver.getType(documentUri)
            ?: "*/*"
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(documentUri, resolvedMime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            activity.startActivity(intent)
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("NO_APP_FOUND", "No installed app can open this document type.", null)
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", e.message ?: "Read permission was revoked for this document.", null)
        } catch (e: Exception) {
            result.error("OPEN_FAILED", e.message ?: "Unable to open original document.", null)
        }
    }

    private fun handlePickFolder(initialUri: String?, result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("PICKER_BUSY", "A folder selection dialog is already open", null)
            return
        }
        pendingFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
            if (!initialUri.isNullOrBlank() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(initialUri))
            }
        }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_PICK_FOLDER)
        } catch (e: Exception) {
            pendingFolderResult = null
            result.error("PICKER_FAILED", e.message ?: "Unable to open folder picker", null)
        }
    }

    private fun handlePickFiles(allowMultiple: Boolean, mimeTypes: List<String>, result: MethodChannel.Result) {
        if (pendingFilesResult != null) {
            result.error("PICKER_BUSY", "A file selection dialog is already open", null)
            return
        }
        pendingFilesResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (mimeTypes.size == 1) mimeTypes.first() else "*/*"
            if (mimeTypes.size > 1) {
                putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
            }
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_PICK_FILES)
        } catch (e: Exception) {
            pendingFilesResult = null
            result.error("PICKER_FAILED", e.message ?: "Unable to open file picker", null)
        }
    }

    private fun handleSaveFromFile(
        sourcePath: String,
        suggestedName: String,
        mimeType: String,
        transferId: String?,
        result: MethodChannel.Result,
    ) {
        if (pendingSaveResult != null) {
            result.error("PICKER_BUSY", "A save dialog is already open", null)
            return
        }
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists() || !sourceFile.isFile) {
            result.error("NOT_FOUND", "Source file does not exist: $sourcePath", null)
            return
        }
        pendingSaveResult = result
        pendingSaveSourcePath = sourcePath
        pendingSaveTransferId = transferId
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType.ifBlank { "application/octet-stream" }
            putExtra(Intent.EXTRA_TITLE, suggestedName)
        }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_SAVE_FILE)
        } catch (e: Exception) {
            pendingSaveResult = null
            pendingSaveSourcePath = null
            pendingSaveTransferId = null
            result.error("SAVE_FAILED", e.message ?: "Unable to open save file dialog", null)
        }
    }

    private fun checkFolderAccess(treeUri: Uri): String {
        val persisted = activity.contentResolver.persistedUriPermissions.any {
            it.uri == treeUri && it.isReadPermission
        }
        if (!persisted) return "permissionRevoked"

        return try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
            activity.contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) "accessible" else "missing"
            } ?: "missing"
        } catch (_: SecurityException) {
            "permissionRevoked"
        } catch (_: FileNotFoundException) {
            "missing"
        } catch (_: IllegalArgumentException) {
            "missing"
        } catch (_: Exception) {
            "error"
        }
    }

    private fun checkFileAvailability(documentUri: Uri): String {
        try {
            activity.contentResolver.query(
                documentUri,
                arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) return "accessible"
            }
        } catch (_: SecurityException) {
            return "permissionRevoked"
        } catch (_: FileNotFoundException) {
            return "missing"
        } catch (_: Exception) {
            // Some content providers (MediaStore, DownloadManager, third-party file managers)
            // do not support COLUMN_DOCUMENT_ID; verify direct read access below.
        }

        return try {
            activity.contentResolver.openAssetFileDescriptor(documentUri, "r")?.use {
                "accessible"
            } ?: activity.contentResolver.openInputStream(documentUri)?.use {
                "accessible"
            } ?: "missing"
        } catch (_: SecurityException) {
            "permissionRevoked"
        } catch (_: FileNotFoundException) {
            "missing"
        } catch (_: IllegalArgumentException) {
            "missing"
        } catch (_: Exception) {
            "error"
        }
    }

    private fun releaseFolderPermission(treeUri: Uri) {
        try {
            activity.contentResolver.releasePersistableUriPermission(
                treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } catch (_: SecurityException) {
            try {
                activity.contentResolver.releasePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            } catch (_: SecurityException) {
                // Permission was already revoked by the user or OS.
            }
        }
    }

    private fun openFileDescriptor(documentUri: Uri): Map<String, Any> {
        val pfd = activity.contentResolver.openFileDescriptor(documentUri, "r")
            ?: throw FileNotFoundException("Unable to open file descriptor for $documentUri")
        val handleId = UUID.randomUUID().toString()
        val length = try {
            val statLen = pfd.statSize
            if (statLen >= 0L) statLen else (getFileMetadata(documentUri)?.get("fileSize") as? Number)?.toLong() ?: -1L
        } catch (_: Exception) {
            -1L
        }
        openFileDescriptors[handleId] = pfd
        return mapOf(
            "handleId" to handleId,
            "fd" to pfd.fd,
            "length" to length,
        )
    }

    /**
     * Opens a read-only SAF document and detaches its native POSIX file descriptor.
     * Ownership of the returned integer fd transfers directly to the Rust compute engine, which closes it.
     */
    private fun openReadOnlyDetachedFd(documentUri: Uri): Map<String, Any> {
        val pfd = activity.contentResolver.openFileDescriptor(documentUri, "r")
            ?: throw FileNotFoundException("Unable to open read-only file descriptor for $documentUri")
        val length = try {
            val statLen = pfd.statSize
            if (statLen >= 0L) statLen else (getFileMetadata(documentUri)?.get("fileSize") as? Number)?.toLong() ?: -1L
        } catch (_: Exception) {
            -1L
        }
        val detachedFd = pfd.detachFd()
        return mapOf(
            "fd" to detachedFd,
            "length" to length,
        )
    }

    private fun closeFileDescriptor(handleId: String) {
        val pfd = openFileDescriptors.remove(handleId) ?: return
        try {
            pfd.close()
        } catch (_: Exception) {
        }
    }

    private fun hasPersistedReadPermission(documentUri: Uri): Boolean {
        return activity.contentResolver.persistedUriPermissions.any {
            it.uri == documentUri && it.isReadPermission
        }
    }

    private fun releaseDocumentPermission(documentUri: Uri) {
        try {
            activity.contentResolver.releasePersistableUriPermission(
                documentUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: SecurityException) {
            // Permission was already revoked or non-persistable.
        }
    }

    private fun deleteDocument(documentUri: Uri): Boolean {
        val deleted = try {
            DocumentsContract.deleteDocument(activity.contentResolver, documentUri)
        } catch (e: FileNotFoundException) {
            return true
        } catch (e: SecurityException) {
            throw WritePermissionRequiredException(
                "Write permission is required to delete this file. Re-grant folder access to enable device deletion.",
                e,
            )
        }
        if (!deleted) {
            // Check whether the file is already gone before reporting a failure.
            if (checkFileAvailability(documentUri) == "missing") {
                return true
            }
            throw WritePermissionRequiredException(
                "Android storage provider refused deletion. Re-grant folder access with write permission or exclude the file from the index instead.",
            )
        }
        return true
    }

    private class WritePermissionRequiredException(
        message: String,
        cause: Throwable? = null,
    ) : Exception(message, cause)

    private fun resolveTreeDisplayName(treeUri: Uri): String {
        try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
            activity.contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val name = cursor.getString(0)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {
            // Fall back to URI parsing below.
        }
        val decoded = Uri.decode(treeUri.toString())
        val afterColon = decoded.substringAfterLast(':', decoded)
        return afterColon.substringAfterLast('/').ifBlank { "Folder" }
    }

    private fun listFilesRecursively(treeUri: Uri): List<Map<String, Any?>> {
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )

        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val queue = ArrayDeque<Pair<String, String>>()
        val visited = HashSet<String>()
        val results = ArrayList<Map<String, Any?>>()

        queue.add(rootDocId to "")
        visited.add(rootDocId)

        while (queue.isNotEmpty()) {
            val (currentDocId, relativePrefix) = queue.removeFirst()
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, currentDocId)

            try {
                activity.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                    val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                    val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                    val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                    val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                    if (idIdx < 0 || nameIdx < 0) return@use

                    while (cursor.moveToNext()) {
                        val docId = if (cursor.isNull(idIdx)) null else cursor.getString(idIdx)
                        val name = if (cursor.isNull(nameIdx)) null else cursor.getString(nameIdx)
                        if (docId == null || name == null) continue
                        val mimeType = if (mimeIdx >= 0 && !cursor.isNull(mimeIdx)) {
                            cursor.getString(mimeIdx) ?: "application/octet-stream"
                        } else {
                            "application/octet-stream"
                        }
                        val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                        val lastModified = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) else 0L

                        val relativePath = if (relativePrefix.isEmpty()) name else "$relativePrefix/$name"
                        if (mimeType == DocumentsContract.Document.MIME_TYPE_DIR) {
                            if (visited.add(docId)) {
                                queue.add(docId to relativePath)
                            }
                        } else {
                            val childDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                            results.add(
                                mapOf(
                                    "uri" to childDocUri.toString(),
                                    "rootTreeUri" to treeUri.toString(),
                                    "relativePath" to relativePath,
                                    "fileName" to name,
                                    "mimeType" to mimeType,
                                    "fileSize" to size,
                                    "lastModifiedMs" to lastModified,
                                ),
                            )
                        }
                    }
                }
            } catch (_: SecurityException) {
                // Skip unreadable subdirectory without aborting the entire folder scan.
            }
        }

        return results
    }

    private fun getFileMetadata(documentUri: Uri): Map<String, Any?>? {
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        try {
            activity.contentResolver.query(documentUri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                    val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                    val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                    val name = if (nameIdx >= 0 && !cursor.isNull(nameIdx)) cursor.getString(nameIdx) else null
                    val mimeType = if (mimeIdx >= 0 && !cursor.isNull(mimeIdx)) cursor.getString(mimeIdx) else null
                    val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                    val lastModified = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) else 0L
                    val resolvedName = name ?: documentUri.lastPathSegment?.substringAfterLast('/') ?: "document"
                    val resolvedMime = mimeType ?: activity.contentResolver.getType(documentUri) ?: "application/octet-stream"
                    return mapOf(
                        "uri" to documentUri.toString(),
                        "fileName" to resolvedName,
                        "mimeType" to resolvedMime,
                        "fileSize" to size,
                        "lastModifiedMs" to lastModified,
                        "isDirectory" to (resolvedMime == DocumentsContract.Document.MIME_TYPE_DIR),
                    )
                }
            }
        } catch (_: Exception) {
            // Fall back to OpenableColumns for non-DocumentsProvider URIs.
        }

        return try {
            val openableProjection = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
            activity.contentResolver.query(documentUri, openableProjection, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return null
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameIdx >= 0 && !cursor.isNull(nameIdx)) cursor.getString(nameIdx) else null
                val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                val resolvedName = name ?: documentUri.lastPathSegment?.substringAfterLast('/') ?: "document"
                val resolvedMime = activity.contentResolver.getType(documentUri) ?: "application/octet-stream"
                mapOf(
                    "uri" to documentUri.toString(),
                    "fileName" to resolvedName,
                    "mimeType" to resolvedMime,
                    "fileSize" to size,
                    "lastModifiedMs" to 0L,
                    "isDirectory" to false,
                )
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun readChunk(documentUri: Uri, offset: Long, length: Int): ByteArray {
        // Fast O(1) seek path using ParcelFileDescriptor when provider exposes a seekable FD.
        if (offset > 0) {
            try {
                activity.contentResolver.openFileDescriptor(documentUri, "r")?.use { pfd ->
                    FileInputStream(pfd.fileDescriptor).use { fis ->
                        val fc: FileChannel = fis.channel
                        val fileSize = fc.size()
                        if (offset >= fileSize && fileSize > 0) return ByteArray(0)
                        fc.position(offset)
                        val buffer = ByteArray(length)
                        var totalRead = 0
                        while (totalRead < length) {
                            val read = fis.read(buffer, totalRead, length - totalRead)
                            if (read == -1) break
                            totalRead += read
                        }
                        return if (totalRead == length) buffer else buffer.copyOf(totalRead)
                    }
                }
            } catch (_: Exception) {
                // Fall back to sequential InputStream skip for pipe/virtual streams.
            }
        }

        val inputStream = activity.contentResolver.openInputStream(documentUri)
            ?: throw FileNotFoundException("Unable to open stream for $documentUri")
        inputStream.use { stream ->
            var remainingToSkip = offset
            while (remainingToSkip > 0) {
                val skipped = stream.skip(remainingToSkip)
                if (skipped <= 0) {
                    if (stream.read() == -1) return ByteArray(0)
                    remainingToSkip -= 1
                } else {
                    remainingToSkip -= skipped
                }
            }
            val buffer = ByteArray(length)
            var totalRead = 0
            while (totalRead < length) {
                val read = stream.read(buffer, totalRead, length - totalRead)
                if (read == -1) break
                totalRead += read
            }
            return if (totalRead == length) buffer else buffer.copyOf(totalRead)
        }
    }

    private fun copyToFile(documentUri: Uri, destPath: String, transferId: String?): Map<String, Any> {
        val destFile = File(destPath)
        destFile.parentFile?.mkdirs()
        val inputStream = activity.contentResolver.openInputStream(documentUri)
            ?: throw FileNotFoundException("Unable to open stream for $documentUri")
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(512 * 1024)
        var totalBytes = 0L
        var lastProgressEmitMs = 0L

        inputStream.use { input ->
            FileOutputStream(destFile).use { output ->
                while (true) {
                    val read = input.read(buffer)
                    if (read == -1) break
                    if (read == 0) continue
                    output.write(buffer, 0, read)
                    digest.update(buffer, 0, read)
                    totalBytes += read

                    if (transferId != null && channel != null) {
                        val now = System.currentTimeMillis()
                        if (now - lastProgressEmitMs >= 150) {
                            lastProgressEmitMs = now
                            val bytesSnapshot = totalBytes
                            mainHandler.post {
                                channel.invokeMethod(
                                    "onCopyProgress",
                                    mapOf(
                                        "transferId" to transferId,
                                        "bytesCopied" to bytesSnapshot,
                                    ),
                                )
                            }
                        }
                    }
                }
                output.fd.sync()
            }
        }

        if (transferId != null && channel != null) {
            val bytesSnapshot = totalBytes
            mainHandler.post {
                channel.invokeMethod(
                    "onCopyProgress",
                    mapOf(
                        "transferId" to transferId,
                        "bytesCopied" to bytesSnapshot,
                    ),
                )
            }
        }

        val shaHex = digest.digest().joinToString("") { "%02x".format(it) }
        return mapOf(
            "bytesCopied" to totalBytes,
            "sha256" to shaHex,
        )
    }

    private fun extractZipFromUri(
        documentUri: Uri,
        destDirPath: String,
        transferId: String?,
        maxEntries: Int,
        maxTotalBytes: Long,
    ): Map<String, Any> {
        val destRoot = File(destDirPath)
        if (!destRoot.exists() && !destRoot.mkdirs()) {
            throw IllegalStateException("Unable to create extraction directory: $destDirPath")
        }
        val canonicalRoot = destRoot.canonicalFile
        val canonicalRootPrefix = canonicalRoot.path + File.separator

        val rawInput = activity.contentResolver.openInputStream(documentUri)
            ?: throw FileNotFoundException("Unable to open stream for $documentUri")

        val extractedFiles = ArrayList<String>()
        val buffer = ByteArray(256 * 1024)
        var entryCount = 0
        var totalBytesWritten = 0L
        var lastProgressEmitMs = 0L

        ZipInputStream(BufferedInputStream(rawInput, 64 * 1024)).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: break
                try {
                    val normalizedName = entry.name.replace('\\', '/').trimStart('/')
                    if (normalizedName.isEmpty() ||
                        normalizedName.startsWith("__MACOSX/") ||
                        normalizedName.endsWith("/.DS_Store") ||
                        normalizedName == ".DS_Store" ||
                        normalizedName.substringAfterLast('/').startsWith("._")
                    ) {
                        continue
                    }

                    entryCount += 1
                    if (entryCount > maxEntries) {
                        throw IllegalArgumentException("ZIP archive contains too many entries (limit: $maxEntries).")
                    }

                    val targetFile = File(canonicalRoot, normalizedName).canonicalFile
                    val isInsideRoot = targetFile.path == canonicalRoot.path || targetFile.path.startsWith(canonicalRootPrefix)
                    if (!isInsideRoot) {
                        throw SecurityException("ZIP entry escapes destination directory: ${entry.name}")
                    }

                    if (entry.isDirectory) {
                        targetFile.mkdirs()
                        continue
                    }

                    targetFile.parentFile?.mkdirs()
                    FileOutputStream(targetFile).use { output ->
                        while (true) {
                            val read = zip.read(buffer)
                            if (read == -1) break
                            if (read == 0) continue
                            totalBytesWritten += read
                            if (totalBytesWritten > maxTotalBytes) {
                                throw IllegalArgumentException("Extracted ZIP exceeds maximum allowed size ($maxTotalBytes bytes).")
                            }
                            output.write(buffer, 0, read)

                            if (transferId != null && channel != null) {
                                val now = System.currentTimeMillis()
                                if (now - lastProgressEmitMs >= 150) {
                                    lastProgressEmitMs = now
                                    val bytesSnapshot = totalBytesWritten
                                    mainHandler.post {
                                        channel.invokeMethod(
                                            "onCopyProgress",
                                            mapOf(
                                                "transferId" to transferId,
                                                "bytesCopied" to bytesSnapshot,
                                            ),
                                        )
                                    }
                                }
                            }
                        }
                        output.flush()
                    }

                    val relativePath = targetFile.path.removePrefix(canonicalRootPrefix).replace(File.separatorChar, '/')
                    extractedFiles.add(relativePath)
                } finally {
                    zip.closeEntry()
                }
            }
        }

        if (entryCount == 0 || extractedFiles.isEmpty()) {
            throw IllegalArgumentException("Selected file is not a valid ZIP archive or contains no files.")
        }

        if (transferId != null && channel != null) {
            val bytesSnapshot = totalBytesWritten
            mainHandler.post {
                channel.invokeMethod(
                    "onCopyProgress",
                    mapOf(
                        "transferId" to transferId,
                        "bytesCopied" to bytesSnapshot,
                    ),
                )
            }
        }

        return mapOf(
            "files" to extractedFiles,
            "totalBytes" to totalBytesWritten,
        )
    }

    private fun copyFileToUri(sourceFile: File, destUri: Uri, transferId: String?): Map<String, Any> {
        val outputStream = try {
            activity.contentResolver.openOutputStream(destUri, "wt")
        } catch (_: Exception) {
            null
        } ?: try {
            activity.contentResolver.openOutputStream(destUri, "w")
        } catch (_: Exception) {
            null
        } ?: activity.contentResolver.openOutputStream(destUri)
            ?: throw FileNotFoundException("Unable to open destination stream for $destUri")
        val buffer = ByteArray(512 * 1024)
        var totalBytes = 0L
        var lastProgressEmitMs = 0L

        FileInputStream(sourceFile).use { input ->
            outputStream.use { output ->
                while (true) {
                    val read = input.read(buffer)
                    if (read == -1) break
                    if (read == 0) continue
                    output.write(buffer, 0, read)
                    totalBytes += read

                    if (transferId != null && channel != null) {
                        val now = System.currentTimeMillis()
                        if (now - lastProgressEmitMs >= 150) {
                            lastProgressEmitMs = now
                            val bytesSnapshot = totalBytes
                            mainHandler.post {
                                channel.invokeMethod(
                                    "onCopyProgress",
                                    mapOf(
                                        "transferId" to transferId,
                                        "bytesCopied" to bytesSnapshot,
                                    ),
                                )
                            }
                        }
                    }
                }
                output.flush()
            }
        }

        if (transferId != null && channel != null) {
            val bytesSnapshot = totalBytes
            mainHandler.post {
                channel.invokeMethod(
                    "onCopyProgress",
                    mapOf(
                        "transferId" to transferId,
                        "bytesCopied" to bytesSnapshot,
                    ),
                )
            }
        }

        val displayName = getFileMetadata(destUri)?.get("fileName") as? String
            ?: destUri.lastPathSegment
            ?: sourceFile.name
        return mapOf(
            "uri" to destUri.toString(),
            "displayName" to displayName,
            "bytesWritten" to totalBytes,
        )
    }

    private fun computeSha256(documentUri: Uri): String {
        val inputStream = activity.contentResolver.openInputStream(documentUri)
            ?: throw FileNotFoundException("Unable to open stream for $documentUri")
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(512 * 1024)
        inputStream.use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                if (read == 0) continue
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        ioExecutor.execute {
            try {
                val output = block()
                mainHandler.post { result.success(output) }
            } catch (e: WritePermissionRequiredException) {
                mainHandler.post { result.error("WRITE_PERMISSION_REQUIRED", e.message ?: "Write permission required", null) }
            } catch (e: SecurityException) {
                mainHandler.post { result.error("PERMISSION_DENIED", e.message ?: "Permission denied", null) }
            } catch (e: FileNotFoundException) {
                mainHandler.post { result.error("NOT_FOUND", e.message ?: "File or folder not found", null) }
            } catch (e: Exception) {
                mainHandler.post { result.error("SAF_ERROR", e.message ?: "Unexpected SAF error", null) }
            }
        }
    }
}
