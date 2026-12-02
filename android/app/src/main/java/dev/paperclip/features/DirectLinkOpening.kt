package dev.paperclip.features

import android.app.KeyguardManager
import android.companion.AssociationInfo
import android.companion.AssociationRequest
import android.companion.CompanionDeviceManager
import android.companion.BluetoothLeDeviceFilter
import android.bluetooth.le.ScanFilter
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.ParcelUuid
import dev.paperclip.connection.GATT_SERVICE
import androidx.annotation.RequiresApi

/** The system association is optional and separate from PaperClip's authenticated pairing. */
internal class DirectLinkOpening(private val context: Context) {
    private val preferences = context.getSharedPreferences("direct_mac_links", Context.MODE_PRIVATE)

    val available: Boolean
        get() = Build.VERSION.SDK_INT >= 33 && manager != null

    val enabled: Boolean
        get() = Build.VERSION.SDK_INT >= 33 && hasAssociation()

    private val manager get() = context.getSystemService(CompanionDeviceManager::class.java)

    @RequiresApi(33)
    private fun hasAssociation(): Boolean {
        val id = preferences.getInt("association", -1)
        return id >= 0 && runCatching { manager?.myAssociations?.any { it.id == id } == true }.getOrDefault(false)
    }

    @RequiresApi(33)
    fun request(prompt: (IntentSender) -> Unit, complete: (Boolean) -> Unit) {
        val system = manager ?: return complete(false)
        val filter = BluetoothLeDeviceFilter.Builder()
            .setScanFilter(ScanFilter.Builder().setServiceUuid(ParcelUuid(GATT_SERVICE)).build())
            .build()
        val request = AssociationRequest.Builder().addDeviceFilter(filter).setSingleDevice(true).build()
        val callback = object : CompanionDeviceManager.Callback() {
            override fun onAssociationPending(intentSender: IntentSender) = prompt(intentSender)

            override fun onAssociationCreated(associationInfo: AssociationInfo) {
                preferences.edit().putInt("association", associationInfo.id).apply()
                complete(true)
            }

            override fun onFailure(error: CharSequence?) = complete(false)
        }
        if (runCatching { system.associate(request, context.mainExecutor, callback) }.isFailure) complete(false)
    }

    fun disable() {
        val id = preferences.getInt("association", -1)
        preferences.edit().remove("association").apply()
        if (Build.VERSION.SDK_INT >= 33 && id >= 0) runCatching { manager?.disassociate(id) }
    }

    fun open(uri: Uri): Boolean = launch(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))

    fun launch(intent: Intent): Boolean {
        if (!enabled || !context.getSystemService(PowerManager::class.java).isInteractive ||
            context.getSystemService(KeyguardManager::class.java).isKeyguardLocked) return false
        return runCatching {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.isSuccess
    }
}
