package dev.paperclip.features.transfer

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.AtomicFile
import android.webkit.MimeTypeMap
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID
import org.json.JSONObject

internal const val FILE_CHUNK_SIZE = 128 * 1024
internal const val MAX_FILE_SIZE = 16L * 1024 * 1024 * 1024
internal val transferIdPattern = Regex("[A-Za-z0-9_-]{1,64}")

internal class TransferStorage(private val context: Context) {
    private val resolver = context.contentResolver
    private val directory = File(context.filesDir, "file-transfers")
    private val journal = AtomicFile(File(directory, "history.json"))
    private var stagedBytes = 0L

    fun restore(): JSONObject {
        check(directory.isDirectory || directory.mkdirs())
        stagedBytes = directory.listFiles().orEmpty().filter { it.extension == "part" }.sumOf(File::length)
        return try {
            JSONObject(journal.readFully().toString(Charsets.UTF_8))
        } catch (_: java.io.FileNotFoundException) {
            JSONObject()
        }
    }

    fun save(json: JSONObject) {
        val output = journal.startWrite()
        try {
            output.write(json.toString().toByteArray(Charsets.UTF_8))
            journal.finishWrite(output)
        } catch (error: Exception) {
            journal.failWrite(output)
            throw error
        }
    }

    fun cleanOrphans(ids: Set<String>) {
        directory.listFiles().orEmpty().filter { it.extension == "part" && it.nameWithoutExtension !in ids }
            .forEach(::removeStage)
    }

    fun stage(id: String): File {
        require(transferIdPattern.matches(id))
        return File(directory, "$id.part")
    }

    fun length(id: String): Long = stage(id).length()

    @Synchronized
    fun canStage(count: Long): Boolean =
        count in 0..MAX_STAGED_SIZE - stagedBytes &&
            count <= (directory.usableSpace - FREE_SPACE_RESERVE).coerceAtLeast(0)

    @Synchronized
    fun append(id: String, offset: Long, data: ByteArray) {
        RandomAccessFile(stage(id), "rw").use { file ->
            file.seek(offset)
            appendStaged(file, offset, data, data.size)
        }
    }

    @Synchronized
    private fun appendStaged(file: RandomAccessFile, offset: Long, data: ByteArray, count: Int) {
        if (file.length() != offset) throw IOException("The partial file changed")
        if (!canStage(count.toLong())) throw IOException("There is insufficient space to stage this file")
        try {
            file.write(data, 0, count)
        } finally {
            stagedBytes += file.length() - offset
        }
    }

    fun removeStage(id: String) = removeStage(stage(id))

    @Synchronized
    private fun removeStage(file: File) {
        val before = file.length()
        if (file.delete()) stagedBytes -= before
    }

    fun uriName(uri: Uri): String = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
        ?.use { if (it.moveToFirst()) it.getString(0) else null }
        ?.let(::safeFilename) ?: "Shared file"

    fun prepare(id: String, uri: Uri, canceled: () -> Boolean): PreparedFile {
        require(uri.scheme == "content") { "This file must be shared using a content URI" }
        val name = uriName(uri)
        val md = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(512 * 1024)
        var offset = 0L
        val input = resolver.openInputStream(uri) ?: throw IOException("This file could not be opened")
        input.use {
            RandomAccessFile(stage(id), "rw").use { staged ->
                if (staged.length() != 0L) throw IOException("The partial file changed")
                while (true) {
                    if (canceled()) throw IOException("Transfer was canceled")
                    val count = it.read(buffer)
                    if (count < 0) break
                    if (count == 0) continue
                    if (offset + count > MAX_FILE_SIZE) throw IOException("This file exceeds the 16 GiB transfer limit")
                    appendStaged(staged, offset, buffer, count)
                    md.update(buffer, 0, count)
                    offset += count
                }
                staged.fd.sync()
            }
        }
        return PreparedFile(name, offset, md.digest().hex())
    }

    fun newDestination(record: TransferRecord): Uri {
        val tree = record.destination
        val name = record.entry.name
        val mime = mimeType(name)
        if (tree != null) {
            val parent = treeRoot(tree)
            val pendingName = ".paperclip-${UUID.randomUUID()}.part"
            return DocumentsContract.createDocument(resolver, parent, mime, pendingName)
                ?: throw IOException("The destination folder could not create a file")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) throw IOException("Choose a download folder first")
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/PaperClip")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        return resolver.insert(MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
            ?: throw IOException("Downloads could not create a file")
    }

    fun destinationName(record: TransferRecord, reservedNames: List<String>): String {
        val tree = record.destination ?: return record.entry.name
        val taken = children(tree, treeRoot(tree)).mapTo(HashSet()) { it.name.lowercase(Locale.ROOT) }
        reservedNames.mapTo(taken) { it.lowercase(Locale.ROOT) }
        val name = record.entry.name
        val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
        val stem = name.substring(0, dot)
        val extension = name.substring(dot)
        var candidate = name
        var suffix = 2
        while (candidate.lowercase(Locale.ROOT) in taken) {
            candidate = "${stem.take(100)} ($suffix)$extension"
            suffix++
        }
        return candidate
    }

