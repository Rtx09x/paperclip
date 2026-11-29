package dev.paperclip

import android.content.ClipboardManager

/** Observe Android's clipboard only for the lifetime of a focused, opted-in window. */
internal class CompanionClipboard(
    private val activity: MainActivity,
    private val canSend: () -> Boolean,
    private val send: () -> Boolean,
) {
    private val manager by lazy { activity.getSystemService(ClipboardManager::class.java) }
    private val listener = ClipboardManager.OnPrimaryClipChangedListener { forwardCurrent() }
    private var listening = false

    fun reconcile() {
        if (!canSend()) {
            stop()
            return
        }
        if (!listening) {
            manager.addPrimaryClipChangedListener(listener)
            listening = true
        }
        forwardCurrent()
    }

    fun stop() {
        if (!listening) return
        listening = false
        manager.removePrimaryClipChangedListener(listener)
    }

    private fun forwardCurrent() {
        if (!listening || !canSend()) return
        val timestamp = runCatching { manager.primaryClipDescription?.timestamp }.getOrNull() ?: return
        if (timestamp == lastObservedTimestamp) return
        if (send()) lastObservedTimestamp = timestamp
    }

    private companion object {
        // Keep just the operating system's change marker across Activity recreation.
        var lastObservedTimestamp = Long.MIN_VALUE
    }
}
