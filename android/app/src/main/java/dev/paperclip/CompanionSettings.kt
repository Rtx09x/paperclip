package dev.paperclip

import android.content.Intent
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.provider.DocumentsContract
import android.widget.LinearLayout
import androidx.core.widget.doAfterTextChanged
import dev.paperclip.connection.ConnectionStatus
import dev.paperclip.connection.PeerPresence
import dev.paperclip.features.AndroidFeatures
import dev.paperclip.features.AndroidFeatures.ClipboardSendMode

internal enum class AppearanceTheme(val label: String, val nightMode: Int?) {
    SYSTEM("System", null),
    LIGHT("Light", Configuration.UI_MODE_NIGHT_NO),
    DARK("Dark", Configuration.UI_MODE_NIGHT_YES);

    fun save(context: Context) {
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit().putString(THEME, name).apply()
    }

    companion object {
        private const val PREFERENCES = "companion_appearance"
        private const val THEME = "theme"

        fun read(context: Context): AppearanceTheme {
            val stored = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getString(THEME, null)
            return entries.firstOrNull { it.name == stored } ?: SYSTEM
        }
    }
}

internal enum class SettingsPane(val title: String, val summary: String, val glyph: CompanionIcon) {
    CONNECTION("Connection", "Paired Mac and Bluetooth fallback", CompanionIcon.WIFI),
    PERMISSIONS("Permissions", "Access for alerts, calls, and Bluetooth", CompanionIcon.SETTINGS),
    FILES("Files", "Receive folder and automatic sending", CompanionIcon.FILES),
    CLIPBOARD("Clipboard & links", "Link opening, sharing and sensitive items", CompanionIcon.CLIPBOARD),
    NOTIFICATIONS("Notifications", "Mirroring, playback and alerts", CompanionIcon.RING),
    CALLS("Phone calls", "Cellular call alerts on your Mac", CompanionIcon.PHONE),
    QUICK_GUIDE("Quick Guide", "Sharing, clipboard shortcuts, and the Mac notch", CompanionIcon.NOTE),
}

internal fun MainActivity.renderSettings(target: LinearLayout) {
    val pane = settingsPane
    if (pane == null) {
        fun group(title: String, vararg panes: SettingsPane) = ui.column(3).apply {
            addView(ui.section(title))
            addView(ui.panel(padding = 9).apply {
                panes.forEachIndexed { index, item ->
                    if (index > 0) addView(ui.line())
                    addView(ui.listItem(item.title, item.summary, item.glyph) { showSettings(item) })
                }
            })
        }
        target.addView(group("Device", SettingsPane.CONNECTION, SettingsPane.PERMISSIONS))
        target.addView(group("Features", SettingsPane.FILES, SettingsPane.CLIPBOARD, SettingsPane.NOTIFICATIONS, SettingsPane.CALLS))
        target.addView(ui.column(3).apply {
            addView(ui.section("Display"))
            addView(ui.panel(padding = 9).apply {
                addView(ui.listItem("Appearance", displayTheme.label, CompanionIcon.THEME, click = ::showThemePicker))
            })
        })
        target.addView(group("Help", SettingsPane.QUICK_GUIDE))
        target.addView(ui.column(3).apply {
            addView(ui.section("Support"))
            addView(android.widget.ImageButton(this@renderSettings).apply {
                contentDescription = "Buy me a coffee"
                setImageResource(R.drawable.buy_me_a_coffee)
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                setPadding(0, 0, 0, 0)
                scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
                setOnClickListener {
                    val page = android.net.Uri.parse("https://buymeacoffee.com/rtx09x")
                    startActivity(Intent(Intent.ACTION_VIEW, page))
                }
            }, ui.dp(168), ui.dp(48))
        })
        return
    }
    val owner = service
    if (owner == null) {
        target.addView(ui.note("Loading settings…"))
        return
    }
    when (pane) {
        SettingsPane.PERMISSIONS -> renderPermissions(target, owner)
        SettingsPane.CONNECTION -> renderConnectionSettings(target, owner)
        SettingsPane.FILES -> renderFileSettings(target, owner)
        SettingsPane.CLIPBOARD -> renderClipboardSettings(target, owner.features)
        SettingsPane.NOTIFICATIONS -> renderNotificationSettings(target, owner.features)
        SettingsPane.CALLS -> renderCallSettings(target, owner.features)
        SettingsPane.QUICK_GUIDE -> renderQuickGuide(target)
    }
}

