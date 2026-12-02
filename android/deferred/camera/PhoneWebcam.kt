package dev.paperclip.features

import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import org.json.JSONObject
import java.util.UUID

/** Owns the pending approval and lease for one authenticated camera request. */
internal class PhoneWebcam(
    private val context: Context,
    private val notifications: FeatureNotifications,
    private val send: (JSONObject) -> Boolean,
) {
    private data class Request(val id: String, val expiresAt: Long)
    private val main = Handler(Looper.getMainLooper())
    private val expire = Runnable { stop("error", "The camera request expired.") }
    private var request: Request? = null

    @Volatile private var activeID: String? = null
    private var dismiss: (() -> Unit)? = null

    val supported: Boolean get() = context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)

    fun start(input: JSONObject) {
        val id = id(input) ?: return
        if (request?.id == id) return
        stop()
        if (!supported) {
            state(id, "error", "This phone does not have a camera.")
            return
        }
        request = Request(id, SystemClock.elapsedRealtime() + APPROVAL_MS)
        if (!notifications.webcam(id, APPROVAL_MS)) {
            stop("error", "Allow PaperClip notifications on your phone to approve live camera requests.")
            return
        }
        state(id, "pending")
        main.postDelayed(expire, APPROVAL_MS)
    }

    fun pending(id: String): Boolean {
        val current = request ?: return false
        return current.id == id && SystemClock.elapsedRealtime() < current.expiresAt && activeID == null
    }

    fun present(id: String, dismiss: () -> Unit): Boolean {
        if (!pending(id)) return false
        this.dismiss = dismiss
        return true
    }

    fun approve(id: String): Boolean {
        if (!pending(id) || dismiss == null) return false
        activeID = id
        notifications.hideWebcam()
        renew()
        return true
    }

    fun streaming(id: String) {
        if (activeID == id) state(id, "streaming")
    }

    fun keepAlive(input: JSONObject) {
        if (activeID != null && activeID == id(input)) renew()
    }

    fun frame(id: String, jpeg: ByteArray, rotation: Int): Boolean {
        if (activeID != id) return false
        return send(message("cameraFrame").put("id", id).put("rotation", rotation)
            .put("jpeg", Base64.encodeToString(jpeg, Base64.NO_WRAP)))
    }

    fun finish(id: String, detail: String? = null) {
        if (request?.id == id) stop(if (detail == null) "ended" else "error", detail)
    }

    fun cancel(input: JSONObject) {
        if (request?.id == id(input)) stop()
    }

    fun stop(value: String = "ended", detail: String? = null) {
        val id = request?.id ?: return
        request = null
        activeID = null
        main.removeCallbacks(expire)
        notifications.hideWebcam()
        val close = dismiss
        dismiss = null
        close?.invoke()
        state(id, value, detail)
    }

    private fun renew() {
        main.removeCallbacks(expire)
        main.postDelayed(expire, LEASE_MS)
    }

    private fun state(id: String, state: String, detail: String? = null) {
        send(message("cameraState").put("id", id).put("state", state).put("detail", detail))
    }

    private fun id(input: JSONObject): String? = (input.opt("id") as? String)?.takeIf { value ->
        value.length == 36 && runCatching { UUID.fromString(value).toString().equals(value, true) }.getOrDefault(false)
    }

    private companion object {
        const val APPROVAL_MS = 60_000L
        const val LEASE_MS = 20_000L
    }
}
