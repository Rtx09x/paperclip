package dev.paperclip

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.widget.Toast
import dev.paperclip.features.normalizedWebLink

/** Android invokes this activity for a selected-text action and leaves the selection unchanged. */
class OpenOnMacActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val deadline = Runnable { complete("Couldn’t reach your Mac.") }
    private var bound = false
    private var selection: String? = null
    private var owner: PaperClipService? = null
    private val checkConnection: () -> Unit = {
        val service = owner
        val link = selection
        if (!isFinishing && link != null && service?.isConnected == true && service.features.sendLink(link)) {
            complete("Opening link on Mac")
        }
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            val service = (binder as? PaperClipService.LocalBinder)?.service
            if (service == null || !service.hasPeer) {
                complete("Couldn’t reach your Mac.")
                return
            }
            owner = service
            service.subscribe(checkConnection)
            if (!isFinishing && !service.isConnected) service.reconnect()
        }

        override fun onServiceDisconnected(name: ComponentName) = complete("Couldn’t reach your Mac.")
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (intent.action != Intent.ACTION_PROCESS_TEXT || intent.type != "text/plain" || callingActivity == null) {
            finish()
            return
        }
        val text = runCatching { intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString() }.getOrNull()
        val link = text?.let(::normalizedWebLink)
        if (link == null) {
            complete("Select a complete HTTP or HTTPS link.")
            return
        }
        selection = link.toString()
        bound = bindService(Intent(this, PaperClipService::class.java), connection, Context.BIND_AUTO_CREATE)
        if (bound) main.postDelayed(deadline, 4_500) else complete("Couldn’t reach your Mac.")
    }

    private fun complete(message: String) {
        if (isFinishing) return
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        finish()
    }

    override fun onDestroy() {
        main.removeCallbacks(deadline)
        owner?.unsubscribe(checkConnection)
        owner = null
        if (bound) unbindService(connection)
        super.onDestroy()
    }
}