internal fun MainActivity.settingsGroup(
    target: LinearLayout,
    title: String,
    content: LinearLayout.() -> Unit,
) {
    target.addView(ui.column(3).apply {
        addView(ui.section(title))
        addView(ui.panel(3, 9).apply(content))
    })
}

private fun MainActivity.renderConnectionSettings(target: LinearLayout, owner: PaperClipService) {
    settingsGroup(target, "Paired device") {
        if (owner.hasPeer) {
            addView(ui.listItem(owner.state.peerName ?: "Mac", owner.displayStatus(), CompanionIcon.MAC))
            addView(ui.line())
            val available = owner.isConnected && owner.state.presence != PeerPresence.SLEEPING
            addView(ui.listItem(if (available) "Check connection" else "Reconnect",
                enabled = owner.state.status != ConnectionStatus.CONNECTING && !owner.state.checking) {
                owner.reconnect(manual = true)
            })
        } else {
            addView(ui.listItem("Pair your Mac", glyph = CompanionIcon.MAC) { show(MainActivity.Page.DEVICE) })
        }
    }
    settingsGroup(target, "Connection options") {
        addView(ui.toggle("Bluetooth fallback", owner.bluetoothFallbackEnabled,
            "Keep supported actions available when Wi-Fi drops.") { enabled ->
            owner.bluetoothFallbackEnabled = enabled
            if (enabled) requestBluetoothPermissions()
        })
        if (owner.bluetoothFallbackEnabled) {
            if (!hasBluetoothPermissions()) {
                addView(ui.line())
                addView(ui.listItem(if (Build.VERSION.SDK_INT >= 31) "Allow nearby devices" else "Allow Bluetooth discovery",
                    click = ::requestBluetoothPermissions))
            } else if (!isBluetoothOn()) {
                addView(ui.line())
                addView(ui.listItem("Turn on Bluetooth", click = ::openBluetoothSettings))
            }
        }
    }
    if (owner.hasPeer) {
        settingsGroup(target, "Manage pairing") {
            addView(ui.listItem("Forget Mac", destructive = true) {
                confirmAction("Forget this Mac?", "PaperClip will cancel unfinished transfers and remove the pairing.",
                    "Forget", destructive = true) {
                    owner.forgetPeer()
                    show(MainActivity.Page.DEVICE)
                }
            })
        }
    }
}

private fun MainActivity.renderFileSettings(target: LinearLayout, owner: PaperClipService) {
    val transfers = owner.transfers
    val folder = transfers.receiveFolder
    val destination = folder?.let { uri ->
        runCatching { DocumentsContract.getTreeDocumentId(uri).substringAfter(':').ifBlank { null } }.getOrNull()
            ?: "Selected folder"
    } ?: if (Build.VERSION.SDK_INT >= 29) "Downloads/PaperClip" else "Choose a folder to receive files"
    settingsGroup(target, "Receiving") {
        addView(ui.listItem("Receive folder", destination, CompanionIcon.FILES, click = ::chooseFolder))
        if (Build.VERSION.SDK_INT >= 29 && folder != null) {
            addView(ui.line())
            addView(ui.listItem("Use default Downloads folder") {
                transfers.receiveFolder = null
                render()
            })
        }
        addView(ui.line())
        addView(ui.toggle("Accept files automatically", transfers.autoAccept,
            "Only files offered by your paired Mac.") { transfers.autoAccept = it })
    }
    if (folder != null) {
        settingsGroup(target, "Sending") {
            addView(ui.toggle("Watch the Send folder", transfers.watchSendFolder,
                "Send new files placed in the selected folder’s Send subfolder.") { transfers.watchSendFolder = it })
        }
    }
    settingsGroup(target, "Photo requests") {
        addView(ui.toggle("Open the camera automatically", owner.features.photos.automatic,
            "When PaperClip is open, a Mac photo request opens the camera. Otherwise, tap the phone alert.") {
            owner.features.photos.automatic = it
        })
    }
}

