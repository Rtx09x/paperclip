package dev.paperclip.features

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.PersistableBundle
import android.provider.OpenableColumns
import android.util.AtomicFile
import android.util.Base64
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID

internal class DeviceClipboard(private val app: Context) {
    fun sendCurrent(
        context: Context, explicit: Boolean, protectSensitive: Boolean, requested: Boolean = false, send: (JSONObject) -> Boolean,
    ): Boolean {
        val clip = runCatching { context.getSystemService(ClipboardManager::class.java)?.primaryClip }
            .getOrNull() ?: return false
        if (clip.itemCount == 0) return false
        val extras = clip.description.extras
        val sensitive = extras?.getBoolean(SENSITIVE) == true
        if (!explicit && ((!requested && extras?.getBoolean(ORIGIN) == true) || sensitive && protectSensitive)) return false
        val item = clip.getItemAt(0)
        val uri = item.uri?.takeIf { it.scheme == "content" }
        val isImage = uri != null && (clip.description.hasMimeType("image/*") ||
            runCatching { context.contentResolver.getType(uri)?.startsWith("image/") == true }.getOrDefault(false))
        val message = if (uri != null && isImage) {
            prepareImage(context, uri) ?: return false
        } else {
            val text = item.text?.toString() ?: return false
            if (text.isEmpty() || text.toByteArray(Charsets.UTF_8).size > CLIPBOARD_TEXT_BYTES) return false
            message("clipboard").put("text", text)
        }.put("explicit", explicit)
        if (sensitive) message.put("sensitive", true)
        return send(message)
    }

    fun prepareImage(context: Context, uri: Uri): JSONObject? {
        if (uri.scheme != "content") return null
        val bytes = runCatching { readImage(context, uri) }.getOrNull() ?: return null
        return message("clipboard").put("explicit", true)
            .put("image", Base64.encodeToString(bytes, Base64.NO_WRAP))
            .put("mime", imageType(bytes))
    }

    fun receive(message: JSONObject, protectSensitive: Boolean): Boolean = runCatching {
        val sensitive = message.optBoolean("sensitive")
        if (sensitive && protectSensitive && !message.optBoolean("explicit")) return true
        val text = message.opt("text") as? String
        val image = message.opt("image") as? String
        val clip = when {
            text != null && image == null && text.toByteArray(Charsets.UTF_8).size <= CLIPBOARD_TEXT_BYTES -> ClipData.newPlainText("From PaperClip", text)
            image != null && text == null -> storeImage(image) ?: return false
            else -> return false
        }
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_REMOTE_DEVICE", true)
            putBoolean(ORIGIN, true)
            if (sensitive) putBoolean(SENSITIVE, true)
        }
        app.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        if (image == null) ClipboardImageProvider.clear(app)
        true
    }.getOrDefault(false)

    private fun storeImage(encoded: String): ClipData? {
        if (encoded.length > MAX_IMAGE_BYTES / 3 * 4 + 4) return null
        val bytes = Base64.decode(encoded, Base64.DEFAULT)
        val mime = imageType(bytes) ?: return null
        val uri = ClipboardImageProvider.store(app, bytes, mime)
        return ClipData("From PaperClip", arrayOf(mime), ClipData.Item(uri))
    }

    private fun readImage(context: Context, uri: Uri): ByteArray? {
        val bytes = readSmallImage(context, uri)
        if (bytes != null && imageType(bytes) != null) return bytes
        return resizeImage(context, uri)
    }

    private fun readSmallImage(context: Context, uri: Uri): ByteArray? {
        return context.contentResolver.openInputStream(uri)?.use { stream ->
            val output = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = stream.read(buffer)
                if (count < 0) break
                if (output.size() + count > MAX_IMAGE_BYTES) return null
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }
    }

    @Suppress("DEPRECATION")
    private fun resizeImage(context: Context, uri: Uri): ByteArray? {
        val resolver = context.contentResolver
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        val edge = maxOf(options.outWidth, options.outHeight)
        var sample = 1
        while (edge / sample > 2000) sample *= 2
        options.inSampleSize = sample
        options.inJustDecodeBounds = false
        val original = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) } ?: return null
        try {
            for (limit in listOf(1600, 1100, 720, 480)) {
                val scale = minOf(1.0, limit.toDouble() / maxOf(original.width, original.height))
                val image = if (scale == 1.0) original else Bitmap.createScaledBitmap(
                    original, (original.width * scale).toInt().coerceAtLeast(1),
                    (original.height * scale).toInt().coerceAtLeast(1), true,
                )
                try {
                    val output = java.io.ByteArrayOutputStream()
                    val format = if (image.hasAlpha()) Bitmap.CompressFormat.WEBP else Bitmap.CompressFormat.JPEG
                    if (image.compress(format, 85, output) && output.size() <= MAX_IMAGE_BYTES) {
                        return output.toByteArray()
                    }
                } finally {
                    if (image !== original) image.recycle()
                }
            }
            return null
        } finally {
            original.recycle()
        }
    }

    private fun imageType(bytes: ByteArray): String? {
        if (bytes.isEmpty() || bytes.size > MAX_IMAGE_BYTES) return null
        val info = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, info)
        if (info.outWidth <= 0 || info.outHeight <= 0 || info.outWidth.toLong() * info.outHeight > 32_000_000) return null
        return info.outMimeType?.takeIf { it in ClipboardImageProvider.formats }
    }

    private companion object {
        const val MAX_IMAGE_BYTES = 350_000
        const val ORIGIN = "dev.paperclip.clipboard.received"
        const val SENSITIVE = "android.content.extra.IS_SENSITIVE"
    }
}

