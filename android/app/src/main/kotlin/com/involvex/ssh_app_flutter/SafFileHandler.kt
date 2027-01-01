package com.involvex.ssh_app_flutter

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.OutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.UUID

/**
 * Streams SFTP downloads into a user-picked Android SAF folder tree.
 *
 * `file_picker` returns a `content://` tree URI on Android, which has no
 * `dart:io` path; [DocumentsContract] + [android.content.ContentResolver]
 * are the framework APIs for writing through that grant. Sessions carry an
 * open [OutputStream] so large files stream chunk-by-chunk instead of being
 * buffered whole in memory. No third-party dependencies.
 */
class SafFileHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    private data class Session(val stream: OutputStream, val documentUri: Uri)

    private val sessions = ConcurrentHashMap<String, Session>()
    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        executor.execute {
            try {
                when (call.method) {
                    "openOutput" -> {
                        val treeUri = Uri.parse(requiredString(call, "treeUri"))
                        val relativePath = requiredString(call, "relativePath")
                        val overwrite = call.argument<Boolean>("overwrite") ?: false
                        val sessionId = openOutput(treeUri, relativePath, overwrite)
                        reply(result) { it.success(sessionId) }
                    }
                    "writeBytes" -> {
                        val sessionId = requiredString(call, "id")
                        val bytes = call.argument<ByteArray>("bytes")
                            ?: throw IllegalArgumentException("Missing bytes")
                        writeBytes(sessionId, bytes)
                        reply(result) { it.success(null) }
                    }
                    "closeOutput" -> {
                        closeSession(requiredString(call, "id"), delete = false)
                        reply(result) { it.success(null) }
                    }
                    "abortOutput" -> {
                        closeSession(requiredString(call, "id"), delete = true)
                        reply(result) { it.success(null) }
                    }
                    "exists" -> {
                        val treeUri = Uri.parse(requiredString(call, "treeUri"))
                        val relativePath = requiredString(call, "relativePath")
                        val found = documentExists(treeUri, relativePath)
                        reply(result) { it.success(found) }
                    }
                    "delete" -> {
                        val treeUri = Uri.parse(requiredString(call, "treeUri"))
                        val relativePath = requiredString(call, "relativePath")
                        deleteDocument(treeUri, relativePath)
                        reply(result) { it.success(null) }
                    }
                    else -> reply(result) { it.notImplemented() }
                }
            } catch (error: SafException) {
                reply(result) { it.error(error.code, error.message, null) }
            } catch (error: SecurityException) {
                reply(result) {
                    it.error(
                        "PERMISSION",
                        "Android denied access to the selected folder: ${error.message}",
                        null,
                    )
                }
            } catch (error: FileNotFoundException) {
                reply(result) {
                    it.error(
                        "NOT_FOUND",
                        "The selected folder or file was not found: ${error.message}",
                        null,
                    )
                }
            } catch (error: Exception) {
                reply(result) {
                    it.error(
                        "SAF_ERROR",
                        "Writing to the selected folder failed: ${error.message}",
                        null,
                    )
                }
            }
        }
    }

    private fun reply(result: MethodChannel.Result, block: (MethodChannel.Result) -> Unit) {
        mainHandler.post { block(result) }
    }

    private fun requiredString(call: MethodCall, name: String): String {
        val value = call.argument<String>(name)
        if (value.isNullOrBlank()) {
            throw SafException("INVALID_ARGUMENT", "Missing argument: $name")
        }
        return value
    }

    private class SafException(val code: String, message: String) : Exception(message)

    private fun segmentsOf(relativePath: String): List<String> {
        val segments = relativePath.replace('\\', '/')
            .split('/')
            .filter { it.isNotEmpty() && it != "." }
        if (segments.isEmpty() || segments.any { it == ".." }) {
            throw SafException("INVALID_ARGUMENT", "Invalid SAF path: $relativePath")
        }
        return segments
    }

    private fun openOutput(treeUri: Uri, relativePath: String, overwrite: Boolean): String {
        val segments = segmentsOf(relativePath)
        val parentSegments = segments.dropLast(1)
        val name = segments.last()
        val parentUri = ensureDirectory(treeUri, parentSegments)
        val existing = findChild(treeUri, parentUri, name, directory = false)
        if (existing != null) {
            if (!overwrite) {
                throw SafException(
                    "ALREADY_EXISTS",
                    "A file named \"$name\" already exists in the selected folder",
                )
            }
            if (!DocumentsContract.deleteDocument(context.contentResolver, existing)) {
                throw SafException("SAF_ERROR", "Could not replace existing file \"$name\"")
            }
        }
        val documentUri = DocumentsContract.createDocument(
            context.contentResolver,
            parentUri,
            "application/octet-stream",
            name,
        ) ?: throw SafException("CREATE_FAILED", "Could not create \"$name\" in the selected folder")
        val stream = context.contentResolver.openOutputStream(documentUri, "w")
            ?: throw SafException("OPEN_FAILED", "Could not open \"$name\" for writing")
        val sessionId = UUID.randomUUID().toString()
        sessions[sessionId] = Session(stream, documentUri)
        return sessionId
    }

    private fun writeBytes(sessionId: String, bytes: ByteArray) {
        val session = sessions[sessionId]
            ?: throw SafException("SESSION_NOT_FOUND", "SAF output session expired")
        session.stream.write(bytes)
    }

    private fun closeSession(sessionId: String, delete: Boolean) {
        val session = sessions.remove(sessionId) ?: return
        try {
            session.stream.flush()
        } finally {
            session.stream.close()
        }
        if (delete) {
            try {
                DocumentsContract.deleteDocument(context.contentResolver, session.documentUri)
            } catch (_: Exception) {
                // Best-effort partial-file cleanup.
            }
        }
    }

    private fun documentExists(treeUri: Uri, relativePath: String): Boolean {
        val segments = segmentsOf(relativePath)
        var parentUri = treeDocumentUri(treeUri)
        for (segment in segments.dropLast(1)) {
            parentUri = findChild(treeUri, parentUri, segment, directory = true) ?: return false
        }
        return findChild(treeUri, parentUri, segments.last(), directory = false) != null ||
            findChild(treeUri, parentUri, segments.last(), directory = true) != null
    }

    private fun deleteDocument(treeUri: Uri, relativePath: String) {
        val segments = segmentsOf(relativePath)
        var parentUri = treeDocumentUri(treeUri)
        for (segment in segments.dropLast(1)) {
            parentUri = findChild(treeUri, parentUri, segment, directory = true) ?: return
        }
        val target = findChild(treeUri, parentUri, segments.last(), directory = false)
            ?: findChild(treeUri, parentUri, segments.last(), directory = true)
            ?: return
        DocumentsContract.deleteDocument(context.contentResolver, target)
    }

    private fun treeDocumentUri(treeUri: Uri): Uri {
        val documentId = DocumentsContract.getTreeDocumentId(treeUri)
        return DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)
    }

    private fun ensureDirectory(treeUri: Uri, segments: List<String>): Uri {
        var current = treeDocumentUri(treeUri)
        for (segment in segments) {
            val existing = findChild(treeUri, current, segment, directory = true)
            current = existing ?: DocumentsContract.createDocument(
                context.contentResolver,
                current,
                DocumentsContract.Document.MIME_TYPE_DIR,
                segment,
            ) ?: throw SafException(
                "CREATE_FAILED",
                "Could not create folder \"$segment\" in the selected folder",
            )
        }
        return current
    }

    /**
     * Finds a direct child by display name. Directory lookups match the
     * directory MIME type; file lookups match any non-directory child.
     */
    private fun findChild(
        treeUri: Uri,
        parentUri: Uri,
        name: String,
        directory: Boolean,
    ): Uri? {
        val parentDocumentId = DocumentsContract.getDocumentId(parentUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            parentDocumentId,
        )
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIndex = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIndex = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIndex = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                if (cursor.getString(nameIndex) != name) continue
                val isDirectory =
                    cursor.getString(mimeIndex) == DocumentsContract.Document.MIME_TYPE_DIR
                if (isDirectory != directory) continue
                val childId = cursor.getString(idIndex) ?: continue
                return DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
            }
        }
        return null
    }

    companion object {
        private const val CHANNEL = "com.involvex.ssh_app/saf_file"
    }
}