private fun MainActivity.renderClipboardSettings(target: LinearLayout, features: AndroidFeatures) {
    settingsGroup(target, "Clipboard") {
        addView(ui.listItem("Send to Mac",
            if (features.clipboardSendMode == ClipboardSendMode.AUTOMATIC) AUTOMATIC_CLIPBOARD_SCOPE
            else features.clipboardSendMode.title,
            CompanionIcon.CLIPBOARD) { chooseClipboardSendMode(features) })
        addView(ui.line())
        addView(ui.toggle("Allow Paste from Phone", features.macClipboardRequestsEnabled,
            "On your Mac, press Control–Command–V to paste text or an image from this unlocked phone. Requires direct opening.") {
            features.macClipboardRequestsEnabled = it
        })
        addView(ui.line())
        addView(ui.toggle("Receive from Mac", features.clipboardReceiveEnabled) { features.clipboardReceiveEnabled = it })
        addView(ui.line())
        addView(ui.toggle("Protect sensitive items", features.protectSensitiveClipboard,
            "Honor items marked sensitive by the originating app.") { features.protectSensitiveClipboard = it })
        if (Build.VERSION.SDK_INT >= 33 && features.clipboardSendEnabled) {
            addView(ui.line())
            addView(ui.listItem("Add Quick Settings tile", click = ::offerClipboardTile))
        }
    }
    settingsGroup(target, "Shared links") {
        addView(ui.toggle("Open shared links automatically", features.autoOpenSharedLinks,
            "Choosing Send to Mac opens the web address on your paired Mac.") { features.autoOpenSharedLinks = it })
        if (features.directLinks.available && service?.hasPeer == true) {
            addView(ui.line())
            addView(ui.toggle("Open links from Mac directly", features.directLinks.enabled,
                "Open links while unlocked. Turn on Bluetooth and PaperClip’s Bluetooth fallback on your Mac for Android setup.") { enabled ->
                if (enabled && Build.VERSION.SDK_INT >= 33) requestDirectLinks(features)
                else {
                    features.directLinks.disable()
                    render(resetScroll = false, restoreScroll = null)
                }
            })
        }
    }
}

@androidx.annotation.RequiresApi(33)
private fun MainActivity.requestDirectLinks(features: AndroidFeatures) {
    if (!getSystemService(android.location.LocationManager::class.java).isLocationEnabled) {
        render(resetScroll = false, restoreScroll = null)
        com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
            .setTitle("Turn on Location for discovery")
            .setMessage("Android uses Location services to discover nearby devices. Turn Location on, then return here and enable direct opening again.")
            .setPositiveButton("Location settings") { _, _ ->
                startActivity(Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS))
            }
            .setNegativeButton("Cancel", null)
            .show()
        return
    }
    @Suppress("DEPRECATION")
    features.directLinks.request(prompt = { sender ->
        runCatching { startIntentSenderForResult(sender, DIRECT_LINK_REQUEST, null, 0, 0, 0) }
            .onFailure { message("Couldn’t open Android companion setup."); render(resetScroll = true) }
    }) { granted ->
        if (!isDestroyed) {
            if (!granted) message("Setup did not finish. Check Bluetooth on both devices and enable Bluetooth in PaperClip’s Phone settings on your Mac, then retry.")
            render(resetScroll = true)
        }
    }
}

internal const val DIRECT_LINK_REQUEST = 7242

private fun MainActivity.renderNotificationSettings(target: LinearLayout, features: AndroidFeatures) {
    settingsGroup(target, "On your Mac") {
        addView(ui.toggle("Mirror phone notifications", features.notificationSyncEnabled) { features.notificationSyncEnabled = it })
        if (features.notificationSyncEnabled && features.notificationAccess) {
            addView(ui.listItem("Choose mirrored apps", click = ::chooseMirroredApps))
        }
        addView(ui.line())
        addView(ui.toggle("Sync playback controls", features.mediaSyncEnabled) { features.mediaSyncEnabled = it })
        if ((features.notificationSyncEnabled || features.mediaSyncEnabled) && !features.notificationAccess) {
            addView(ui.line())
            addView(ui.listItem("Allow notification access", "Required for mirroring and phone playback controls.",
                click = features::openNotificationAccess))
        }
    }
    settingsGroup(target, "On your phone") {
        addView(ui.toggle("Reminders from Mac", features.calendarRemindersEnabled) { features.calendarRemindersEnabled = it })
        addView(ui.line())
        addView(ui.toggle("Low Mac battery alerts", features.battery.alertsEnabled) { features.battery.alertsEnabled = it })
        if (features.battery.alertsEnabled) {
            addView(ui.listItem("Battery alert level", "${features.battery.alertThreshold}%") {
                val choices = (5..50 step 5).toList()
                chooseOne("Mac battery alert level", choices.map { "$it%" }, choices.indexOf(features.battery.alertThreshold)) {
                    features.battery.alertThreshold = choices[it]
                }
            })
        }
        addView(ui.line())
        addView(ui.listItem("Android notification settings", click = ::openNotificationSettings))
    }
}

