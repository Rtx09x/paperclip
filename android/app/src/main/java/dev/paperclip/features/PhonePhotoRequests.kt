package dev.paperclip.features

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.SystemClock
import android.util.Base64
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.UUID
import kotlin.math.roundToInt

/** Owns the lifetime of one still-photo request from the paired Mac. */
internal class PhonePhotoRequests(
    private val app: Context,
    private val settings: SharedPreferences,
    private val systemNotifications: FeatureNotifications,
    private val emit: (JSONObject) -> Boolean,
    private val fail: (String) -> Unit,
    private val changed: () -> Unit,
) {
    private data class Request(val id: String, val expiresAt: Long, val bluetooth: Boolean)

    private var pending: Request? = null
    private val hasCamera: Boolean
        get() = app.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
    val available: Boolean get() = hasCamera && systemNotifications.canRequest

    var automatic: Boolean
        get() = settings.getBoolean("automaticPhoto", false)
        set(value) {
            settings.edit().putBoolean("automaticPhoto", value).apply()
            changed()
        }
    var openInForeground: ((String) -> Boolean)? = null

    fun active(id: String?): String? {
        val request = pending ?: return null
        return id?.takeIf { it == request.id && SystemClock.elapsedRealtime() < request.expiresAt }
    }

    fun consume(id: String?): String? = active(id)?.also { clear() }

    fun usesBluetooth(id: String): Boolean = active(id) != null && pending?.bluetooth == true

    fun cancel(id: String?) {
        consume(id)?.let { emit(message("photoCanceled").put("requestId", it)) }
    }

    fun clear() {
        pending = null
        systemNotifications.cancelPhotoPrompt()
    }

    fun handle(input: JSONObject, bluetooth: Boolean) {
        val requestId = (input.opt("requestId") as? String)?.takeIf { id ->
            id.length == 36 && runCatching { UUID.fromString(id).toString() == id }.getOrDefault(false)
        }
        clear()
        if (!hasCamera) {
            fail("This phone does not expose a camera.")
            return
        }
        if (requestId != null) {
            pending = Request(requestId, SystemClock.elapsedRealtime() + LIFETIME_MILLIS, bluetooth)
        }
        val opened = automatic && requestId != null && openInForeground?.invoke(requestId) == true
        if (!opened && !systemNotifications.photo(requestId)) {
            clear()
            fail("Allow PaperClip alerts on Android to receive photo requests.")
        }
    }

    companion object {
        const val LIFETIME_MILLIS = 300_000L
        private const val MAX_BLUETOOTH_PHOTO_BYTES = 350_000

        fun bluetoothResult(context: Context, uri: Uri, requestId: String): JSONObject? = runCatching {
            val source = ImageDecoder.createSource(context.contentResolver, uri)
            val image = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                val scale = minOf(1.0, 1_280.0 / maxOf(info.size.width, info.size.height))
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.setTargetSize(
                    (info.size.width * scale).roundToInt().coerceAtLeast(1),
                    (info.size.height * scale).roundToInt().coerceAtLeast(1),
                )
            }
            try {
                val output = ByteArrayOutputStream()
                for (quality in listOf(82, 68, 52, 35)) {
                    output.reset()
                    if (image.compress(Bitmap.CompressFormat.JPEG, quality, output) &&
                        output.size() in 1..MAX_BLUETOOTH_PHOTO_BYTES
                    ) {
                        return message("photoResult").put("requestId", requestId).put("mime", "image/jpeg")
                            .put("image", Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP))
                    }
                }
                null
            } finally {
                image.recycle()
            }
        }.getOrNull()
    }
}
