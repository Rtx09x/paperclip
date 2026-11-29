package dev.paperclip

import android.app.AlertDialog
import android.content.Intent
import android.content.res.ColorStateList
import android.net.Uri
import android.text.TextUtils
import android.text.format.DateUtils
import android.text.format.Formatter
import android.widget.LinearLayout
import android.widget.ProgressBar
import dev.paperclip.connection.ConnectionStatus
import dev.paperclip.connection.PeerPresence
import dev.paperclip.features.AndroidFeatures.ClipboardSendMode
import dev.paperclip.features.transfer.TransferDirection
import dev.paperclip.features.transfer.TransferEntry
import dev.paperclip.features.transfer.TransferStatus

internal fun MainActivity.renderDevice(target: LinearLayout) {
    val owner = service
    if (owner == null) {
        target.addView(ui.hero().apply {
            addView(ui.badge(CompanionIcon.MAC))
            addView(ui.title("Connecting…"))
        })
        return
    }
    if (!owner.hasPeer) {
        renderSetup(target, owner)
        return
    }
    val state = owner.state
    val battery = owner.features.remoteBattery.takeIf { owner.isConnected }
    target.addView(ui.hero(11).apply {
        val top = ui.row(10).apply {
            addView(ui.badge(CompanionIcon.MAC))
            addView(ui.space(1), LinearLayout.LayoutParams(0, 1, 1f))
            if (battery != null) {
                addView(ui.icon(CompanionIcon.BATTERY, ui.muted), LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)))
                addView(ui.note("${battery.level}%${if (battery.charging) " · Charging" else ""}"))
            }
        }
        addView(top)
        addView(ui.space(2))
        addView(ui.title(state.peerName ?: "Paired Mac").apply {
            maxLines = 3
            ellipsize = TextUtils.TruncateAt.END
        })
        val status = when {
            state.presence == PeerPresence.SLEEPING -> "Mac is sleeping"
            owner.isOnWiFi -> "Connected over Wi-Fi"
            owner.isConnected -> "Connected over Bluetooth"
            state.status == ConnectionStatus.CONNECTING -> "Reconnecting…"
            else -> "Ready to reconnect"
        }
        addView(ui.row(8).apply {
            addView(android.view.View(this@renderDevice).apply {
                background = ui.shape(if (owner.isConnected) ui.accent else ui.muted, 4)
                importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, LinearLayout.LayoutParams(ui.dp(7), ui.dp(7)))
            addView(ui.text(status, 14f, if (owner.isConnected) ui.accent else ui.muted, true))
        })
        if (owner.isConnected && !owner.isOnWiFi) addView(ui.note("Files and clipboard wait for Wi-Fi."))
        if (!owner.isConnected) {
            state.lastSeenAtMillis?.let {
                addView(ui.note("Last seen ${DateUtils.getRelativeTimeSpanString(it, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS)}"))
            }
            state.detail?.let { addView(ui.note(it)) }
            if (state.status != ConnectionStatus.CONNECTING) {
                addView(ui.action("Reconnect") { owner.reconnect(manual = true) })
            }
        }
    })

    target.addView(ui.action("Send files", filled = true, icon = CompanionIcon.FILES, click = ::openFilePicker))

    target.addView(ui.column().apply {
        if (owner.features.clipboardSendMode == ClipboardSendMode.MANUAL) {
            addView(ui.listItem("Send clipboard", glyph = CompanionIcon.CLIPBOARD, enabled = owner.isOnWiFi) {
                if (owner.features.sendClipboard(this@renderDevice)) message("Sent clipboard to Mac")
                else message("Clipboard is empty, protected, or unavailable.")
            })
            addView(ui.line())
        }
        addView(ui.listItem("Open a link on Mac", glyph = CompanionIcon.LINK,
            enabled = owner.isConnected, click = ::showSendLinkDialog))
        addView(ui.line())
        addView(ui.listItem("Find Mac", glyph = CompanionIcon.RING, enabled = owner.isConnected) {
            AlertDialog.Builder(this@renderDevice)
                .setTitle("Find Mac")
                .setItems(arrayOf("Ring Mac", "Stop ringing")) { _, selected ->
                    if (selected == 0) {
                        if (owner.features.ringPeer()) message("Ring sent to Mac")
                    } else {
                        owner.features.stopRingPeer()
                    }
                }
                .setNegativeButton("Cancel", null)
                .show()
        })
    })

    owner.features.media?.let { media ->
        target.addView(ui.column(8).apply {
            addView(ui.line())
            addView(ui.section("Playing on Mac"))
            addView(ui.label(media.title.ifBlank { media.source }))
            if (media.artist.isNotBlank()) addView(ui.note(media.artist))
            if (media.duration > 0) addView(ui.note("${mediaTime(media.position)} / ${mediaTime(media.duration)}"))
            val buttons = buildList {
                if ("previous" in media.actions) add(ui.action("Previous") { owner.features.sendMediaCommand("previous") })
                val playback = if (media.playing) "pause" else "play"
                if (playback in media.actions) {
                    add(ui.action(if (media.playing) "Pause" else "Play") { owner.features.sendMediaCommand(playback) })
                }
                if ("next" in media.actions) add(ui.action("Next") { owner.features.sendMediaCommand("next") })
            }
            if (buttons.isNotEmpty()) addView(ui.weightedRow(*buttons.toTypedArray()))
        })
    }
}

