package dev.paperclip

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import dev.paperclip.connection.ConnectionState
import dev.paperclip.connection.ConnectionTransport
import dev.paperclip.connection.ConnectionStatus
import dev.paperclip.connection.PaperClipConnection
import dev.paperclip.features.AndroidFeatures
import dev.paperclip.features.transfer.FileTransfers
import dev.paperclip.features.transfer.TransferDirection
import dev.paperclip.features.transfer.TransferStatus

class PaperClipService : Service() {
    private val mainThread = Handler(Looper.getMainLooper())
    private val binder = LocalBinder()
    private val observers = mutableSetOf<() -> Unit>()
    private val notifiedOffers = mutableSetOf<String>()
    private lateinit var connection: PaperClipConnection
    private var foreground = false
    private var startingPair = false
    private var destroyed = false
    private var lastNotificationText: String? = null

    lateinit var transfers: FileTransfers
        private set
    lateinit var features: AndroidFeatures
        private set
    var state = ConnectionState(ConnectionStatus.DISCONNECTED, null, null)
        private set
    val isOngoing: Boolean get() = foreground
    val hasPeer: Boolean get() = connection.getPeer() != null
    val isConnected: Boolean get() = state.status == ConnectionStatus.CONNECTED
    val isOnWiFi: Boolean get() = isConnected && state.transport == ConnectionTransport.WIFI
    var bluetoothFallbackEnabled: Boolean
        get() = connection.getBluetoothFallbackEnabled()
        set(value) {
            connection.setBluetoothFallbackEnabled(value)
            notifyObservers()
        }

