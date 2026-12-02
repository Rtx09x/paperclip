package dev.paperclip.features

import android.app.KeyguardManager
import android.app.Notification
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** The OS binds this service only after the owner grants notification access. */
class PaperClipNotificationListener : NotificationListenerService() {
    override fun onListenerConnected() {
        current = this
        connectionChanged?.invoke()
    }

    override fun onListenerDisconnected() {
        if (current == this) {
            current = null
            connectionChanged?.invoke()
        }
    }

    override fun onDestroy() {
        if (current == this) onListenerDisconnected()
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        onAppCall?.invoke(sbn)
        onCallPosted?.invoke(sbn)
        onPosted?.invoke(sbn)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        onAppCallRemoved?.invoke(sbn.key)
        onRemoved?.invoke(sbn.key)
    }

    companion object {
        internal var current: PaperClipNotificationListener? = null
        internal var connectionChanged: (() -> Unit)? = null
        internal var onAppCall: ((StatusBarNotification) -> Unit)? = null
        internal var onAppCallRemoved: ((String) -> Unit)? = null
        internal var onCallPosted: ((StatusBarNotification) -> Unit)? = null
        internal var onPosted: ((StatusBarNotification) -> Unit)? = null
        internal var onRemoved: ((String) -> Unit)? = null

        fun component(context: Context): ComponentName = ComponentName(context, PaperClipNotificationListener::class.java)
    }
}

internal class NotificationMirror(private val context: Context, private val send: (JSONObject) -> Boolean, private val callHandled: (String) -> Boolean) {
    private var filter: ((String) -> Boolean)? = null
    private val advertised = mutableMapOf<String, Int>()

    fun start(appAllowed: (String) -> Boolean) {
        if (filter != null) return
        filter = appAllowed
        PaperClipNotificationListener.onPosted = ::publish
        PaperClipNotificationListener.onRemoved = ::remove
        reconcile()
    }

    fun stop(notifyPeer: Boolean = false) {
        if (filter == null) return
        PaperClipNotificationListener.onPosted = null
        PaperClipNotificationListener.onRemoved = null
        filter = null
        if (notifyPeer) advertised.keys.toList().forEach(::remove)
        advertised.clear()
    }

    fun reconcile() {
        if (filter == null) return
        val listener = PaperClipNotificationListener.current ?: return
        val list = runCatching { listener.activeNotifications }.getOrNull() ?: return
        val active = list.associateBy(StatusBarNotification::getKey)
        advertised.keys.toList().forEach { key ->
            if (active[key]?.let(::eligible) != true) remove(key)
        }
        val cutoff = System.currentTimeMillis() - 120_000L
        list.asSequence().filter { it.postTime >= cutoff && eligible(it) }
            .sortedByDescending(StatusBarNotification::getPostTime)
            .take(6).toList().asReversed().forEach(::publish)
    }

    fun reply(id: String, text: String): Boolean {
        if (text.isBlank() || text.length > 8000) return false
        val notification = currentForAction(id) ?: return false
        val (action, input) = replyAction(notification.notification) ?: return false
        return runCatching {
            val fillIn = Intent()
            RemoteInput.addResultsToIntent(arrayOf(input), fillIn, Bundle().apply {
                putCharSequence(input.resultKey, text)
            })
            RemoteInput.setResultsSource(fillIn, RemoteInput.SOURCE_FREE_FORM_INPUT)
            action.actionIntent.send(context, 0, fillIn)
        }.isSuccess
    }

    fun dismiss(id: String): Boolean {
        if (currentForAction(id)?.isClearable != true) return false
        val listener = PaperClipNotificationListener.current ?: return false
        return runCatching { listener.cancelNotification(id) }.isSuccess
    }

    private fun currentForAction(id: String): StatusBarNotification? {
        if (filter == null || id !in advertised) return null
        val listener = PaperClipNotificationListener.current ?: return null
        return runCatching { listener.getActiveNotifications(arrayOf(id))?.firstOrNull(::eligible) }.getOrNull()
    }

    private fun eligible(item: StatusBarNotification): Boolean {
        if (callHandled(item.key) || item.packageName == context.packageName || filter?.invoke(item.packageName) != true) return false
        val value = item.notification
        return value.visibility != Notification.VISIBILITY_SECRET &&
            value.flags and Notification.FLAG_GROUP_SUMMARY == 0 &&
            (value.flags and Notification.FLAG_FOREGROUND_SERVICE == 0 || value.category == Notification.CATEGORY_CALL)
    }

    private fun publish(item: StatusBarNotification) {
        if (!eligible(item)) {
            remove(item.key)
            return
        }
        val value = item.notification
        val title = value.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty().take(360)
        val body = (value.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: value.extras.getCharSequence(Notification.EXTRA_TEXT)
            ?: value.extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.lastOrNull())
            ?.toString().orEmpty().take(2400)
        if (title.isBlank() && body.isBlank()) return
        val packet = message("notification")
            .put("id", item.key)
            .put("app", applicationLabel(context, item.packageName))
            .put("package", item.packageName)
            .put("title", title)
            .put("body", body)
            .put("clearable", item.isClearable)
            .put("canReply", replyAction(value) != null)
            .put("time", item.postTime)
        val signature = packet.toString().hashCode()
        if (advertised[item.key] == signature) return
        icon(value, item.packageName)?.let { packet.put("icon", it) }
        if (send(packet)) advertised[item.key] = signature
    }

    private fun remove(id: String) {
        if (advertised.remove(id) != null) send(message("notificationRemoved").put("id", id))
    }

    private fun replyAction(notification: Notification): Pair<Notification.Action, RemoteInput>? {
        val candidates = notification.actions.orEmpty().sortedBy { it.semanticAction != Notification.Action.SEMANTIC_ACTION_REPLY }
        for (action in candidates) {
            if (Build.VERSION.SDK_INT >= 31 && action.isAuthenticationRequired &&
                context.getSystemService(KeyguardManager::class.java).isDeviceLocked) continue
            if (action.actionIntent == null) continue
            val input = action.remoteInputs?.firstOrNull { it.allowFreeFormInput } ?: continue
            return action to input
        }
        return null
    }

    private fun icon(notification: Notification, pkg: String): String? = runCatching {
        val drawable = runCatching { context.packageManager.getApplicationIcon(pkg) }.getOrNull()
            ?: notification.smallIcon?.loadDrawable(context) ?: return null
        val bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
        try {
            drawable.setBounds(0, 0, bitmap.width, bitmap.height)
            drawable.draw(Canvas(bitmap))
            val output = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
            Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)
        } finally {
            bitmap.recycle()
        }
    }.getOrNull()
}

internal fun applicationLabel(context: Context, packageName: String): String =
    runCatching {
        @Suppress("DEPRECATION")
        val app = context.packageManager.getApplicationInfo(packageName, 0)
        context.packageManager.getApplicationLabel(app).toString()
    }.getOrDefault(packageName.substringAfterLast('.')).take(180)
