package dev.paperclip.connection

import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import java.util.concurrent.Executor
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** Monitors radio readiness and owns a single Bluetooth dial attempt on the connection controller. */
internal class BluetoothFallback(
    private val app: Context,
    private val controller: ScheduledExecutorService,
    private val io: Executor,
    private val submit: (() -> Unit) -> Boolean,
    private val onAvailabilityChanged: () -> Unit,
    private val onDialFinished: (OpenLink?) -> Unit,
) {
    private val preferences = app.getSharedPreferences("connection", Context.MODE_PRIVATE)
    var enabled: Boolean
        get() = preferences.getBoolean(BLUETOOTH_FALLBACK, false)
        set(value) { preferences.edit().putBoolean(BLUETOOTH_FALLBACK, value).apply() }

    val available: Boolean get() = enabled && BleDialer.available(app)
    val dialing: Boolean get() = dialer != null

    private var monitoring = false
    private var dialer: BleDialer? = null
    private var timeout: ScheduledFuture<*>? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == BluetoothAdapter.ACTION_STATE_CHANGED) onAvailabilityChanged()
        }
    }

    fun updateMonitoring(running: Boolean) {
        val shouldMonitor = running && enabled
        if (shouldMonitor == monitoring) return
        if (!shouldMonitor) {
            runCatching { app.unregisterReceiver(receiver) }
            monitoring = false
            return
        }
        monitoring = runCatching {
            val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
            if (Build.VERSION.SDK_INT >= 33) {
                app.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                app.registerReceiver(receiver, filter)
            }
        }.isSuccess
    }

    fun dial(secret: ByteArray, localName: String) {
        val attempt = BleDialer(app, secret, localName)
        dialer = attempt
        timeout = controller.schedule({ finish(attempt, null) }, 25, TimeUnit.SECONDS)
        io.execute {
            val link = runCatching { attempt.connect() }.getOrNull()
            if (!submit { finish(attempt, link) }) link?.close()
        }
    }

    private fun finish(attempt: BleDialer, link: OpenLink?) {
        if (dialer !== attempt) {
            link?.close()
            return
        }
        stopDial()
        onDialFinished(link)
    }

    fun stopDial() {
        timeout?.cancel(false)
        timeout = null
        dialer?.close()
        dialer = null
    }

    private companion object {
        const val BLUETOOTH_FALLBACK = "bluetooth-fallback"
    }
}