private fun MainActivity.renderCallSettings(target: LinearLayout, features: AndroidFeatures) {
    settingsGroup(target, "Call controls") {
        addView(ui.toggle("Show phone and app calls on Mac", features.callSyncEnabled,
            "Answer or decline supported calls from your Mac. Call audio stays on your phone.") { enabled ->
            features.callSyncEnabled = enabled
            if (enabled) requestCallPermissions()
        })
        if (features.callSyncEnabled && !features.notificationAccess) {
            addView(ui.line())
            addView(ui.listItem("Allow app call notifications", click = features::openNotificationAccess))
        }
        if (features.callSyncEnabled && (!features.callAccess || !features.callControlAccess)) {
            addView(ui.line())
            addView(ui.listItem("Allow phone access", click = ::requestCallPermissions))
        }
    }
    settingsGroup(target, "Phone sound") {
        addView(ui.listItem("Phone ringtone and volume", "Open Android sound settings.") {
            startExternal(Intent(android.provider.Settings.ACTION_SOUND_SETTINGS), error = "Sound settings are unavailable.")
        })
    }
    settingsGroup(target, "Find this phone") {
        val sounds = getSharedPreferences("phone_sounds", Context.MODE_PRIVATE)
        addView(ui.listItem("Find tone", "Choose the sound played when your Mac rings this phone.") {
            val picker = Intent(android.media.RingtoneManager.ACTION_RINGTONE_PICKER)
                .putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_TYPE, android.media.RingtoneManager.TYPE_ALARM)
                .putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
                .putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_EXISTING_URI,
                    sounds.getString("findTone", null)?.let(android.net.Uri::parse)
                        ?: android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_ALARM))
            startExternal(picker, FIND_TONE_REQUEST, "The ringtone picker is unavailable.")
        })
        addView(ui.line())
        val levels = (0..10).map { "${it * 10}%" }
        val level = sounds.getInt("findLevel", 10).coerceIn(0, 10)
        addView(ui.listItem("Find volume", levels[level]) {
            chooseOne("Find this phone volume", levels, level) { index ->
                sounds.edit().putInt("findLevel", index).apply()
                render()
            }
        })
    }
}

internal enum class CompanionPermission(val label: String, val detail: String, val glyph: CompanionIcon) {
    PHONE_ALERTS("Phone alerts", "Show incoming files, photo requests, and other PaperClip alerts on this phone.", CompanionIcon.RING),
    NOTIFICATION_ACCESS("Notification access", "Show notifications, app calls, or playback information from your phone on the Mac.", CompanionIcon.RING),
    PHONE_CALLS("Phone access", "Show and control cellular calls from your Mac.", CompanionIcon.PHONE),
    BLUETOOTH("Bluetooth access", "Use Bluetooth fallback and walk-away lock.", CompanionIcon.WIFI),
}

internal fun MainActivity.missingCompanionPermissions(owner: PaperClipService): List<CompanionPermission> {
    if (!owner.hasPeer) return emptyList()
    val features = owner.features
    return buildList {
        if (!canShowNotifications()) add(CompanionPermission.PHONE_ALERTS)
        if ((features.notificationSyncEnabled || features.mediaSyncEnabled || features.callSyncEnabled) && !features.notificationAccess) {
            add(CompanionPermission.NOTIFICATION_ACCESS)
        }
        if (features.callSyncEnabled && (!features.callAccess || !features.callControlAccess)) {
            add(CompanionPermission.PHONE_CALLS)
        }
        if (owner.bluetoothFallbackEnabled && !hasBluetoothPermissions()) add(CompanionPermission.BLUETOOTH)
    }
}

