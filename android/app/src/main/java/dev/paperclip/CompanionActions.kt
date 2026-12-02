package dev.paperclip

import android.Manifest
import android.app.NotificationManager
import android.app.StatusBarManager
import android.bluetooth.BluetoothManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.InputType

private const val NOTIFICATION_PERMISSION = 41
private const val CALL_PERMISSION = 42
internal const val BLUETOOTH_PERMISSION = 43

internal fun MainActivity.showSendLinkDialog() {
    promptForText(
        "Open a link on Mac", "Paste a web address to open it in your Mac’s browser.",
        "https://", "Open on Mac", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI,
    ) { text ->
        val url = selectedWebLink(text)
        when {
            url == null -> "Enter a valid web address."
            service?.features?.sendLink(url.toString()) != true -> "Check your connection and try again."
            else -> {
                message("Sent link to Mac")
                null
            }
        }
    }
}

internal fun MainActivity.showPairingAddressDialog() {
    promptForText(
        "Enter pairing address", "Copy the pairing code from PaperClip on your Mac and paste it here.",
        "paperclip://pair?…", "Pair",
        InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS,
        privateInput = true,
    ) { text ->
        if (dev.paperclip.connection.PairingTicket.parse(text) == null) {
            "Get a fresh pairing address from your Mac."
        } else {
            pair(text)
            null
        }
    }
}

internal fun MainActivity.offerClipboardTile() {
    if (Build.VERSION.SDK_INT < 33) return
    getSystemService(StatusBarManager::class.java).requestAddTileService(
        ComponentName(this, ClipboardTile::class.java),
        getString(R.string.clipboard_tile),
        Icon.createWithResource(this, R.drawable.ic_paperclip),
        mainExecutor,
    ) { result ->
        if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) {
            message("Clipboard tile is already in Quick Settings")
        }
    }
}

internal fun MainActivity.openNotificationSettings() {
    startExternal(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName), null, "Notification settings are unavailable.")
}

internal fun MainActivity.openApplicationSettings() {
    startExternal(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)),
        error = "App settings are unavailable.")
}

internal fun MainActivity.canShowNotifications(): Boolean =
    getSystemService(NotificationManager::class.java).areNotificationsEnabled()

internal fun MainActivity.enableCompanionNotifications() {
    if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
        requestCompanionPermissions(NOTIFICATION_PERMISSION, arrayOf(Manifest.permission.POST_NOTIFICATIONS))
    } else {
        openNotificationSettings()
    }
}

internal fun MainActivity.requestCallPermissions() {
    val grants = arrayOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.ANSWER_PHONE_CALLS)
    if (!requestCompanionPermissions(CALL_PERMISSION, grants)) service?.features?.refreshPermissions()
}

internal fun MainActivity.requestBluetoothPermissions() {
    if (!requestCompanionPermissions(BLUETOOTH_PERMISSION, bluetoothPermissions())) service?.refreshBluetoothFallback()
}

private fun MainActivity.requestCompanionPermissions(request: Int, grants: Array<String>): Boolean {
    val missing = grants.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
    if (missing.isEmpty()) return false
    val history = getSharedPreferences("permission_requests", Context.MODE_PRIVATE)
    val requestable = missing.filter { !history.getBoolean(it, false) || shouldShowRequestPermissionRationale(it) }
    if (requestable.isEmpty()) {
        openApplicationSettings()
    } else {
        history.edit().apply { requestable.forEach { putBoolean(it, true) } }.apply()
        requestPermissions(requestable.toTypedArray(), request)
    }
    return true
}

internal fun MainActivity.hasBluetoothPermissions(): Boolean =
    bluetoothPermissions().all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

internal fun MainActivity.isBluetoothOn(): Boolean = hasBluetoothPermissions() &&
    runCatching { getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled == true }.getOrDefault(false)

internal fun MainActivity.openBluetoothSettings() {
    startExternal(Intent(Settings.ACTION_BLUETOOTH_SETTINGS), error = "Bluetooth settings are unavailable.")
}

private fun bluetoothPermissions() = if (Build.VERSION.SDK_INT >= 31) {
    arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
} else {
    arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
}