    inner class LocalBinder : Binder() {
        val service: PaperClipService get() = this@PaperClipService
    }

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CONNECTION_CHANNEL, "Device connection", NotificationManager.IMPORTANCE_LOW))
        manager.createNotificationChannel(NotificationChannel(TRANSFER_CHANNEL, "Incoming files", NotificationManager.IMPORTANCE_DEFAULT))
        transfers = FileTransfers(this) { connection.send(it) }
        features = AndroidFeatures(this, { connection.send(it) }, ::notifyObservers)
        connection = PaperClipConnection(this, ::connectionChanged) { message ->
            if (!transfers.onMessage(message)) {
                mainThread.post { if (!destroyed && isConnected) features.handle(message) }
            }
        }
        state = connection.getState()
        transfers.onChanged = {
            updateIncomingOffers()
            notifyObservers()
        }
        features.start()
        connection.start()
    }

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        foreground = true
        val text = notificationText()
        val notification = connectionNotification(text)
        lastNotificationText = text
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(CONNECTION_NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(CONNECTION_NOTIFICATION, notification)
        }
        if (!canStayActive()) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            foreground = false
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_QUEUE_FILES && hasPeer) {
            val clip = intent.clipData
            if (clip != null) {
                (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
                    .filter { it.scheme == "content" }.distinct().forEach(transfers::share)
            }
            reconnect()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        destroyed = true
        mainThread.removeCallbacksAndMessages(null)
        connection.close()
        transfers.close()
        features.close()
        val manager = getSystemService(NotificationManager::class.java)
        notifiedOffers.forEach { manager.cancel(it, TRANSFER_NOTIFICATION) }
        DeviceWidget.update(this, "Open companion")
        super.onDestroy()
    }

    fun subscribe(observer: () -> Unit) {
        observers += observer
        observer()
    }

    fun unsubscribe(observer: () -> Unit) {
        observers -= observer
    }

    fun pair(address: String): Boolean {
        if (hasPeer || startingPair || state.status == ConnectionStatus.PAIRING) return false
        if (!connection.pair(address)) return false
        startingPair = true
        return true
    }

    fun reconnect(manual: Boolean = false) {
        if (hasPeer && (manual || state.status == ConnectionStatus.DISCONNECTED ||
                state.transport == ConnectionTransport.BLUETOOTH)) {
            connection.reconnect()
        }
    }

    fun refreshBluetoothFallback() = connection.refreshBluetoothFallback()

    fun forgetPeer() {
        transfers.forgetPeer()
        connection.disconnectPeer()
    }

    fun displayStatus(): String = when (state.status) {
        ConnectionStatus.CONNECTED -> if (state.transport == ConnectionTransport.BLUETOOTH) "Connected by Bluetooth" else "Connected by Wi-Fi"
        ConnectionStatus.CONNECTING -> "Connecting…"
        ConnectionStatus.PAIRING -> "Pairing…"
        ConnectionStatus.DISCONNECTED -> if (hasPeer) "Ready to reconnect" else "No Mac paired"
    }

    private fun canStayActive(): Boolean = hasPeer || startingPair ||
        state.status == ConnectionStatus.PAIRING ||
        state.status == ConnectionStatus.CONNECTING

    private fun connectionChanged(newState: ConnectionState) {
        if (destroyed) return
        val wasConnected = isConnected
        val wasOnWiFi = isOnWiFi
        state = newState
        startingPair = false
        if (wasOnWiFi != isOnWiFi) transfers.connectionChanged(isOnWiFi)
        if (wasConnected != isConnected) {
            if (isConnected) features.onConnected(wifi = isOnWiFi) else features.onDisconnected()
        } else if (isConnected && wasOnWiFi != isOnWiFi) {
            features.setWifiAvailable(isOnWiFi)
        }
        if (foreground && !canStayActive()) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            foreground = false
            stopSelf()
        }
        notifyObservers()
    }

    private fun notifyObservers() {
        if (destroyed) return
        observers.toList().forEach { it() }
        val text = notificationText()
        if (foreground && lastNotificationText != text) {
            lastNotificationText = text
            getSystemService(NotificationManager::class.java).notify(CONNECTION_NOTIFICATION, connectionNotification(text))
        }
        DeviceWidget.update(this, text)
    }

    private fun notificationText(): String {
        val mac = state.peerName ?: "Mac"
        val battery = if (isConnected) features.remoteBattery else null
        return when {
            state.presence == dev.paperclip.connection.PeerPresence.SLEEPING -> "$mac is asleep"
            state.presence == dev.paperclip.connection.PeerPresence.CLOSING -> "$mac is closing"
            battery != null -> "$mac · ${battery.level}%${if (battery.charging) " · Charging" else ""}"
            isConnected -> "$mac connected"
            else -> displayStatus()
        }
    }

    private fun connectionNotification(text: String): Notification =
        Notification.Builder(this, CONNECTION_CHANNEL)
            .setSmallIcon(R.drawable.ic_paperclip)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(text)
            .setContentIntent(openPaperClip(this))
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
            .build()

    private fun updateIncomingOffers() {
        val manager = getSystemService(NotificationManager::class.java)
        val pending = transfers.entries.filter {
            it.direction == TransferDirection.INCOMING && it.status == TransferStatus.AWAITING_ACCEPTANCE
        }
        val pendingIds = pending.mapTo(mutableSetOf()) { it.id }
        (notifiedOffers - pendingIds).forEach { manager.cancel(it, TRANSFER_NOTIFICATION) }
        pending.filter { it.id !in notifiedOffers }.forEach {
            val notification = Notification.Builder(this, TRANSFER_CHANNEL)
                .setSmallIcon(R.drawable.ic_paperclip)
                .setContentTitle("File from ${state.peerName ?: "Mac"}")
                .setContentText(it.name)
                .setContentIntent(openPaperClip(this, MainActivity.ACTION_TRANSFERS, 1))
                .setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .build()
            manager.notify(it.id, TRANSFER_NOTIFICATION, notification)
        }
        notifiedOffers.clear()
        notifiedOffers.addAll(pendingIds)
    }

    companion object {
        private const val ACTION_QUEUE_FILES = "dev.paperclip.QUEUE_FILES"
        private const val CONNECTION_CHANNEL = "device_connection"
        private const val TRANSFER_CHANNEL = "incoming_files"
        private const val CONNECTION_NOTIFICATION = 101
        private const val TRANSFER_NOTIFICATION = 102

        fun keepConnected(context: Context) {
            context.startForegroundService(Intent(context, PaperClipService::class.java))
        }

        fun queueFiles(context: Context, uris: List<Uri>) {
            if (uris.isEmpty()) return
            val clip = ClipData.newRawUri("Files to Mac", uris.first())
            uris.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
            val intent = Intent(context, PaperClipService::class.java).setAction(ACTION_QUEUE_FILES)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .apply { clipData = clip }
            context.startForegroundService(intent)
        }
    }
}
