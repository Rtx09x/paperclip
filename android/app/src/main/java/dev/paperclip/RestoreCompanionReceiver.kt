package dev.paperclip

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import dev.paperclip.connection.TrustedPeerStore

class RestoreCompanionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (action != Intent.ACTION_BOOT_COMPLETED && action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        if (TrustedPeerStore(context.applicationContext).read() == null) return
        try {
            PaperClipService.keepConnected(context)
        } catch (error: IllegalStateException) {
            Log.i("PaperClip", "Android deferred reconnect until the next device interaction", error)
        } catch (error: SecurityException) {
            Log.i("PaperClip", "Android did not grant background device access", error)
        }
    }
}
