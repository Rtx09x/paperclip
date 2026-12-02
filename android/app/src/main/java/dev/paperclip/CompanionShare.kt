package dev.paperclip

import dev.paperclip.features.normalizedWebLink
import android.net.Uri
import android.text.TextUtils
import android.widget.LinearLayout
import dev.paperclip.connection.PeerPresence
import dev.paperclip.features.AndroidFeatures.ClipboardSendMode

internal data class SharedContent(
    val uris: List<Uri>,
    val text: String?,
    val photoRequestId: String? = null,
    val fromShareMenu: Boolean = false,
)

internal fun MainActivity.drawShare(target: LinearLayout, content: SharedContent) {
    val owner = service
    val connected = owner?.isConnected == true && owner.state.presence != PeerPresence.SLEEPING
    val onWiFi = connected && owner?.isOnWiFi == true
    val files = content.uris.size
    val webLink = content.text?.let(::selectedWebLink)?.toString()
    val glyph = when {
        files > 0 -> CompanionIcon.FILES
        webLink != null -> CompanionIcon.LINK
        else -> CompanionIcon.CLIPBOARD
    }
    val subject = when {
        files == 1 -> "1 file"
        files > 1 -> "$files files"
        webLink != null -> "Link"
        else -> "Text"
    }
    target.addView(ui.panel(10, 13).apply {
        addView(ui.listItem(subject, glyph = glyph))
        val preview = webLink ?: content.text
        preview?.let {
            addView(ui.note(it.take(280)).apply {
                maxLines = 4
                ellipsize = TextUtils.TruncateAt.END
                setPaddingRelative(ui.dp(8), 0, ui.dp(8), ui.dp(5))
            })
        }
    })
    if (owner?.hasPeer == false) {
        target.addView(ui.panel(8).apply {
            addView(ui.note("Pair your Mac to use Android Share."))
            addView(ui.action("Pair your Mac", true) { show(MainActivity.Page.DEVICE) })
        })
        return
    }
    target.addView(ui.column(3).apply {
        addView(ui.section("Destination"))
        addView(ui.panel(padding = 9).apply {
            val mac = owner?.state?.peerName ?: "Paired Mac"
            addView(ui.listItem(mac, owner?.displayStatus() ?: "Checking connection…", CompanionIcon.MAC))
        })
    })
    if (connected && !onWiFi && files > 0) target.addView(ui.note("Files wait for Wi-Fi."))
    target.addView(ui.column(5).apply {
        if (files > 0) {
            val label = when {
                !onWiFi -> "Queue file transfer"
                files == 1 -> "Send file"
                else -> "Send files"
            }
            addView(ui.action(label, true, owner?.hasPeer == true) {
                PaperClipService.queueFiles(this@drawShare, content.uris, content.photoRequestId)
                show(MainActivity.Page.TRANSFERS)
            })
        }
        if (webLink != null) {
            addView(ui.action("Open link on Mac", files == 0, connected) {
                shareText(owner?.features?.sendLink(webLink) == true)
            })
        }
        content.text?.let { text ->
            addView(ui.action("Copy to Mac clipboard", files == 0 && webLink == null,
                connected && owner?.features?.clipboardSendEnabled == true) {
                shareText(owner?.features?.sendText(text) == true)
            })
        }
    })
}

internal fun MainActivity.drawEntryAction(target: LinearLayout, photo: Boolean) {
    val owner = service
    val canSend = owner?.isConnected == true && owner.state.presence != PeerPresence.SLEEPING
    val mode = owner?.features?.clipboardSendMode
    val description = when {
        photo -> "Take a photo to send to your Mac."
        mode == ClipboardSendMode.AUTOMATIC -> AUTOMATIC_CLIPBOARD_SCOPE
        mode == ClipboardSendMode.OFF -> "Clipboard sending is off. You can change it in Settings."
        else -> "Send the current clipboard item to your Mac."
    }
    target.addView(ui.panel(10).apply {
        val glyph = if (photo) CompanionIcon.CAMERA else CompanionIcon.CLIPBOARD
        val name = owner?.state?.peerName ?: "Paired Mac"
        addView(ui.listItem(name, owner?.displayStatus() ?: "Checking connection…", glyph))
        addView(ui.note(description))
    })
    if (photo || mode != null && mode != ClipboardSendMode.OFF) {
        target.addView(ui.action(if (photo) "Open camera" else "Send clipboard", true, canSend) {
            if (photo) capturePhoto() else shareText(owner?.features?.sendClipboard(this) == true)
        })
    }
}

private fun MainActivity.shareText(sent: Boolean) {
    if (sent) {
        message("Sent to Mac")
        show(MainActivity.Page.DEVICE)
    } else {
        message("Couldn’t send. Check your connection and try again.")
    }
}

internal fun selectedWebLink(text: String): Uri? {
    val selectionText = text.trim()
    return normalizedWebLink(selectionText) ?: selectionText.takeIf {
            it.length in 1..8000 && !it.contains("://") &&
                android.util.Patterns.WEB_URL.matcher(it).matches() &&
                it.substringBefore('/').substringBefore('?').substringBefore('#').contains('.')
        }?.let { normalizedWebLink("https://$it") }
}