private fun MainActivity.renderPermissions(target: LinearLayout, owner: PaperClipService) {
    settingsGroup(target, "Android access") {
        CompanionPermission.entries.forEachIndexed { index, permission ->
            val status = permission.status(this@renderPermissions, owner)
            val action: () -> Unit = when (permission) {
                CompanionPermission.PHONE_ALERTS -> ::enableCompanionNotifications
                CompanionPermission.NOTIFICATION_ACCESS -> owner.features::openNotificationAccess
                CompanionPermission.PHONE_CALLS -> if (status == "Granted") ::openApplicationSettings else ::requestCallPermissions
                CompanionPermission.BLUETOOTH -> if (status == "Granted") ::openApplicationSettings else ::requestBluetoothPermissions
            }
            if (index > 0) addView(ui.line())
            addView(ui.listItem(permission.label, "$status · ${permission.detail}", permission.glyph, click = action))
        }
    }
}

internal fun CompanionPermission.status(activity: MainActivity, owner: PaperClipService): String = when (this) {
    CompanionPermission.PHONE_ALERTS -> activity.canShowNotifications().grantStatus()
    CompanionPermission.NOTIFICATION_ACCESS -> owner.features.notificationAccess.grantStatus()
    CompanionPermission.PHONE_CALLS -> with(owner.features) {
        when {
            callAccess && callControlAccess -> "Granted"
            callAccess || callControlAccess -> "Partially granted"
            else -> "Not granted"
        }
    }
    CompanionPermission.BLUETOOTH -> activity.hasBluetoothPermissions().grantStatus()
}

private fun Boolean.grantStatus() = if (this) "Granted" else "Not granted"

internal const val FIND_TONE_REQUEST = 7241

internal const val AUTOMATIC_CLIPBOARD_SCOPE =
    "Automatic sends while PaperClip has focus. Android blocks clipboard access in the background."

private val ClipboardSendMode.title: String
    get() = when (this) {
        ClipboardSendMode.OFF -> "Off"
        ClipboardSendMode.MANUAL -> "Manual"
        ClipboardSendMode.AUTOMATIC -> "Automatic"
    }

private fun MainActivity.chooseClipboardSendMode(features: AndroidFeatures) {
    val modes = listOf(ClipboardSendMode.OFF, ClipboardSendMode.MANUAL, ClipboardSendMode.AUTOMATIC)
    chooseOne("Send clipboard to Mac", modes.map { it.title }, modes.indexOf(features.clipboardSendMode)) {
        features.clipboardSendMode = modes[it]
    }
}

private fun MainActivity.showThemePicker() {
    val choices = AppearanceTheme.entries
    chooseOne("Appearance", choices.map { it.label }, choices.indexOf(displayTheme)) {
        changeTheme(choices[it])
    }
}

private fun MainActivity.chooseMirroredApps() {
    val features = service?.features ?: return
    val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
    val apps = packageManager.queryIntentActivities(launcher, 0)
        .filter { it.activityInfo.packageName != packageName }
        .distinctBy { it.activityInfo.packageName }
        .map { it.activityInfo.packageName to it.loadLabel(packageManager).toString() }
        .sortedBy { it.second.lowercase() }
    if (apps.isEmpty()) {
        message("No apps are available to choose.")
        return
    }
    val builder = com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
    val search = com.google.android.material.textfield.TextInputEditText(builder.context).apply {
        setSingleLine()
    }
    val list = ui.column(2)
    val scroll = android.widget.ScrollView(this).apply {
        addView(list)
    }
    val content = ui.column(8).apply {
        setPaddingRelative(ui.dp(20), ui.dp(8), ui.dp(20), 0)
        addView(com.google.android.material.textfield.TextInputLayout(builder.context).apply {
            hint = "Search apps"
            addView(search)
        })
        addView(scroll, LinearLayout.LayoutParams(-1, ui.dp(320)))
    }

    fun filter(query: String) {
        list.removeAllViews()
        apps.filter { it.second.contains(query.trim(), ignoreCase = true) }.forEach { (id, label) ->
            list.addView(ui.toggle(label, features.notificationAppEnabled(id)) {
                features.setNotificationAppEnabled(id, it)
            })
        }
        if (list.childCount == 0) list.addView(ui.note("No matching apps"))
        scroll.scrollTo(0, 0)
    }

    search.doAfterTextChanged { filter(it?.toString().orEmpty()) }
    filter("")
    content.isFocusableInTouchMode = true
    content.requestFocus()
    builder.setTitle("Mirrored apps")
        .setView(content)
        .setPositiveButton("Done", null)
        .show()
}