private fun MainActivity.renderSetup(target: LinearLayout, owner: PaperClipService) {
    val pairing = owner.state.status == ConnectionStatus.PAIRING
    target.addView(ui.hero(16).apply {
        addView(ui.badge(CompanionIcon.MAC))
        addView(ui.title(if (pairing) "Pairing with your Mac…" else "Pair your Mac"))
        addView(ui.note(if (pairing) "Keep PaperClip open on your Mac." else
            "Open PaperClip on your Mac and show its pairing QR. Keep both devices on the same Wi-Fi network."))
        owner.state.detail?.let { addView(ui.text(it, 14f, ui.danger)) }
    })
    target.addView(ui.action("Scan pairing QR", true, !pairing, CompanionIcon.QR, ::scanPairingCode))
    target.addView(ui.action("Enter pairing address", enabled = !pairing, click = ::showPairingAddressDialog))
}

internal fun MainActivity.renderTransfers(target: LinearLayout) {
    val owner = service
    if (owner == null) {
        target.addView(ui.note("Loading transfers…"))
        return
    }
    val entries = owner.transfers.entries
    if (entries.isEmpty()) {
        target.addView(ui.hero(13).apply {
            addView(ui.badge(CompanionIcon.TRANSFERS))
            addView(ui.title("No transfers yet"))
            addView(ui.note(if (owner.hasPeer) "Files you send and receive will appear here." else "Pair your Mac to start sending and receiving files."))
        })
        if (!owner.hasPeer) target.addView(ui.action("Pair your Mac") { show(MainActivity.Page.DEVICE) })
        return
    }
    val history = setOf(TransferStatus.COMPLETED, TransferStatus.REJECTED, TransferStatus.CANCELED, TransferStatus.FAILED)
    val (finished, active) = entries.partition { it.status in history }
    if (active.isNotEmpty()) target.addView(transferList("In progress", owner, active))
    if (finished.isNotEmpty()) target.addView(transferList("History", owner, finished))
}

private fun MainActivity.transferList(title: String, owner: PaperClipService, entries: List<TransferEntry>) =
    ui.column().apply {
        addView(ui.section(title))
        entries.forEachIndexed { index, entry ->
            if (index > 0) addView(ui.line())
            addView(transferRow(owner, entry))
        }
    }

private fun MainActivity.transferRow(owner: PaperClipService, entry: TransferEntry) = ui.column(3).apply {
    val direction = if (entry.direction == TransferDirection.INCOMING) "From Mac" else "To Mac"
    val status = when (entry.status) {
        TransferStatus.PREPARING -> "Preparing"
        TransferStatus.QUEUED -> "Queued"
        TransferStatus.AWAITING_ACCEPTANCE -> if (entry.direction == TransferDirection.INCOMING) "Ready to accept" else "Waiting for acceptance"
        TransferStatus.TRANSFERRING -> "Transferring"
        TransferStatus.PAUSED -> "Paused"
        TransferStatus.COMPLETED -> "Completed"
        TransferStatus.REJECTED -> "Declined"
        TransferStatus.CANCELED -> "Canceled"
        TransferStatus.FAILED -> "Failed"
    }
    val size = if (entry.size >= 0L) " · ${Formatter.formatShortFileSize(this@transferRow, entry.size)}" else ""
    val metadata = "$direction · $status$size"
    val open = entry.uri?.takeIf { entry.status == TransferStatus.COMPLETED }?.let { uri ->
        { openReceivedFile(uri) }
    }
    addView(ui.listItem(entry.name, metadata, CompanionIcon.NOTE, click = open))
    entry.error?.let { addView(ui.text(it, 14f, ui.danger)) }
    if (entry.status == TransferStatus.TRANSFERRING || entry.status == TransferStatus.PAUSED) {
        val bar = ProgressBar(this@transferRow, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            progressTintList = ColorStateList.valueOf(ui.accent)
            progressBackgroundTintList = ColorStateList.valueOf(ui.divider)
        }
        val bytes = ui.note("")
        addView(bar)
        addView(bytes)
        observeProgress(entry) { update ->
            bar.progress = if (update.size > 0) ((update.bytes.toDouble() / update.size) * 100).toInt().coerceIn(0, 100) else 0
            bar.contentDescription = "${bar.progress}% transferred"
            bytes.text = getString(R.string.bytes_transferred, Formatter.formatShortFileSize(this@transferRow, update.bytes))
        }
    }
    val files = owner.transfers
    val id = entry.id
    val cancel = { ui.action("Cancel transfer") { files.cancel(id) } }
    when (entry.status) {
        TransferStatus.AWAITING_ACCEPTANCE -> {
            if (entry.direction == TransferDirection.INCOMING) {
                addView(ui.weightedRow(
                    ui.action("Accept", true, owner.hasPeer) { files.accept(id) },
                    ui.action("Decline") { files.reject(id) },
                ))
            } else addView(cancel())
        }
        TransferStatus.QUEUED, TransferStatus.PREPARING -> addView(cancel())
        TransferStatus.TRANSFERRING -> addView(ui.weightedRow(
            ui.action("Pause") { files.pause(id) }, cancel(),
        ))
        TransferStatus.PAUSED -> addView(ui.weightedRow(
            ui.action("Resume", true, owner.hasPeer) { files.resume(id) }, cancel(),
        ))
        TransferStatus.COMPLETED, TransferStatus.REJECTED, TransferStatus.CANCELED, TransferStatus.FAILED -> Unit
    }
}

private fun MainActivity.openReceivedFile(uri: Uri) {
    val type = try {
        contentResolver.getType(uri) ?: "application/octet-stream"
    } catch (_: SecurityException) {
        message("PaperClip no longer has access to this file.")
        return
    }
    val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, type)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    startExternal(intent, error = "No app can open this file.")
}

private fun mediaTime(millis: Long): String {
    val seconds = millis.coerceAtLeast(0) / 1000
    return "%d:%02d".format(seconds / 60, seconds % 60)
}
