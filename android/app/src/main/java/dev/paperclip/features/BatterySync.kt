package dev.paperclip.features

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.os.BatteryManager
import android.os.Build
import org.json.JSONObject

internal class BatterySync(
    private val app: Context,
    private val settings: SharedPreferences,
    private val notifications: FeatureNotifications,
    private val emit: (JSONObject) -> Boolean,
    private val changed: () -> Unit,
) {
    data class Reading(val level: Int, val charging: Boolean)

    private var lastSent: Reading? = null
    private var alertedLowBattery = false
    var remote: Reading? = null
        private set

    var alertsEnabled: Boolean
        get() = settings.getBoolean("battery_alerts", false)
        set(value) {
            if (alertsEnabled == value) return
            settings.edit().putBoolean("battery_alerts", value).apply()
            refreshAlert()
            changed()
        }

    var alertThreshold: Int
        get() = settings.getInt("battery_alert_threshold", 20).coerceIn(5, 50)
        set(value) {
            val threshold = value.coerceIn(5, 50)
            if (alertThreshold == threshold) return
            settings.edit().putInt("battery_alert_threshold", threshold).apply()
            refreshAlert()
            changed()
        }

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            readBattery(intent)
        }
    }

    fun start() {
        val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val latest = if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(batteryReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            app.registerReceiver(batteryReceiver, filter)
        }
        latest?.let(::readBattery)
    }

    fun stop() {
        app.unregisterReceiver(batteryReceiver)
        lastSent = null
        remote = null
    }

    fun receive(input: JSONObject) {
        val level = input.opt("level") as? Int
        if (level != null && level in 0..100 && input.opt("charging") is Boolean) {
            remote = Reading(level, input.optBoolean("charging"))
            refreshAlert()
            changed()
        }
    }

    fun refreshAlert() {
        val battery = remote
        if (!alertsEnabled || battery?.charging == true || (battery?.level ?: 0) > alertThreshold) {
            alertedLowBattery = false
            notifications.hideBatteryAlert()
        } else if (battery != null && !alertedLowBattery) {
            alertedLowBattery = notifications.batteryAlert(battery.level)
        }
    }

    private fun readBattery(intent: Intent) {
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        if (level < 0 || scale <= 0) return
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
        val battery = Reading(
            (level.toLong() * 100 / scale).toInt().coerceIn(0, 100),
            status == BatteryManager.BATTERY_STATUS_CHARGING ||
                status == BatteryManager.BATTERY_STATUS_FULL && intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0,
        )
        if (battery != lastSent && emit(message("battery").put("level", battery.level).put("charging", battery.charging))) {
            lastSent = battery
        }
    }
}