    fun copyForCommit(plan: DestinationPlan, canceled: () -> Boolean): Uri? {
        val tree = plan.folder
        if (tree == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            resolver.query(plan.uri, arrayOf(MediaStore.MediaColumns.IS_PENDING), null, null, null)?.use {
                if (it.moveToFirst() && it.getInt(0) == 0) return plan.uri
            }
        }
        if (tree != null && plan.recovering) {
            val children = children(tree, treeRoot(tree))
            val existing = children.firstOrNull { it.name == plan.name && it.size == plan.size }
            if (existing != null && (existing.uri == plan.uri || children.none { it.uri == plan.uri }) &&
                resolver.openInputStream(existing.uri)?.use { it.sha256(canceled) } == plan.sha256) {
                return existing.uri
            }
        }
        if (canceled()) throw IOException("Transfer was interrupted")
        // Keep the destination hidden until the exact bytes supplied to its provider
        // match the sender's length and digest. Read the staging file only once.
        var copied = 0L
        val digest = MessageDigest.getInstance("SHA-256")
        resolver.openOutputStream(plan.uri, "wt")?.use { output ->
            stage(plan.id).inputStream().buffered().use { input ->
                val buffer = ByteArray(FILE_CHUNK_SIZE)
                while (true) {
                    if (canceled()) throw IOException("Transfer was interrupted")
                    val count = input.read(buffer)
                    if (count < 0) break
                    copied += count
                    if (copied > plan.size) throw IOException("The file did not pass its integrity check")
                    output.write(buffer, 0, count)
                    digest.update(buffer, 0, count)
                }
            }
        } ?: throw IOException("The destination file could not be opened")
        if (copied != plan.size || digest.digest().hex() != plan.sha256) {
            throw IOException("The file did not pass its integrity check")
        }
        return null
    }

    fun publishDestination(plan: DestinationPlan): Uri {
        if (plan.folder != null) {
            return DocumentsContract.renameDocument(resolver, plan.uri, plan.name)
                ?: throw IOException("The destination file could not be published")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            if (resolver.update(plan.uri, values, null, null) == 1) return plan.uri
        }
        throw IOException("The download could not be published")
    }

    fun removeDestination(record: TransferRecord) {
        val target = record.commitUri ?: return
        runCatching {
            if (record.destination != null) DocumentsContract.deleteDocument(resolver, target)
            else resolver.delete(target, null, null)
        }
    }

    fun outbox(tree: Uri): Uri {
        val parent = treeRoot(tree)
        return children(tree, parent).firstOrNull {
            it.name == "Send" && it.mime == DocumentsContract.Document.MIME_TYPE_DIR
        }?.uri ?: DocumentsContract.createDocument(resolver, parent, DocumentsContract.Document.MIME_TYPE_DIR, "Send")
            ?: throw IOException("The Send folder could not be created")
    }

    fun outboxFiles(tree: Uri, outbox: Uri): List<FolderItem> =
        children(tree, outbox).filter { it.mime != DocumentsContract.Document.MIME_TYPE_DIR && !it.name.startsWith(".") }

    fun outboxSignature(uri: Uri): String? = resolver.query(
        uri, arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED),
        null, null, null
    )?.use { cursor ->
        if (cursor.moveToFirst()) fileSignature(cursor.getString(0), cursor.getLong(1), cursor.getLong(2)) else null
    }

    private fun treeRoot(tree: Uri) = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun children(tree: Uri, folder: Uri): List<FolderItem> {
        return resolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(folder)),
            arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
                Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED), null, null, null
        )?.use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    add(FolderItem(DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0)),
                        cursor.getString(1), cursor.getString(2), cursor.getLong(3), cursor.getLong(4)))
                }
            }
        }.orEmpty()
    }

    companion object {
        private const val MAX_STAGED_SIZE = 32L * 1024 * 1024 * 1024
        private const val FREE_SPACE_RESERVE = 16L * 1024 * 1024

        private fun mimeType(name: String): String = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase(Locale.ROOT))
            ?: "application/octet-stream"
    }
}

internal data class DestinationPlan(
    val id: String,
    val uri: Uri,
    val folder: Uri?,
    val name: String,
    val size: Long,
    val sha256: String,
    val recovering: Boolean
)

internal data class FolderItem(val uri: Uri, val name: String, val mime: String, val size: Long, val modified: Long) {
    val signature get() = fileSignature(name, size, modified)
}

private fun fileSignature(name: String, size: Long, modified: Long) = "$name:$size:$modified"
internal data class PreparedFile(val name: String, val size: Long, val sha256: String)

internal fun safeFilename(value: String): String = value
    .replace(Regex("[\\\\/:*?\"<>|\\p{C}]"), "_")
    .trim { it.isWhitespace() || it == '.' }
    .take(120)
    .ifBlank { "Shared file" }

internal fun java.io.InputStream.sha256(canceled: () -> Boolean): String {
    val md = MessageDigest.getInstance("SHA-256")
    val buffer = ByteArray(FILE_CHUNK_SIZE)
    while (true) {
        if (canceled()) throw IOException("Transfer was interrupted")
        val count = read(buffer)
        if (count < 0) break
        md.update(buffer, 0, count)
    }
    return md.digest().hex()
}

private fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }
