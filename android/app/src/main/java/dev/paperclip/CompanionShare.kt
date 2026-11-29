package dev.paperclip

import android.net.Uri
import android.text.TextUtils
import android.widget.LinearLayout
import dev.paperclip.features.AndroidFeatures.ClipboardSendMode

internal data class SharedContent(val uris: List<Uri>, val text: String?)

internal fun MainActivity.drawShare(target: LinearLayout, content: SharedContent) {
    val owner = service
    val files = content.uris.size
    val webLink = content.text?.trim()?.takeIf {
        val uri = Uri.parse(it)
        (uri.scheme.equals("http", true) || uri.scheme.equals("https", true)) && !uri.host.isNullOrBlank()
    }
    target.addView(ui.hero(12).apply {
        addView(ui.badge(when {
            files > 0 -> CompanionIcon.FILES
            webLink != null -> CompanionIcon.LINK
            else -> CompanionIcon.CLIPBOARD
        }))
        val subject = when {
            files == 1 -> "1 file"
            files > 1 -> "$files files"
            webLink != null -> "Link"
            else -> "Shared text"
        }
        addView(ui.title(subject))
        content.text?.let { text ->
            addView(ui.note(text.take(280)).apply {
                maxLines = 4
                ellipsize = TextUtils.TruncateAt.END
            })
        }
        if (owner?.hasPeer == true) {
            addView(ui.note("${owner.state.peerName ?: "Paired Mac"} · ${owner.displayStatus()}"))
        } else if (owner == null) {
            addView(ui.note("Checking connection…"))
        }
    })

    if (owner?.hasPeer == false) {
        target.addView(ui.note("Pair your Mac to send from Android Share."))
        target.addView(ui.action("Pair your Mac", true) { show(MainActivity.Page.DEVICE) })
        return
    }
    if (owner?.isConnected == true && !owner.isOnWiFi) {
        target.addView(ui.note("Files and clipboard wait for Wi-Fi."))
    }
    if (files > 0) {
        target.addView(ui.action(if (files == 1) "Send file" else "Send files", true, owner?.hasPeer == true) {
            PaperClipService.queueFiles(this, content.uris)
            show(MainActivity.Page.TRANSFERS)
        })
    }
    if (webLink != null) {
        target.addView(ui.action("Open link on Mac", files == 0, owner?.isConnected == true) {
            shareText(owner?.features?.sendLink(webLink) == true)
        })
    }
    content.text?.let { text ->
        target.addView(ui.action("Copy to Mac clipboard", files == 0 && webLink == null,
            owner?.isOnWiFi == true && owner.features.clipboardSendEnabled) {
            shareText(owner?.features?.sendText(text) == true)
        })
    }
}

internal fun MainActivity.drawEntryAction(target: LinearLayout, photo: Boolean) {
    val owner = service
    target.addView(ui.hero(12).apply {
        addView(ui.badge(if (photo) CompanionIcon.PHONE else CompanionIcon.CLIPBOARD))
        addView(ui.title(if (photo) "Take a photo" else "Send clipboard"))
        val description = when {
            photo -> "Capture a photo to share with your Mac."
            owner?.features?.clipboardSendMode == ClipboardSendMode.AUTOMATIC -> AUTOMATIC_CLIPBOARD_SCOPE
            owner?.features?.clipboardSendMode == ClipboardSendMode.OFF -> "Clipboard sending is off. You can change it in Settings."
            else -> "Send the current clipboard item to your Mac."
        }
        addView(ui.note(description))
        if (owner?.isConnected == true && !owner.isOnWiFi) addView(ui.note("This action uses Wi-Fi."))
    })
    if (photo || owner?.features?.clipboardSendMode == ClipboardSendMode.MANUAL) {
        target.addView(ui.action(if (photo) "Open camera" else "Send clipboard", true, owner?.isOnWiFi == true) {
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
