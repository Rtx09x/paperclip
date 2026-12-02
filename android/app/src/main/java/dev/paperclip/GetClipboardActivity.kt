package dev.paperclip

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.IBinder
import android.widget.TextView
import android.widget.Toast

/** Briefly takes Android focus for an explicit request from the paired Mac. */
class GetClipboardActivity : Activity() {
    private var owner: PaperClipService? = null
    private var bound = false
    private var sent = false
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            owner = (binder as? PaperClipService.LocalBinder)?.service
            if (owner == null) finish() else sendWhenFocused()
        }
        override fun onServiceDisconnected(name: ComponentName) = finish()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val message = TextView(this).apply {
            text = "Sending clipboard to Mac…"
            setTextColor(android.graphics.Color.WHITE)
            setBackgroundColor(0xff202124.toInt())
            gravity = android.view.Gravity.CENTER
            setPadding(32, 24, 32, 24)
        }
        val content = android.widget.FrameLayout(this).apply {
            addView(message, android.widget.FrameLayout.LayoutParams(-2, -2, android.view.Gravity.CENTER))
        }
        setContentView(content)
        content.postDelayed({ if (!isFinishing) finish() }, 2500)
        bound = bindService(Intent(this, PaperClipService::class.java), connection, Context.BIND_AUTO_CREATE)
        if (!bound) finish()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) sendWhenFocused()
    }

    private fun sendWhenFocused() {
        val service = owner ?: return
        if (sent || isFinishing || !hasWindowFocus()) return
        sent = true
        val sentClipboard = service.features.sendRequestedClipboard(this, intent.getStringExtra("requestId"))
        if (!sentClipboard) {
            service.features.reportClipboardUnavailable()
            Toast.makeText(this, "No clipboard item could be sent.", Toast.LENGTH_SHORT).show()
        }
        finish()
    }

    override fun onDestroy() {
        if (bound) unbindService(connection)
        super.onDestroy()
    }
}
