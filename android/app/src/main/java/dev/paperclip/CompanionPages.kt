package dev.paperclip

import android.content.Intent
import android.net.Uri
import android.text.TextUtils
import android.text.format.DateUtils
import android.text.format.Formatter
import android.widget.LinearLayout
import com.google.android.material.progressindicator.LinearProgressIndicator
import dev.paperclip.connection.ConnectionStatus
import dev.paperclip.connection.PeerPresence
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
    val canUseMac = owner.isConnected && state.presence != PeerPresence.SLEEPING
    val battery = owner.features.battery.remote.takeIf { canUseMac }
    target.addView(ui.panel(10, 17).apply {
        addView(ui.row(14).apply {
            addView(ui.column(5).apply {
                addView(ui.title(state.peerName ?: "Paired Mac").apply {
                    textSize = 21f
                    maxLines = 2
                    ellipsize = TextUtils.TruncateAt.END
                })
                addView(ui.row(6).apply {
                    val icon = when {
                        canUseMac && owner.isOnWiFi -> CompanionIcon.WIFI
                        canUseMac -> CompanionIcon.BLUETOOTH
                        else -> null
                    }
                    if (icon != null && !state.checking) {
                        addView(ui.icon(icon, ui.muted), LinearLayout.LayoutParams(ui.dp(15), ui.dp(15)))
                    }
                    addView(ui.note(owner.displayStatus()))
                })
            }, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            battery?.let { power ->
                addView(ui.row(5).apply {
                    contentDescription = if (power.charging) "Mac battery ${power.level}%, charging" else "Mac battery ${power.level}%"
                    isFocusable = true
                    val level = ui.text("${power.level}%", 14f, ui.muted, true).apply {
                        importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    }
                    addView(level)
                    val glyph = if (power.charging) CompanionIcon.BATTERY_CHARGING else CompanionIcon.BATTERY
                    addView(ui.icon(glyph, if (power.charging) ui.accent else ui.muted),
                        LinearLayout.LayoutParams(ui.dp(24), ui.dp(24)))
                })
            }
        })
        if (canUseMac && !owner.isOnWiFi) addView(ui.note("Files wait for Wi-Fi."))
        if (!canUseMac) {
            state.lastSeenAtMillis?.let {
                val seen = DateUtils.getRelativeTimeSpanString(it, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS)
                addView(ui.note("Last seen $seen"))
            }
            val recovery = when {
                state.presence == PeerPresence.SLEEPING -> "PaperClip reconnects when your Mac wakes."
                state.status == ConnectionStatus.CONNECTING -> "Looking for your Mac."
                else -> state.detail ?: "Open PaperClip on your Mac and check that both devices are on the same Wi-Fi."
            }
            addView(ui.note(recovery))
            if (state.status != ConnectionStatus.CONNECTING && !state.checking) {
                addView(ui.action("Reconnect") { owner.reconnect(manual = true) })
            }
        }
    })

    val missingPermissions = missingCompanionPermissions(owner)
    if (missingPermissions.isNotEmpty()) {
        target.addView(ui.panel(padding = 9).apply {
            addView(ui.listItem("Finish setup", missingPermissions.joinToString { it.label },
                CompanionIcon.SETTINGS) { showSettings(SettingsPane.PERMISSIONS) })
        })
    }

    target.addView(ui.column(7).apply {
        addView(ui.section("Quick actions"))
        addView(ui.action("Send files", filled = true, icon = CompanionIcon.FILES, click = ::openFilePicker))
        addView(ui.panel(padding = 9).apply {
            if (owner.features.clipboardSendEnabled) {
                addView(ui.listItem("Send clipboard", glyph = CompanionIcon.CLIPBOARD, enabled = canUseMac) {
                    if (owner.features.sendClipboard(this@renderDevice)) message("Sent clipboard to Mac")
                    else message("Clipboard is empty, protected, or unavailable.")
                })
                addView(ui.line())
            }
            addView(ui.listItem("Open a link on Mac", glyph = CompanionIcon.LINK,
                enabled = canUseMac, click = ::showSendLinkDialog))
            addView(ui.line())
            val ringing = owner.features.macRinging
            addView(ui.action(if (ringing) "Stop ringing" else "Ring Mac",
                filled = ringing, enabled = canUseMac, icon = CompanionIcon.RING) {
                if (!owner.features.setMacRingRequested(!ringing)) message("Couldn’t reach your Mac.")
            })
        })
    })

    val players = listOfNotNull(
        owner.features.phonePlayback?.let { true to it },
        owner.features.media?.takeIf { canUseMac }?.let { false to it }
    ).sortedByDescending { (_, media) -> media.playing }
    for ((onPhone, media) in players) {
        fun command(action: String) = if (onPhone) owner.features.controlPhone(action) else owner.features.sendMediaCommand(action)
        target.addView(ui.panel(8).apply {
            addView(ui.row(12).apply {
                val artwork = if (onPhone) null else owner.features.macArtwork
                val cover = if (artwork != null) {
                    android.widget.ImageView(this@renderDevice).apply {
                        setImageBitmap(artwork)
                        scaleType = android.widget.ImageView.ScaleType.CENTER_CROP
                        background = android.graphics.drawable.GradientDrawable().apply {
                            cornerRadius = ui.dp(12).toFloat()
                            setColor(ui.divider)
                        }
                        clipToOutline = true
                    }
                } else ui.badge(CompanionIcon.MUSIC)
                addView(cover, LinearLayout.LayoutParams(ui.dp(52), ui.dp(52)))
                addView(ui.column(2).apply {
                    addView(ui.label(media.title.ifBlank { media.source }).apply {
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.END
                    })
                    addView(ui.note(media.artist.ifBlank { media.source }).apply {
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.END
                    })
                }, LinearLayout.LayoutParams(0, -2, 1f))
                addView(ui.icon(if (onPhone) CompanionIcon.PHONE else CompanionIcon.MAC).apply {
                    contentDescription = if (onPhone) "Playing on this phone" else "Playing on Mac"
                    tooltipText = contentDescription
                }, LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)))
            })
            if (media.duration > 0) {
                val elapsed = ui.note("")
                val duration = ui.note(mediaTime(media.duration))
                val progress = LinearProgressIndicator(this@renderDevice).apply {
                    max = 1000
                    isIndeterminate = false
                    importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }
                val tick = object : Runnable {
                    override fun run() {
                        val position = media.currentPosition()
                        elapsed.text = mediaTime(position)
                        progress.progress = (position.toDouble() / media.duration * progress.max).toInt()
                        if (elapsed.isAttachedToWindow && media.playing && position < media.duration) {
                            elapsed.postDelayed(this, 1000L - position % 1000L)
                        }
                    }
                }
                elapsed.addOnAttachStateChangeListener(object : android.view.View.OnAttachStateChangeListener {
                    override fun onViewAttachedToWindow(view: android.view.View) = tick.run()
                    override fun onViewDetachedFromWindow(view: android.view.View) { view.removeCallbacks(tick) }
                })
                tick.run()
                addView(ui.row(8).apply {
                    addView(elapsed)
                    addView(progress, LinearLayout.LayoutParams(0, -2, 1f))
                    addView(duration)
                })
            }
            val playback = if (media.playing) "pause" else "play"
            addView(ui.row(10).apply {
                gravity = android.view.Gravity.CENTER
                if ("previous" in media.actions) {
                    addView(ui.iconButton(CompanionIcon.PREVIOUS, "Previous track") { command("previous") })
                }
                if (playback in media.actions) {
                    val icon = if (media.playing) CompanionIcon.PAUSE else CompanionIcon.PLAY
                    addView(ui.iconButton(icon, if (media.playing) "Pause" else "Play", emphasized = true) {
                        command(playback)
                    })
                }
                if ("next" in media.actions) {
                    addView(ui.iconButton(CompanionIcon.NEXT, "Next track") { command("next") })
                }
            })
        })
    }
}

