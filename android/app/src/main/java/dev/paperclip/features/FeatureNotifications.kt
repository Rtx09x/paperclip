package dev.paperclip.features

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import dev.paperclip.MainActivity
import dev.paperclip.R
import org.json.JSONObject

internal class FeatureNotifications(private val context: Context) {
    private val manager get() = context.getSystemService(NotificationManager::class.java)
    val canPost: Boolean get() =
        (Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
            manager.areNotificationsEnabled()
    val canRequest: Boolean get() =
        canPost && manager.getNotificationChannel(REQUESTS)?.importance != NotificationManager.IMPORTANCE_NONE

    fun link(uri: Uri): Boolean {
        val intent = Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
        val open = PendingIntent.getActivity(
            context, LINK_ID, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return post(LINK_ID, make(REQUESTS, "PaperClip requests")
            .setContentTitle("Open link from your Mac")
            .setContentText(uri.host)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }

    fun photo(requestId: String?): Boolean {
        val intent = Intent(context, MainActivity::class.java)
            .setAction(MainActivity.ACTION_TAKE_PHOTO)
            .putExtra(MainActivity.EXTRA_PHOTO_REQUEST_ID, requestId)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(
            context, PHOTO_ID, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return post(PHOTO_ID, make(REQUESTS, "PaperClip requests")
            .setContentTitle("Take a photo for your Mac")
            .setContentText("Tap to open the camera.")
            .setTimeoutAfter(PhonePhotoRequests.LIFETIME_MILLIS)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }

    fun dial(number: String): Boolean {
        val intent = Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", number, null))
        val open = PendingIntent.getActivity(
            context, DIAL_ID, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return post(DIAL_ID, make(REQUESTS, "PaperClip requests")
            .setContentTitle("Dial from your phone")
            .setContentText(number)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }

    fun batteryAlert(level: Int): Boolean = post(BATTERY_ID, make("mac_battery", "Mac battery alerts")
        .setContentTitle("Your Mac battery is low")
        .setContentText("$level% remaining")
        .setOnlyAlertOnce(true)
        .setAutoCancel(true)
        .build())

    fun hideBatteryAlert() = manager.cancel(BATTERY_ID)

    fun reminder(item: JSONObject) {
        val id = item.optString("id").take(180)
        val title = item.optString("title").trim().take(200)
        if (id.isEmpty() || title.isEmpty()) return
        val body = item.optString("body").take(1000)
        post(REMINDER_ID, make(REMINDERS, "Mac calendar reminders")
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .build(), id)
    }

    fun showRing() {
        post(RING_ID, make(FIND, "Find this phone", NotificationManager.IMPORTANCE_LOW)
            .setContentTitle("Your Mac is looking for this phone")
            .setContentIntent(action("stopRing"))
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Stop ringing", action("stopRing")).build())
            .build())
    }

    fun hideRing() = manager.cancel(RING_ID)
    fun hideMedia() = manager.cancel(MEDIA_ID)
    fun cancelPhotoPrompt() = manager.cancel(PHOTO_ID)

    fun cancelPeerPrompts() {
        manager.cancel(DIAL_ID)
        manager.cancel(LINK_ID)
    }

    fun make(channel: String, title: String, importance: Int = NotificationManager.IMPORTANCE_DEFAULT): Notification.Builder {
        manager.createNotificationChannel(NotificationChannel(channel, title, importance))
        return Notification.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_paperclip)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setShowWhen(false)
    }

    fun action(command: String): PendingIntent =
        PendingIntent.getBroadcast(
            context, command.hashCode(),
            Intent(context, FeatureActionReceiver::class.java).setAction(FeatureActionReceiver.ACTION).putExtra("command", command),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    fun post(id: Int, notification: Notification, tag: String? = null): Boolean {
        if (!canPost || manager.getNotificationChannel(notification.channelId)?.importance == NotificationManager.IMPORTANCE_NONE) {
            return false
        }
        return runCatching { manager.notify(tag, id, notification) }.isSuccess
    }

    companion object {
        private const val REQUESTS = "peer_requests"
        private const val FIND = "find_phone"
        private const val REMINDERS = "calendar_reminders"
        private const val LINK_ID = 801
        private const val PHOTO_ID = 802
        private const val RING_ID = 803
        private const val REMINDER_ID = 804
        const val MEDIA_ID = 805
        private const val DIAL_ID = 806
        private const val BATTERY_ID = 807
    }
}

internal class FindPhone(
    private val context: Context,
    private val notifications: FeatureNotifications,
    private val changed: (Boolean) -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val stopRinging = Runnable { stop() }
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null

    fun start(): Boolean {
        stop()
        val sounds = context.getSharedPreferences("phone_sounds", Context.MODE_PRIVATE)
        val uri = sounds.getString("findTone", null)?.let(Uri::parse)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        ringtone = runCatching {
            RingtoneManager.getRingtone(context, uri)?.apply {
                audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
                volume = sounds.getInt("findLevel", 10).coerceIn(0, 10) / 10f
                isLooping = true
                play()
            }
        }.getOrNull()
        @Suppress("DEPRECATION")
        vibrator = context.getSystemService(Vibrator::class.java)?.takeIf { it.hasVibrator() }?.let { device ->
            runCatching {
                device.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 400, 700), 0))
                device
            }.getOrNull()
        }
        if (ringtone == null && vibrator == null) return false
        notifications.showRing()
        handler.postDelayed(stopRinging, RING_TIMEOUT_MS)
        changed(true)
        return true
    }

    fun stop() {
        val wasRinging = ringtone != null || vibrator != null
        handler.removeCallbacks(stopRinging)
        ringtone?.stop()
        ringtone = null
        vibrator?.cancel()
        vibrator = null
        notifications.hideRing()
        if (wasRinging) changed(false)
    }

    private companion object {
        const val RING_TIMEOUT_MS = 45_000L
    }
}
