package dev.paperclip.features

import android.app.ActivityOptions
import android.app.PendingIntent
import android.app.KeyguardManager
import android.app.Notification
import android.app.Person
import android.content.Context
import android.os.Build
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Mirrors app-owned call notifications. Each command is bound to the live notification. */
internal class AppCallNotifications(private val context: Context, private val send: (JSONObject) -> Boolean,
                                    private val reportFailure: (String) -> Unit) {
    private data class Call(val key: String, val id: String, val started: Long, val state: String, val whatsApp: Boolean)
    private var current: Call? = null
    private val dialer get() = context.getSystemService(TelecomManager::class.java)?.defaultDialerPackage

    private fun isWhatsApp(item: StatusBarNotification) =
        item.packageName == "com.whatsapp" || item.packageName == "com.whatsapp.w4b"

    @Suppress("DEPRECATION")
    private fun controls(item: StatusBarNotification): Map<String, PendingIntent> {
        val n = item.notification
        val native = mapOf("answer" to "android.answerIntent", "decline" to "android.declineIntent",
            "end" to "android.hangUpIntent").mapValues { (_, key) -> n.extras.getParcelable<PendingIntent>(key) }
        val actions = n.actions.orEmpty()
        val locked = context.getSystemService(KeyguardManager::class.java).isDeviceLocked
        fun requiresUnlock(action: Notification.Action) =
            locked && Build.VERSION.SDK_INT >= 31 && action.isAuthenticationRequired

        return buildMap {
            for (action in actions) {
                val intent = action.actionIntent ?: continue
                if (requiresUnlock(action)) continue
                val command = native.entries.firstOrNull { it.value == intent }?.key
                    ?: when (action.title?.toString()?.trim()?.lowercase()) {
                        "answer", "accept", "answer call", "accept call" -> "answer"
                        "decline", "reject", "decline call", "reject call" -> "decline"
                        "hang up", "hangup", "end", "end call", "disconnect" -> "end"
                        else -> continue
                    }
                put(command, intent)
            }
            // CallStyle can carry the answer intent separately from the displayed action buttons.
            if (isWhatsApp(item) && !locked && n.extras.getInt("android.callType") == 1) {
                native["answer"]?.takeIf { it.creatorPackage == item.packageName }?.let { put("answer", it) }
            }
        }
    }

    fun posted(item: StatusBarNotification) {
        val n = item.notification
        if (n.category != Notification.CATEGORY_CALL || n.visibility == Notification.VISIBILITY_SECRET ||
            item.packageName == dialer || item.packageName == "com.samsung.android.incallui") {
            removed(item.key)
            return
        }
        // WhatsApp posts the ringing call itself as an ongoing group summary.
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0 && n.flags and Notification.FLAG_ONGOING_EVENT == 0) {
            removed(item.key)
            return
        }
        val actions = controls(item)
        val whatsapp = isWhatsApp(item)
        val previous = current?.takeIf { it.key == item.key }
        val state = when (n.extras.getInt("android.callType")) {
            1 -> "ringing"
            2 -> "active"
            else -> when {
                "answer" in actions || "decline" in actions -> "ringing"
                "end" in actions -> "active"
                // A locked phone can withhold the actions while still posting an incoming call.
                // Classify the notification independently of which buttons are executable.
                whatsapp && n.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER) -> "active"
                whatsapp && previous?.state == "active" -> "active"
                whatsapp && n.fullScreenIntent != null -> "ringing"
                whatsapp && previous != null -> previous.state
                whatsapp && looksIncoming(n) -> "ringing"
                else -> {
                    if (whatsapp) android.util.Log.i("PaperClipCall", "WhatsApp call notification has no recognized state")
                    removed(item.key)
                    return
                }
            }
        }
        if (whatsapp && previous?.state != state) {
            android.util.Log.i("PaperClipCall", "WhatsApp state=$state answerAvailable=${"answer" in actions}")
        }
        current?.takeIf { it.key != item.key }?.let { removed(it.key) }
        val call = Call(item.key, current?.id ?: UUID.randomUUID().toString(),
            current?.takeIf { it.state == state }?.started ?: System.currentTimeMillis(), state, isWhatsApp(item))
        current = call
        @Suppress("DEPRECATION")
        val person = n.extras.getParcelable<Person>("android.callPerson")
        val app = applicationLabel(context, item.packageName)
        send(message("callState").put("id", call.id).put("state", state).put("startedAt", call.started)
            .put("photo", callerPhoto(context, person, n)).put("app", app).put("name", (person?.name ?: n.extras.getCharSequence(Notification.EXTRA_TITLE) ?: app).toString().take(200))
            .put("actions", JSONArray(actions.keys)))
    }

    private fun looksIncoming(n: Notification): Boolean {
        val texts = listOf(Notification.EXTRA_TEXT, Notification.EXTRA_BIG_TEXT, Notification.EXTRA_SUB_TEXT)
            .mapNotNull { n.extras.getCharSequence(it)?.toString()?.trim()?.lowercase() }
        return texts.any { it.startsWith("incoming ") || it in setOf("voice call", "video call", "ringing") } ||
            n.actions.orEmpty().any { action ->
                action.title?.toString()?.trim()?.lowercase() in
                    setOf("answer", "accept", "answer call", "accept call", "decline", "reject")
            }
    }

    fun removed(key: String) {
        val call = current?.takeIf { it.key == key } ?: return
        current = null
        send(message("callState").put("id", call.id).put("state", "ended"))
    }

    fun stop() { current?.let { removed(it.key) } }
    fun owns(id: String): Boolean = current?.id == id
    fun handles(key: String) = current?.key == key

    fun replay(preferredID: String? = null): Boolean {
        val call = current ?: return false
        if (preferredID != null && call.id != preferredID) return false
        val item = runCatching { PaperClipNotificationListener.current?.getActiveNotifications(arrayOf(call.key))?.firstOrNull() }.getOrNull() ?: return false
        posted(item)
        return current?.id == call.id
    }

    fun command(input: JSONObject): Boolean {
        val call = current?.takeIf { it.id == input.optString("id") } ?: return false
        val command = input.optString("action")
        fun failed(reason: String): Boolean {
            if (!call.whatsApp || command != "answer") return false
            reportFailure(reason)
            return true // This is an app-owned call; the SIM handler cannot act on it.
        }
        val listener = PaperClipNotificationListener.current
            ?: return failed("Allow notification access on your phone to answer WhatsApp calls.")
        return try {
            val item = listener.getActiveNotifications(arrayOf(call.key)).firstOrNull()
                ?: return failed("This WhatsApp call is no longer available.")
            val intent = controls(item)[command]
                ?: return failed("WhatsApp isn’t offering Answer remotely. Answer on your phone.")
            if (isWhatsApp(item) && command == "answer" && call.state == "ringing" &&
                intent.creatorPackage == item.packageName && Build.VERSION.SDK_INT >= 34) {
                // The paired Mac just invoked this exact live call action. Allow its phone UI to open.
                val options = ActivityOptions.makeBasic()
                    .setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                intent.send(context, 0, null, null, null, null, options.toBundle())
            } else {
                intent.send()
            }
            true
        } catch (_: PendingIntent.CanceledException) {
            failed("WhatsApp withdrew the Answer action. Check the call on your phone.")
        } catch (_: SecurityException) {
            failed("Android blocked the WhatsApp action. Unlock your phone and answer there.")
        }
    }
}

internal fun callerPhoto(context: Context, person: Person?, notification: Notification): String? = runCatching {
    val drawable = (person?.icon ?: notification.getLargeIcon())?.loadDrawable(context) ?: return null
    val bitmap = android.graphics.Bitmap.createBitmap(64, 64, android.graphics.Bitmap.Config.ARGB_8888)
    try {
        drawable.setBounds(0, 0, 64, 64)
        drawable.draw(android.graphics.Canvas(bitmap))
        val output = java.io.ByteArrayOutputStream()
        bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 75, output)
        if (output.size() > 4500) return null
        android.util.Base64.encodeToString(output.toByteArray(), android.util.Base64.NO_WRAP)
    } finally { bitmap.recycle() }
}.getOrNull()
