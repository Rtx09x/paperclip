package dev.paperclip.features

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.provider.Settings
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
    private val systemNotifications = FeatureNotifications(app)
    private val clipboard = DeviceClipboard(app)
    private val ringing = FindPhone(app, systemNotifications) { active ->
        emit(message("ringState").put("active", active))
    }
    private val mirrors = NotificationMirror(app, ::emit)
    private val localMedia = PhoneMedia(app, ::emit)
    private val remoteMedia = ComputerMedia(app, systemNotifications, ::sendMediaCommand)
    private val calls = PhoneCalls(app, ::emit)
    private var running = false
    private var connected = false
    var wifiAvailable = false
        private set
    private var lastBattery: Battery? = null
    private var requestedMedia = false
    private var alertedLowBattery = false

    data class Battery(val level: Int, val charging: Boolean)
    data class RemoteMedia(
        val title: String,
        val artist: String,
        val source: String,
        val playing: Boolean,
        val position: Long,
        val duration: Long,
        val actions: Set<String>,
        val volume: Int? = null,
    )

    var remoteBattery: Battery? = null
        private set
    var media: RemoteMedia? = null
        private set
    val notificationAccess: Boolean
        get() = app.getSystemService(NotificationManager::class.java)
            .isNotificationListenerAccessGranted(PaperClipNotificationListener.component(app))
    val callAccess: Boolean get() = calls.hasStateAccess
    val callControlAccess: Boolean get() = calls.hasAnswerAccess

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
        get() = settings.getBoolean("media_sync", false)
        set(value) = setPreference("media_sync", value)

    var callSyncEnabled: Boolean
        get() = settings.getBoolean("call_sync", false)
        set(value) = setPreference("call_sync", value)

    var calendarRemindersEnabled: Boolean
        get() = settings.getBoolean("calendar_reminders", true)
        set(value) = setPreference("calendar_reminders", value)

    var batteryAlertsEnabled: Boolean
        get() = settings.getBoolean("battery_alerts", false)
        set(value) {
            if (batteryAlertsEnabled == value) return
            settings.edit().putBoolean("battery_alerts", value).apply()
            checkRemoteBattery()
            changed()
        }

    var batteryAlertThreshold: Int
        get() = settings.getInt("battery_alert_threshold", 20).coerceIn(5, 50)
        set(value) {
            val threshold = value.coerceIn(5, 50)
            if (batteryAlertThreshold == threshold) return
            settings.edit().putInt("battery_alert_threshold", threshold).apply()
            checkRemoteBattery()
            changed()
        }

    fun notificationAppEnabled(packageName: String): Boolean =
        packageName !in settings.getStringSet("notification_excluded", emptySet()).orEmpty()

    fun setNotificationAppEnabled(packageName: String, enabled: Boolean) {
        val excluded = settings.getStringSet("notification_excluded", emptySet()).orEmpty().toMutableSet()
        if (enabled) excluded.remove(packageName) else excluded.add(packageName)
        settings.edit().putStringSet("notification_excluded", excluded).apply()
        mirrors.reconcile()
        changed()
    }

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            readBattery(intent)
        }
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
        running = false
        FeatureActionReceiver.handler = null
        PaperClipNotificationListener.connectionChanged = null
    }

    fun onConnected(wifi: Boolean = true) {
        if (!running || connected) return
        connected = true
        wifiAvailable = wifi
        val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val latest = if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(batteryReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            app.registerReceiver(batteryReceiver, filter)
        }
        latest?.let(::readBattery)
        refreshPermissions()
    }

    fun setWifiAvailable(wifi: Boolean) {
        if (!connected || wifiAvailable == wifi) return
        wifiAvailable = wifi
        if (!wifi) {
            requestedMedia = false
            systemNotifications.cancelPeerPrompts(wifiOnly = true)
            resetRemoteMedia()
        }
        refreshPermissions()
    }

    fun onDisconnected() {
        if (!connected) return
        connected = false
        wifiAvailable = false
        app.unregisterReceiver(batteryReceiver)
        lastBattery = null
        ringing.stop()
        mirrors.stop()
        localMedia.stop()
        calls.stop()
        systemNotifications.cancelPeerPrompts()
        remoteBattery = null
        requestedMedia = false
        resetRemoteMedia()
        changed()
    }

    fun refreshPermissions() {
        val listenerReady = wifiAvailable && notificationAccess && PaperClipNotificationListener.current != null
        if (listenerReady && notificationSyncEnabled) mirrors.start(::notificationAppEnabled)
        else mirrors.stop(notifyPeer = wifiAvailable)

        if (listenerReady && mediaSyncEnabled) localMedia.start()
        else localMedia.stop(notifyPeer = wifiAvailable)

        if (wifiAvailable && callSyncEnabled && callAccess) calls.start()
        else calls.stop(notifyPeer = wifiAvailable)

        if (wifiAvailable && mediaSyncEnabled && !requestedMedia) {
            requestedMedia = emit(message("mediaRequest"))
        }
        if (wifiAvailable) {
            emit(message("capabilities")
                .put("notifications", listenerReady && notificationSyncEnabled)
                .put("media", listenerReady && mediaSyncEnabled)
                .put("mediaReceive", mediaSyncEnabled)
                .put("photo", systemNotifications.canRequest && app.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY))
                .put("calls", callSyncEnabled && calls.isObserving)
                .put("dial", systemNotifications.canRequest && calls.isSupported)
                .put("webcam", false))
        }
        checkRemoteBattery()
        changed()
    }

    fun openNotificationAccess() {
        app.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    fun sendClipboard(context: Context = app, explicit: Boolean = true): Boolean {
        if (!wifiAvailable || !clipboardSendEnabled) return false
        if (!explicit && clipboardSendMode != ClipboardSendMode.AUTOMATIC) return false
        return clipboard.sendCurrent(context, explicit, protectSensitiveClipboard, ::emit)
    }

    fun sendText(text: String): Boolean = wifiAvailable && clipboardSendEnabled && text.isNotEmpty() &&
        text.toByteArray(Charsets.UTF_8).size <= CLIPBOARD_TEXT_BYTES &&
        emit(message("clipboard").put("text", text).put("explicit", true))

    fun sendLink(url: String): Boolean = normalizedWebLink(url)?.let {
        emit(message("link").put("url", it.toString()))
    } ?: false

    fun ringPeer(): Boolean = emit(message("ring"))
    fun stopRingPeer(): Boolean = emit(message("stopRing"))

    fun sendMediaCommand(action: String, position: Long? = null, volume: Int? = null): Boolean {
        if (!wifiAvailable || !mediaSyncEnabled || action !in media?.actions.orEmpty()) return false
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
            "battery" -> {
                val level = input.opt("level") as? Int
                if (level != null && level in 0..100 && input.opt("charging") is Boolean) {
                    remoteBattery = Battery(level, input.optBoolean("charging"))
                    checkRemoteBattery()
                    changed()
                }
            }
            "ring" -> if (!ringing.start()) {
                emit(message("ringState").put("active", false))
                fail("The phone could not play its Find sound.")
            }
            "stopRing" -> ringing.stop()
            "link" -> {
                val uri = normalizedWebLink(input.optString("url"))
                if (uri == null) fail("Android can open HTTP and HTTPS links.")
                else if (!systemNotifications.link(uri)) fail("Allow PaperClip alerts on Android to open links.")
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
            "mediaRequest" -> localMedia.replay()
            "mediaState" -> if (mediaSyncEnabled) updateRemoteMedia(input)
            "mediaCommand" -> if (!localMedia.command(input)) fail("The phone media session cannot perform that action.")
            "calendarReminder" -> if (calendarRemindersEnabled) systemNotifications.reminder(input)
            "photoRequest" -> {
                if (!app.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
                    fail("This phone does not expose a camera.")
                } else if (!systemNotifications.photo()) {
                    fail("Allow PaperClip alerts on Android to receive photo requests.")
                }
            }
            "dial" -> {
                val number = input.optString("number")
                if (!calls.isSupported || !number.matches(Regex("\\+?[0-9]{3,18}"))) {
                    fail("Android needs a phone number to open in the dialer.")
                } else if (!systemNotifications.dial(number)) {
                    fail("Allow PaperClip alerts on Android to receive dial requests.")
                }
            }
            "callCommand" -> if (!calls.command(input)) fail("Android could not perform the requested call action.")
            "capabilities", "error" -> Unit
            else -> return false
        }
        return true
    }

    private fun updateRemoteMedia(input: JSONObject) {
        if (!input.optBoolean("available")) {
            resetRemoteMedia()
        } else {
            val actions = input.optJSONArray("actions")
            media = RemoteMedia(
                input.optString("title").take(300),
                input.optString("artist").take(300),
                input.optString("source").take(180),
                input.optBoolean("playing"),
                input.optLong("position", -1).coerceAtLeast(-1),
                input.optLong("duration", -1).coerceAtLeast(-1),
                (0 until (actions?.length() ?: 0).coerceAtMost(12))
                    .mapNotNull { actions?.optString(it)?.takeIf(implementedMediaActions::contains) }.toSet(),
                input.optInt("volume", -1).takeIf { it in 0..100 },
            ).also { remoteMedia.show(it, input.optString("artwork").takeIf { art -> art.isNotEmpty() }) }
        }
        changed()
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

    private fun checkRemoteBattery() {
        val battery = remoteBattery
        if (!batteryAlertsEnabled || battery?.charging == true || (battery?.level ?: 0) > batteryAlertThreshold) {
            alertedLowBattery = false
            systemNotifications.hideBatteryAlert()
        } else if (battery != null && !alertedLowBattery) {
            alertedLowBattery = systemNotifications.batteryAlert(battery.level)
        }
    }

    private fun readBattery(intent: Intent) {
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        if (level < 0 || scale <= 0) return
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
        val battery = Battery(
            (level.toLong() * 100 / scale).toInt().coerceIn(0, 100),
            status == BatteryManager.BATTERY_STATUS_CHARGING ||
                status == BatteryManager.BATTERY_STATUS_FULL && intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0,
        )
        if (battery != lastBattery && emit(message("battery").put("level", battery.level).put("charging", battery.charging))) {
            lastBattery = battery
        }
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
private val fallbackMessages = setOf("battery", "ring", "stopRing", "link", "error")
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
