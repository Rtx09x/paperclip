package dev.paperclip

import android.app.AlertDialog
import android.content.Intent
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.provider.DocumentsContract
import android.widget.LinearLayout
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
    FILES("Files", "Receive folder and automatic sending", CompanionIcon.FILES),
    CLIPBOARD("Clipboard", "Sharing and sensitive items", CompanionIcon.CLIPBOARD),
    NOTIFICATIONS("Notifications", "Mirroring, playback and alerts", CompanionIcon.RING),
    CALLS("Phone calls", "Cellular call alerts on your Mac", CompanionIcon.PHONE),
}

internal fun MainActivity.renderSettings(target: LinearLayout) {
    val pane = settingsPane
    if (pane == null) {
        target.addView(ui.column().apply {
            addView(ui.listItem("Appearance", displayTheme.label, CompanionIcon.THEME, click = ::showThemePicker))
            SettingsPane.entries.forEach { item ->
                addView(ui.line())
                addView(ui.listItem(item.title, item.summary, item.glyph) { showSettings(item) })
            }
        })
        return
    }
    val owner = service
    if (owner == null) {
        target.addView(ui.note("Loading settings…"))
        return
    }
    val features = owner.features
    val transfers = owner.transfers
    when (pane) {
        SettingsPane.CONNECTION -> {
            target.addView(ui.section("Paired device"))
            if (owner.hasPeer) {
                target.addView(ui.listItem(owner.state.peerName ?: "Mac", owner.displayStatus(), CompanionIcon.MAC))
                target.addView(ui.listItem(if (owner.isConnected) "Check connection" else "Reconnect",
                    enabled = owner.state.status != dev.paperclip.connection.ConnectionStatus.CONNECTING) {
                    owner.reconnect(manual = true)
                })
            } else {
                target.addView(ui.listItem("Pair your Mac", glyph = CompanionIcon.MAC) { show(MainActivity.Page.DEVICE) })
            }
            target.addView(ui.line())
            target.addView(ui.toggle("Bluetooth fallback", owner.bluetoothFallbackEnabled,
                "Keep supported actions available when Wi-Fi drops.") { enabled ->
                owner.bluetoothFallbackEnabled = enabled
                if (enabled) requestBluetoothPermissions()
            })
            if (owner.bluetoothFallbackEnabled) {
                if (!hasBluetoothPermissions()) {
                    target.addView(ui.listItem(if (Build.VERSION.SDK_INT >= 31) "Allow nearby devices" else "Allow Bluetooth discovery",
                        click = ::requestBluetoothPermissions))
                } else if (!isBluetoothOn()) {
                    target.addView(ui.listItem("Bluetooth settings", click = ::openBluetoothSettings))
                }
            }
            if (owner.hasPeer) {
                target.addView(ui.line())
                target.addView(ui.listItem("Forget Mac", destructive = true) {
                    AlertDialog.Builder(this).setTitle("Forget this Mac?")
                        .setMessage("PaperClip will cancel unfinished transfers and remove the pairing.")
                        .setNegativeButton("Cancel", null)
                        .setPositiveButton("Forget") { _, _ ->
                            owner.forgetPeer()
                            show(MainActivity.Page.DEVICE)
                        }.show()
                })
            }
        }
        SettingsPane.FILES -> {
            target.addView(ui.section("Receiving"))
            val destination = transfers.receiveFolder?.let { uri ->
                runCatching { DocumentsContract.getTreeDocumentId(uri).substringAfter(':').ifBlank { null } }.getOrNull()
                    ?: "Selected folder"
            } ?: if (Build.VERSION.SDK_INT >= 29) "Downloads/PaperClip" else "Choose a folder to receive files"
            target.addView(ui.listItem("Receive folder", destination, CompanionIcon.FILES, click = ::chooseFolder))
            if (Build.VERSION.SDK_INT >= 29 && transfers.receiveFolder != null) {
                target.addView(ui.listItem("Use default Downloads folder") {
                    transfers.receiveFolder = null
                    render()
                })
            }
            target.addView(ui.toggle("Accept files automatically", transfers.autoAccept,
                "Only files offered by your paired Mac.") { transfers.autoAccept = it })
            if (transfers.receiveFolder != null) {
                target.addView(ui.line())
                target.addView(ui.section("Sending"))
                target.addView(ui.toggle("Watch the Send folder", transfers.watchSendFolder,
                    "Send new files placed in the selected folder’s Send subfolder.") { transfers.watchSendFolder = it })
            }
        }
        SettingsPane.CLIPBOARD -> {
            target.addView(ui.listItem("Send to Mac", features.clipboardSendMode.title) {
                chooseClipboardSendMode(features)
            })
            if (features.clipboardSendMode == ClipboardSendMode.AUTOMATIC) {
                target.addView(ui.note(AUTOMATIC_CLIPBOARD_SCOPE))
            }
            target.addView(ui.toggle("Receive from Mac", features.clipboardReceiveEnabled) { features.clipboardReceiveEnabled = it })
            target.addView(ui.toggle("Protect sensitive items", features.protectSensitiveClipboard,
                "Honor items marked sensitive by the originating app.") { features.protectSensitiveClipboard = it })
            if (Build.VERSION.SDK_INT >= 33 && features.clipboardSendMode == ClipboardSendMode.MANUAL) {
                target.addView(ui.line())
                target.addView(ui.listItem("Add Quick Settings tile", glyph = CompanionIcon.CLIPBOARD, click = ::offerClipboardTile))
            }
        }
        SettingsPane.NOTIFICATIONS -> {
            target.addView(ui.section("On your Mac"))
            target.addView(ui.toggle("Mirror phone notifications", features.notificationSyncEnabled) { features.notificationSyncEnabled = it })
            target.addView(ui.toggle("Sync playback controls", features.mediaSyncEnabled) { features.mediaSyncEnabled = it })
            target.addView(ui.listItem("Notification access",
                if (features.notificationAccess) "Allowed" else "Required for mirroring and phone playback controls.",
                click = features::openNotificationAccess))
            if (features.notificationSyncEnabled && features.notificationAccess) {
                target.addView(ui.listItem("Choose mirrored apps", click = ::chooseMirroredApps))
            }
            target.addView(ui.line())
            target.addView(ui.section("On your phone"))
            target.addView(ui.toggle("Reminders from Mac", features.calendarRemindersEnabled) { features.calendarRemindersEnabled = it })
            target.addView(ui.toggle("Low Mac battery alerts", features.batteryAlertsEnabled) { features.batteryAlertsEnabled = it })
            if (features.batteryAlertsEnabled) {
                target.addView(ui.listItem("Battery alert level", "${features.batteryAlertThreshold}%") {
                    val choices = (5..50 step 5).toList()
                    AlertDialog.Builder(this)
                        .setTitle("Mac battery alert level")
                        .setSingleChoiceItems(choices.map { "$it%" }.toTypedArray(), choices.indexOf(features.batteryAlertThreshold)) { dialog, item ->
                            features.batteryAlertThreshold = choices[item]
                            dialog.dismiss()
                        }
                        .setNegativeButton("Cancel", null)
                        .show()
                })
            }
            target.addView(ui.listItem("Android notification settings", click = ::openNotificationSettings))
        }
        SettingsPane.CALLS -> {
            target.addView(ui.toggle("Show cellular calls on Mac", features.callSyncEnabled,
                "Use your Mac to see incoming phone calls.") { enabled ->
                features.callSyncEnabled = enabled
                if (enabled) requestCallPermissions()
            })
            if (features.callSyncEnabled && !features.callAccess) {
                target.addView(ui.listItem("Allow phone access", click = ::requestCallPermissions))
            }
        }
    }
}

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
    AlertDialog.Builder(this)
        .setTitle("Send clipboard to Mac")
        .setSingleChoiceItems(modes.map { it.title }.toTypedArray(), modes.indexOf(features.clipboardSendMode)) { dialog, selected ->
            features.clipboardSendMode = modes[selected]
            dialog.dismiss()
        }
        .setNegativeButton("Cancel", null)
        .show()
}

private fun MainActivity.showThemePicker() {
    val choices = AppearanceTheme.entries
    AlertDialog.Builder(this)
        .setTitle("Appearance")
        .setSingleChoiceItems(choices.map { it.label }.toTypedArray(), choices.indexOf(displayTheme)) { dialog, choice ->
            dialog.dismiss()
            changeTheme(choices[choice])
        }
        .setNegativeButton("Cancel", null)
        .show()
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
    val original = apps.map { features.notificationAppEnabled(it.first) }
    val checked = original.toBooleanArray()
    AlertDialog.Builder(this)
        .setTitle("Mirror notifications from")
        .setMultiChoiceItems(apps.map { it.second }.toTypedArray(), checked) { _, index, allowed -> checked[index] = allowed }
        .setNegativeButton("Cancel", null)
        .setPositiveButton("Save") { _, _ ->
            apps.forEachIndexed { index, app ->
                if (checked[index] != original[index]) features.setNotificationAppEnabled(app.first, checked[index])
            }
        }
        .show()
}
