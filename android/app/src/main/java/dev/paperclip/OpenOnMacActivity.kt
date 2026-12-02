package dev.paperclip

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.widget.Toast
import java.util.concurrent.Executors

/** Sends a selected link or shared image without opening the companion screens. */
class OpenOnMacActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val deadline = Runnable { complete("Couldn’t reach your Mac.") }
    private var bound = false
    private var selection: String? = null
    private var sharedImage: Uri? = null
    private var preparing = false
    private var owner: PaperClipService? = null
    private val checkConnection: () -> Unit = ::sendWhenReady

    private fun sendWhenReady() {
        val service = owner ?: return
        if (isFinishing || isDestroyed) return
        val image = sharedImage
        if (image == null) {
            val link = selection ?: return
            if (service.isConnected && service.features.sendLink(link)) complete("Opening link on Mac")
            return
        }
        if (!service.features.clipboardSendEnabled) {
            complete("Turn on clipboard sending in PaperClip settings.")
            return
        }
        if (!service.isConnected || preparing) return
        preparing = true
        val worker = Executors.newSingleThreadExecutor()
        worker.execute {
            val payload = service.features.prepareSharedImage(image)
            main.post {
                if (isFinishing || isDestroyed) return@post
                complete(when {
                    payload == null -> "Couldn’t read the shared image."
                    service.features.sendSharedImage(payload) -> "Image sent to Mac clipboard"
                    else -> "Couldn’t send the image to your Mac."
                })
            }
        }
        worker.shutdown()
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
        when {
            intent.action == Intent.ACTION_SEND && intent.type?.startsWith("image/") == true -> {
                sharedImage = sharedImageUri()
                if (sharedImage == null) {
                    complete("Share a single image to copy it to your Mac.")
                    return
                }
            }
            intent.action == Intent.ACTION_PROCESS_TEXT && intent.type == "text/plain" && callingActivity != null -> {
                val text = runCatching { intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString() }.getOrNull()
                selection = text?.let(::selectedWebLink)?.toString()
                if (selection == null) {
                    complete("Select a web address, such as example.com.")
                    return
                }
            }
            else -> {
                finish()
                return
            }
        }
        bound = bindService(Intent(this, PaperClipService::class.java), connection, Context.BIND_AUTO_CREATE)
        if (bound) main.postDelayed(deadline, 4_500) else complete("Couldn’t reach your Mac.")
    }

    @Suppress("DEPRECATION")
    private fun sharedImageUri(): Uri? = runCatching {
        val stream = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        val clip = intent.clipData
        (stream ?: clip?.takeIf { it.itemCount == 1 }?.getItemAt(0)?.uri)?.takeIf { it.scheme == "content" }
    }.getOrNull()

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