private fun MainActivity.renderSetup(target: LinearLayout, owner: PaperClipService) {
    val pairing = owner.state.status == ConnectionStatus.PAIRING
    target.addView(ui.hero(14).apply {
        addView(ui.badge(CompanionIcon.MAC))
        addView(ui.title(if (pairing) "Pairing with your Mac…" else "Pair your Mac"))
        addView(ui.note(if (pairing) "Keep PaperClip open on your Mac." else
            "On your Mac, open Phone in PaperClip Settings. Connect both devices to the same Wi-Fi, then scan the QR code. For direct-link setup, also turn on Bluetooth and Location on your phone and Bluetooth fallback in Mac Phone settings."))
        owner.state.detail?.let { addView(ui.text(it, 14f, ui.danger)) }
        if (pairing) {
            addView(LinearProgressIndicator(this@renderSetup).apply {
                isIndeterminate = true
                contentDescription = "Pairing in progress"
            })
        } else {
            addView(ui.action("Scan pairing QR", true, icon = CompanionIcon.QR, click = ::scanPairingCode))
            addView(ui.action("Enter pairing address", click = ::showPairingAddressDialog))
        }
    })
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
    if (finished.isNotEmpty()) {
        target.addView(transferList("History", owner, finished))
        target.addView(ui.action("Clear history") {
            owner.transfers.clearHistory(finished.map { it.id }.toSet())
        })
    }
}

private fun MainActivity.transferList(title: String, owner: PaperClipService, entries: List<TransferEntry>) =
    ui.column().apply {
        addView(ui.section(title))
        addView(ui.panel(8, 10).apply {
            entries.forEachIndexed { index, entry ->
                if (index > 0) addView(ui.line())
                addView(transferRow(owner, entry))
            }
        })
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
        val bar = LinearProgressIndicator(this@transferRow).apply {
            max = 100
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