/** Gives Android's clipboard one bounded image URI through its normal temporary URI grants. */
class ClipboardImageProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException()
        return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?,
    ): Cursor {
        val file = file(uri)
        val columns = projection?.toList()?.toTypedArray() ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(columns, 1).apply {
            addRow(columns.map { column ->
                when (column) {
                    OpenableColumns.DISPLAY_NAME -> "PaperClip image.${file.extension}"
                    OpenableColumns.SIZE -> file.length()
                    else -> null
                }
            })
        }
    }

    override fun getType(uri: Uri): String? = formats.entries.firstOrNull { it.value == file(uri).extension }?.key

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()

    override fun update(
        uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?,
    ): Int = throw UnsupportedOperationException()

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()

    private fun file(uri: Uri): File {
        val name = uri.pathSegments.singleOrNull()?.takeIf(fileName::matches) ?: throw FileNotFoundException()
        return File(directory(requireNotNull(context)), name).takeIf(File::isFile) ?: throw FileNotFoundException()
    }

    internal companion object {
        val formats = mapOf("image/png" to "png", "image/jpeg" to "jpg", "image/webp" to "webp", "image/gif" to "gif")
        private val fileName = Regex("[a-f0-9-]{36}\\.(png|jpg|webp|gif)")

        fun store(context: Context, bytes: ByteArray, mime: String): Uri {
            val directory = directory(context).apply { mkdirs() }
            val name = "${UUID.randomUUID()}.${formats.getValue(mime)}"
            val target = AtomicFile(File(directory, name))
            val stream = target.startWrite()
            try {
                stream.write(bytes)
                target.finishWrite(stream)
            } catch (error: Exception) {
                target.failWrite(stream)
                throw error
            }
            directory.listFiles()?.forEach { file -> if (file.name != name) file.delete() }
            return Uri.Builder().scheme("content").authority("${context.packageName}.clipboard").appendPath(name).build()
        }

        fun clear(context: Context) {
            directory(context).listFiles()?.forEach(File::delete)
        }

        private fun directory(context: Context): File = File(context.cacheDir, "paperclip_current_clip")
    }
}
