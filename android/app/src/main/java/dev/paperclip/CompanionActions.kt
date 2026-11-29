package dev.paperclip

import android.Manifest
import android.app.AlertDialog
import android.app.StatusBarManager
import android.bluetooth.BluetoothManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.InputType
import android.view.View
import android.widget.EditText

private const val NOTIFICATION_PERMISSION = 41
private const val CALL_PERMISSION = 42
internal const val BLUETOOTH_PERMISSION = 43

internal fun MainActivity.showSendLinkDialog() {
    val field = EditText(this).apply {
        hint = "https://"
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
    }
    val frame = ui.column().apply {
        setPadding(ui.dp(20), 0, ui.dp(20), 0)
        addView(field)
    }
    val dialog = AlertDialog.Builder(this).setTitle("Open a link on Mac")
        .setView(frame)
        .setNegativeButton("Cancel", null)
        .setPositiveButton("Open on Mac", null)
        .create()
    dialog.setOnShowListener {
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
            val text = field.text.toString().trim()
            val url = Uri.parse(text)
            if (!url.scheme.equals("http", true) && !url.scheme.equals("https", true) || url.host.isNullOrBlank()) {
                field.error = "Enter an HTTP or HTTPS link"
            } else if (service?.features?.sendLink(text) == true) {
                message("Sent link to Mac")
                dialog.dismiss()
            } else {
                message("Couldn’t send. Check your connection and try again.")
            }
        }
    }
    dialog.show()
}

internal fun MainActivity.showPairingAddressDialog() {
    val field = EditText(this).apply {
        hint = "paperclip://pair?…"
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
        isSaveEnabled = false
    }
    val frame = ui.column().apply {
        setPadding(ui.dp(20), 0, ui.dp(20), 0)
        addView(field)
    }
    AlertDialog.Builder(this).setTitle("Enter pairing address")
        .setMessage("Copy the pairing address from PaperClip on your Mac and paste it here.")
        .setView(frame)
        .setNegativeButton("Cancel", null)
        .setPositiveButton("Pair") { _, _ -> pair(field.text.toString()) }
        .show()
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

internal fun MainActivity.offerNotificationPermission() {
    if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION)
    }
}

internal fun MainActivity.requestCallPermissions() {
    val grants = arrayOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.ANSWER_PHONE_CALLS)
    val missing = grants.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
    if (missing.isEmpty()) service?.features?.refreshPermissions()
    else requestPermissions(missing.toTypedArray(), CALL_PERMISSION)
}

internal fun MainActivity.requestBluetoothPermissions() {
    val missing = bluetoothPermissions().filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
    if (missing.isEmpty()) service?.refreshBluetoothFallback()
    else requestPermissions(missing.toTypedArray(), BLUETOOTH_PERMISSION)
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
