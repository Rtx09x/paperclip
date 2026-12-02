package dev.paperclip.features

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import android.provider.Settings
import dev.paperclip.connection.bleFeatureTypes
import dev.paperclip.connection.bleMessageTypes
import org.json.JSONObject
import java.util.Locale

/** Owns the Android capabilities of one authenticated peer at a time. Use on the main thread. */
class AndroidFeatures(
    context: Context,
    private val send: (JSONObject) -> Boolean,
    private val changed: () -> Unit = {},
) {
    private val app = context.applicationContext
    private val settings = app.getSharedPreferences("paperclip_features", Context.MODE_PRIVATE)
    internal val directLinks = DirectLinkOpening(app)
    private val systemNotifications = FeatureNotifications(app)
    internal val photos = PhonePhotoRequests(app, settings, systemNotifications, ::emit, ::fail, changed)
    private val clipboard = DeviceClipboard(app)
    private val ringing = FindPhone(app, systemNotifications) { active ->
        emit(message("ringState").put("active", active))
    }
    private val appCalls = AppCallNotifications(app, ::emit, ::fail)
    private val mirrors = NotificationMirror(app, ::emit, appCalls::handles)
    private val localMedia = PhoneMedia(app, ::emit) { packet ->
        phonePlayback = packet?.let(::parseMedia)
        changed()
    }
    private val remoteMedia = ComputerMedia(app, systemNotifications, ::sendMediaCommand)
    private val calls = PhoneCalls(app, ::emit)
    internal val battery = BatterySync(app, settings, systemNotifications, ::emit, changed)
    var autoOpenSharedLinks: Boolean
        get() = settings.getBoolean("autoOpenSharedLinks", true)
        set(value) { settings.edit().putBoolean("autoOpenSharedLinks", value).apply(); changed() }

    private var running = false
    private var connected = false
    private var wifiAvailable = false
    private var requestedMedia = false

    data class RemoteMedia(
        val title: String,
        val artist: String,
        val source: String,
        val playing: Boolean,
        val position: Long,
        val duration: Long,
        val actions: Set<String>,
        val volume: Int? = null,
        val updatedAt: Long = SystemClock.elapsedRealtime(),
    ) {
        fun currentPosition(): Long {
            val elapsed = if (playing) (SystemClock.elapsedRealtime() - updatedAt).coerceAtLeast(0) else 0
            val advanced = position.coerceAtLeast(0) + elapsed
            return if (duration > 0) advanced.coerceAtMost(duration) else advanced
        }
    }

    var media: RemoteMedia? = null
        private set
    var phonePlayback: RemoteMedia? = null
        private set
    fun controlPhone(action: String) = localMedia.command(message("mediaCommand").put("action", action))

    internal val macArtwork get() = remoteMedia.artwork
    val notificationAccess: Boolean
        get() = app.getSystemService(NotificationManager::class.java)
            .isNotificationListenerAccessGranted(PaperClipNotificationListener.component(app))
    val callAccess: Boolean get() = calls.hasStateAccess
    val callControlAccess: Boolean get() = calls.hasAnswerAccess

    var macClipboardRequestsEnabled: Boolean
        get() = settings.getBoolean("mac_clipboard_requests", false)
        set(value) = setPreference("mac_clipboard_requests", value)

    internal fun sendRequestedClipboard(context: Context, requestId: String?): Boolean =
        connected && clipboardSendEnabled && macClipboardRequestsEnabled &&
            clipboard.sendCurrent(context, explicit = false, protectSensitiveClipboard, requested = true) { item ->
                emit(item.put("requestId", requestId))
            }

    internal fun reportClipboardUnavailable() = fail("No clipboard item could be sent from your phone.")

    var clipboardReceiveEnabled: Boolean
        get() = settings.getBoolean("clipboard_receive", true)
        set(value) = setPreference("clipboard_receive", value)

    enum class ClipboardSendMode { OFF, MANUAL, AUTOMATIC }

    var clipboardSendMode: ClipboardSendMode
        get() {
            val saved = settings.getString("clipboard_send_mode", null)
            return ClipboardSendMode.entries.firstOrNull { it.name == saved }
                ?: if (settings.getBoolean("clipboard_send", true)) ClipboardSendMode.MANUAL else ClipboardSendMode.OFF
        }
        set(value) {
            if (clipboardSendMode == value) return
            settings.edit().putString("clipboard_send_mode", value.name).apply()
            changed()
        }

    var clipboardSendEnabled: Boolean
        get() = clipboardSendMode != ClipboardSendMode.OFF
        set(value) {
            clipboardSendMode = if (value) ClipboardSendMode.MANUAL else ClipboardSendMode.OFF
        }

    var protectSensitiveClipboard: Boolean
        get() = settings.getBoolean("clipboard_sensitive", true)
        set(value) = setPreference("clipboard_sensitive", value)

    var notificationSyncEnabled: Boolean
        get() = settings.getBoolean("notification_sync", false)
        set(value) = setPreference("notification_sync", value)

    var mediaSyncEnabled: Boolean
        get() = settings.getBoolean("media_sync", true)
        set(value) = setPreference("media_sync", value)

    var callSyncEnabled: Boolean
        get() = settings.getBoolean("call_sync", false)
        set(value) = setPreference("call_sync", value)

    var calendarRemindersEnabled: Boolean
        get() = settings.getBoolean("calendar_reminders", true)
        set(value) = setPreference("calendar_reminders", value)

    fun notificationAppEnabled(packageName: String): Boolean =
        packageName !in settings.getStringSet("notification_excluded", emptySet()).orEmpty()

    fun setNotificationAppEnabled(packageName: String, enabled: Boolean) {
        val excluded = settings.getStringSet("notification_excluded", emptySet()).orEmpty().toMutableSet()
        if (enabled) excluded.remove(packageName) else excluded.add(packageName)
        settings.edit().putStringSet("notification_excluded", excluded).apply()
        mirrors.reconcile()
        changed()
    }

    fun start() {
        if (running) return
        running = true
        FeatureActionReceiver.handler = ::handleLocalAction
        PaperClipNotificationListener.connectionChanged = ::refreshPermissions
    }

    fun close() {
        if (!running) return
        onDisconnected()
        clearAppCalls()
        calls.stop()
        photos.clear()
        running = false
        FeatureActionReceiver.handler = null
        PaperClipNotificationListener.connectionChanged = null
    }

    fun onConnected(wifi: Boolean = true) {
        if (!running || connected) return
        connected = true
        wifiAvailable = wifi
        battery.start()
        refreshPermissions()
    }

    fun setWifiAvailable(wifi: Boolean) {
        if (!connected || wifiAvailable == wifi) return
        wifiAvailable = wifi
        requestedMedia = false
        refreshPermissions()
        if (mediaSyncEnabled) localMedia.replay()
    }

    fun onDisconnected() {
        if (!connected) return
        connected = false
        wifiAvailable = false
        setMacRinging(false)
        battery.stop()
        ringing.stop()
        mirrors.stop()
        localMedia.stop()
        // Keep observing call state across a transient transport loss.
        systemNotifications.cancelPeerPrompts()
        requestedMedia = false
        resetRemoteMedia()
        changed()
    }

    private fun clearAppCalls() {
        PaperClipNotificationListener.onAppCall = null
        PaperClipNotificationListener.onAppCallRemoved = null
        appCalls.stop()
    }

    fun refreshPermissions() {
        val listenerReady = connected && notificationAccess && PaperClipNotificationListener.current != null
        if (listenerReady && callSyncEnabled) {
            if (PaperClipNotificationListener.onAppCall == null) {
                PaperClipNotificationListener.onAppCall = appCalls::posted
                PaperClipNotificationListener.onAppCallRemoved = appCalls::removed
                runCatching { PaperClipNotificationListener.current?.activeNotifications }
                    .getOrNull()?.sortedBy { it.postTime }?.forEach(appCalls::posted)
            }
        } else clearAppCalls()
        if (wifiAvailable && listenerReady && notificationSyncEnabled) mirrors.start(::notificationAppEnabled)
        else mirrors.stop(notifyPeer = wifiAvailable)

        if (listenerReady && mediaSyncEnabled) localMedia.start()
        else localMedia.stop(notifyPeer = connected)

        if (connected && callSyncEnabled && callAccess) calls.start()
        else calls.stop(notifyPeer = connected)

        if (connected && mediaSyncEnabled && !requestedMedia) {
            requestedMedia = emit(message("mediaRequest"))
        }
        if (connected) {
            emit(message("capabilities")
                .put("notifications", wifiAvailable && listenerReady && notificationSyncEnabled)
                .put("media", listenerReady && mediaSyncEnabled)
                .put("mediaReceive", mediaSyncEnabled)
                .put("photo", photos.available)
                .put("calls", callSyncEnabled && (calls.isObserving || listenerReady))
                .put("dial", wifiAvailable && systemNotifications.canRequest && calls.isSupported))
        }
        battery.refreshAlert()
        changed()
    }

    fun openNotificationAccess() {
        app.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    fun sendClipboard(context: Context = app, explicit: Boolean = true): Boolean {
        if (!connected || !clipboardSendEnabled) return false
        if (!explicit && clipboardSendMode != ClipboardSendMode.AUTOMATIC) return false
        return clipboard.sendCurrent(context, explicit, protectSensitiveClipboard, send = ::emit)
    }

    internal fun prepareSharedImage(uri: Uri): JSONObject? = clipboard.prepareImage(app, uri)

    internal fun sendSharedImage(image: JSONObject): Boolean = clipboardSendEnabled && emit(image)

    fun sendText(text: String): Boolean = connected && clipboardSendEnabled && text.isNotEmpty() &&
        text.toByteArray(Charsets.UTF_8).size <= CLIPBOARD_TEXT_BYTES &&
        emit(message("clipboard").put("text", text).put("explicit", true))

    fun sendLink(url: String): Boolean = normalizedWebLink(url)?.let {
        emit(message("link").put("url", it.toString()))
    } ?: false

    var macRinging = false
        private set
    private val ringHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val ringExpiry = Runnable { setMacRinging(false) }

    fun setMacRingRequested(active: Boolean): Boolean {
        if (!emit(message(if (active) "ring" else "stopRing"))) return false
        setMacRinging(active)
        return true
    }

    private fun setMacRinging(active: Boolean) {
        ringHandler.removeCallbacks(ringExpiry)
        if (active) ringHandler.postDelayed(ringExpiry, 31_000)
        if (macRinging != active) {
            macRinging = active
            changed()
        }
    }

    fun sendMediaCommand(action: String, position: Long? = null, volume: Int? = null): Boolean {
        if (!connected || !mediaSyncEnabled || action !in media?.actions.orEmpty()) return false
        val command = message("mediaCommand").put("action", action)
        when (action) {
            "seek" -> command.put("position", position?.takeIf { it >= 0 } ?: return false)
            "volume" -> command.put("volume", volume?.takeIf { it in 0..100 } ?: return false)
        }
        return emit(command)
    }

    /** Returns true for recognized feature messages, including disabled capabilities. */
    fun handle(input: JSONObject): Boolean {
        if (!connected) return false
        val type = input.optString("type")
        if (!wifiAvailable && type !in fallbackMessages) return false
        when (type) {
            "battery" -> battery.receive(input)
            "ring" -> if (!ringing.start()) {
                emit(message("ringState").put("active", false))
                fail("The phone could not play its Find sound.")
            }
            "stopRing" -> ringing.stop()
            "ringState" -> (input.opt("active") as? Boolean)?.let(::setMacRinging)
            "link" -> {
                val uri = normalizedWebLink(input.optString("url"))
                if (uri == null) fail("Android can open HTTP and HTTPS links.")
                else if (!directLinks.open(uri) && !systemNotifications.link(uri)) fail("Allow PaperClip alerts on Android to open links.")
            }
            "getClipboard" -> {
                if (!macClipboardRequestsEnabled || !clipboardSendEnabled) {
                    fail("Enable Allow Paste from Phone in PaperClip’s Android settings.")
                } else if (!directLinks.launch(Intent(app, dev.paperclip.GetClipboardActivity::class.java)
                        .putExtra("requestId", input.opt("requestId") as? String))) {
                    fail("Unlock your phone and enable direct opening in PaperClip’s Android settings.")
                }
            }
            "clipboard" -> {
                if (!clipboardReceiveEnabled) fail("Clipboard receiving is turned off on Android.")
                else if (!clipboard.receive(input, protectSensitiveClipboard)) fail("Android could not receive the clipboard item.")
            }
            "notificationReply" -> if (!mirrors.reply(input.optString("id"), input.optString("text"))) {
                fail("The notification no longer accepts a reply.")
            }
            "notificationDismiss" -> if (!mirrors.dismiss(input.optString("id"))) {
                fail("The notification can no longer be dismissed.")
            }
            "mediaRequest" -> if (mediaSyncEnabled) localMedia.replay()
            "mediaState" -> if (mediaSyncEnabled) updateRemoteMedia(input)
            "mediaCommand" -> if (!mediaSyncEnabled || !localMedia.command(input)) {
                fail("The phone media session cannot perform that action.")
            }
            "calendarReminder" -> if (calendarRemindersEnabled) systemNotifications.reminder(input)
            "photoRequest" -> photos.handle(input, bluetooth = !wifiAvailable)
            "dial" -> {
                val number = input.optString("number")
                if (!calls.isSupported || !number.matches(Regex("\\+?[0-9]{3,18}"))) {
                    fail("Android needs a phone number to open in the dialer.")
                } else if (!systemNotifications.dial(number)) {
                    fail("Allow PaperClip alerts on Android to receive dial requests.")
                }
            }
            "callRefresh" -> {
                val id = input.optString("id")
                val restored = if (id.isEmpty()) false else appCalls.replay(id) || calls.replay(id)
                if (!restored && !appCalls.replay() && !calls.replay() && id.isNotEmpty()) {
                    emit(message("callState").put("id", id).put("state", "ended"))
                }
            }
            "callCommand" -> {
                val id = input.optString("id")
                when {
                    appCalls.owns(id) -> if (!appCalls.command(input)) fail("This app call no longer offers that action.")
                    calls.owns(id) -> if (!calls.command(input)) fail("The phone dialer could not perform that action.")
                    else -> {
                        emit(message("callState").put("id", id).put("state", "ended"))
                        if (!appCalls.replay()) calls.replay()
                        fail("The call changed before the action arrived. Check the current call.")
                    }
                }
            }
            "capabilities", "error" -> Unit
            else -> return false
        }
        return true
    }

    private fun updateRemoteMedia(input: JSONObject) {
        if (!input.optBoolean("available")) {
            resetRemoteMedia()
        } else {
            media = parseMedia(input).also { remoteMedia.show(it, input.optString("artwork").takeIf { art -> art.isNotEmpty() }) }
        }
        changed()
    }

    private fun parseMedia(input: JSONObject): RemoteMedia {
        val actions = input.optJSONArray("actions")
        return RemoteMedia(
                input.optString("title").take(300),
                input.optString("artist").take(300),
                input.optString("source").take(180),
                input.optBoolean("playing"),
                input.optLong("position", -1).coerceAtLeast(-1),
                input.optLong("duration", -1).coerceAtLeast(-1),
                (0 until (actions?.length() ?: 0).coerceAtMost(12))
                    .mapNotNull { actions?.optString(it)?.takeIf(implementedMediaActions::contains) }.toSet(),
                input.optInt("volume", -1).takeIf { it in 0..100 },
        )
    }

    private fun resetRemoteMedia() {
        media = null
        remoteMedia.close()
    }

    private fun setPreference(key: String, value: Boolean) {
        settings.edit().putBoolean(key, value).apply()
        if (!mediaSyncEnabled) {
            requestedMedia = false
            resetRemoteMedia()
        }
        refreshPermissions()
    }

    private fun handleLocalAction(action: String) {
        if (action == "stopRing") ringing.stop() else sendMediaCommand(action)
    }

    private fun fail(message: String) {
        emit(message("error").put("message", message))
    }

    private fun emit(message: JSONObject): Boolean =
        connected && message.toString().toByteArray(Charsets.UTF_8).size <= MAX_FEATURE_BYTES && send(message)
}

internal const val MAX_FEATURE_BYTES = 512 * 1024 - 16
internal const val CLIPBOARD_TEXT_BYTES = 240_000
private val fallbackMessages = bleFeatureTypes + bleMessageTypes
internal val implementedMediaActions = setOf("play", "pause", "next", "previous", "seek", "volume")
internal fun message(type: String): JSONObject = JSONObject().put("type", type)

internal fun normalizedWebLink(input: String): Uri? {
    val text = input.trim()
    if (text.length !in 1..8000 || text.any { it.isISOControl() || it.isWhitespace() || it == '\\' }) return null
    val uri = Uri.parse(text)
    val scheme = uri.scheme?.lowercase(Locale.ROOT)
    if (scheme !in setOf("http", "https") || uri.host.isNullOrBlank() || uri.userInfo != null) return null
    return uri.normalizeScheme()
}

class FeatureActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION) intent.getStringExtra("command")?.let { handler?.invoke(it) }
    }

    internal companion object {
        const val ACTION = "dev.paperclip.FEATURE_ACTION"
        var handler: ((String) -> Unit)? = null
    }
}
