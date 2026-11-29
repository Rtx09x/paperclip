package dev.paperclip.connection

import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.nsd.NsdManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject
import java.io.IOException
import java.net.InetAddress
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

enum class ConnectionStatus { DISCONNECTED, CONNECTING, PAIRING, CONNECTED }

enum class ConnectionTransport { WIFI, BLUETOOTH }

enum class PeerPresence(val wireName: String) {
    UNKNOWN("unknown"), AWAKE("awake"), SLEEPING("sleeping"), CLOSING("closing"),
}

data class ConnectionState(
    val status: ConnectionStatus,
    val peerName: String? = null,
    val detail: String? = null,
    val presence: PeerPresence = PeerPresence.UNKNOWN,
    val lastSeenAtMillis: Long? = null,
    val transport: ConnectionTransport? = null,
)

/** State is delivered on the main thread. Messages are delivered in order on the socket reader. */
class PaperClipConnection(
    context: Context,
    private val onState: (ConnectionState) -> Unit,
    private val onMessage: (JSONObject) -> Unit,
) : AutoCloseable {
    private val app = context.applicationContext
    private val store = TrustedPeerStore(app)
    private val preferences = app.getSharedPreferences("connection", Context.MODE_PRIVATE)
    private val connectivity = app.getSystemService(ConnectivityManager::class.java)
    private val nsd = app.getSystemService(NsdManager::class.java)
    private val wifi = app.getSystemService(WifiManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val controller = ScheduledThreadPoolExecutor(1) { Thread(it, "PaperClip connection") }.apply {
        removeOnCancelPolicy = true
        setExecuteExistingDelayedTasksAfterShutdownPolicy(false)
    }
    private val io = Executors.newCachedThreadPool { Thread(it, "PaperClip link I/O") }
    private val writer = ThreadPoolExecutor(
        1, 1, 0, TimeUnit.MILLISECONDS, ArrayBlockingQueue(32),
    ) { Thread(it, "PaperClip link writer") }
    private val disposed = AtomicBoolean(false)
    private val localName = runCatching {
        Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME)
    }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }
        ?.take(128) ?: Build.MODEL.trim().take(128).ifBlank { "Android phone" }

    @Volatile private var trusted = store.read()
    @Volatile private var active: Session? = null
    @Volatile private var state = ConnectionState(ConnectionStatus.DISCONNECTED, trusted?.peer?.name)

    private var running = false
    private var bluetoothMonitoring = false
    private var localPresence = PeerPresence.AWAKE
    private var pendingPairing: PendingPairing? = null
    private var dialer: TcpDialer? = null
    private var dialTimeout: ScheduledFuture<*>? = null
    private var bleDialer: BleDialer? = null
    private var bleTimeout: ScheduledFuture<*>? = null
    private var discovery: PeerDiscovery? = null
    private var discoveryStop: ScheduledFuture<*>? = null
    private var discovered = emptyList<Endpoint>()
    private var trustedDiscovery: AutoCloseable? = null
    private var trustedEndpoints = emptyList<Endpoint>()
    private var discoveredDuringDial = false
    private var retry: ScheduledFuture<*>? = null
    private var liveness: ScheduledFuture<*>? = null
    private var attempts = 0
    private var discoveryDeadline = 0L
    private val networkAddresses = mutableMapOf<Network, Set<InetAddress>>()

    private val networks = LocalNetworks(
        connectivity,
        onAvailable = { submit { networkAvailable() } },
        onAddresses = { network, addresses ->
            submit {
                val previous = networkAddresses.put(network, addresses)
                if (previous != null && previous != addresses) {
                    active?.takeIf {
                        it.link.usesNetwork(network, previous) && it.link.localAddress !in addresses
                    }?.let { lose(it, reconnect = true) }
                    networkAvailable()
                }
            }
        },
        onLost = ::networkLost,
    )
    private val bluetooth = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == BluetoothAdapter.ACTION_STATE_CHANGED) refreshBluetoothFallback()
        }
    }

    fun getPeer(): TrustedPeer? = trusted?.peer

    fun getState(): ConnectionState = state

    fun getBluetoothFallbackEnabled(): Boolean = preferences.getBoolean(BLUETOOTH_FALLBACK, false)

    fun setBluetoothFallbackEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(BLUETOOTH_FALLBACK, enabled).apply()
        refreshBluetoothFallback()
    }

    fun refreshBluetoothFallback() {
        submit {
            updateBluetoothMonitoring()
            if (!getBluetoothFallbackEnabled() || !BleDialer.available(app)) {
                val connecting = bleDialer != null
                stopBluetoothDial()
                active?.takeIf { it.link.transport == ConnectionTransport.BLUETOOTH }?.let {
                    lose(it, reconnect = true)
                }
                if (connecting && active == null && dialer == null && retry == null) {
                    publish(ConnectionStatus.DISCONNECTED)
                }
            } else if (running && active == null && dialer == null && retry == null) {
                startBluetoothDial()
            }
        }
    }

    fun start() {
        submit {
            if (running) return@submit
            startMonitoring()
            startRecovery()
        }
    }

    fun stop() {
        submit { stopInternal() }
    }

    fun pair(uri: String): Boolean {
        val ticket = PairingTicket.parse(uri) ?: return false
        return submit {
            startMonitoring()
            stopRecovery()
            stopTrustedDiscovery()
            stopBluetoothDial()
            active?.let { lose(it, reconnect = false) }
            pendingPairing = PendingPairing(ticket, elapsed() + TICKET_LIFETIME)
            startRecovery()
        }
    }

    fun reconnect() {
        submit {
            if (!running) startMonitoring()
            val session = active
            if ((session == null || session.link.transport == ConnectionTransport.BLUETOOTH) &&
                dialer == null && retry == null
            ) {
                startRecovery()
            }
            if (session != null) {
                cancelLiveness()
                probe(session, session.received, 0, recoverOnFailure = true)
            }
        }
    }

    fun disconnectPeer() {
        submit {
            pendingPairing = null
            stopRecovery()
            stopTrustedDiscovery()
            stopBluetoothDial()
            active?.let { lose(it, reconnect = false) }
            trusted = null
            val cleared = store.clear()
            publish(ConnectionStatus.DISCONNECTED, if (cleared) null else "Couldn’t remove saved pairing")
        }
    }

    fun setLocalPresence(presence: PeerPresence) {
        if (presence == PeerPresence.UNKNOWN) return
        submit {
            localPresence = presence
            active?.let { enqueue(it, presenceMessage(presence).toString().encodeToByteArray()) }
        }
    }

    /** App UI calls enqueue a bounded write. Calls off the main thread wait for the record to be written. */
    fun send(message: JSONObject): Boolean {
        val session = active ?: return false
        val type = message.opt("type")
        if (type !is String || type == "hello") return false
        if (session.link.transport == ConnectionTransport.BLUETOOTH && type !in bleMessageTypes) return false
        val bytes = message.toString()?.encodeToByteArray() ?: return false
        if (bytes.size !in 1..(session.link.frames.maximumRecordSize - SecureFrames.TAG_BYTES)) return false
        return if (Looper.myLooper() == Looper.getMainLooper()) enqueue(session, bytes) else write(session, bytes)
    }

    override fun close() {
        if (!disposed.compareAndSet(false, true)) return
        controller.execute {
            stopInternal()
            writer.shutdownNow()
            io.shutdownNow()
            controller.shutdown()
        }
    }

    private fun startMonitoring() {
        if (running) return
        running = true
        updateBluetoothMonitoring()
        networks.start()
    }

    private fun stopInternal() {
        running = false
        updateBluetoothMonitoring()
        networks.stop()
        networkAddresses.clear()
        pendingPairing = null
        stopRecovery()
        stopTrustedDiscovery()
        stopBluetoothDial()
        active?.let { lose(it, reconnect = false) }
        publish(ConnectionStatus.DISCONNECTED)
    }

    private fun updateBluetoothMonitoring() {
        val shouldMonitor = running && getBluetoothFallbackEnabled()
        if (shouldMonitor == bluetoothMonitoring) return
        if (!shouldMonitor) {
            runCatching { app.unregisterReceiver(bluetooth) }
            bluetoothMonitoring = false
            return
        }
        bluetoothMonitoring = runCatching {
            val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
            if (Build.VERSION.SDK_INT >= 33) {
                app.registerReceiver(bluetooth, filter, Context.RECEIVER_EXPORTED)
            } else {
                app.registerReceiver(bluetooth, filter)
            }
        }.isSuccess
    }

    private fun startBluetoothDial(): Boolean {
        if (!running || active != null || pendingPairing != null || bleDialer != null ||
            !getBluetoothFallbackEnabled() || !BleDialer.available(app)
        ) return false
        val record = trusted ?: return false
        val attempt = BleDialer(app, record.secret, localName)
        bleDialer = attempt
        publish(ConnectionStatus.CONNECTING)
        bleTimeout = controller.schedule({ bluetoothDialFinished(attempt, null) }, 25, TimeUnit.SECONDS)
        io.execute {
            val link = runCatching { attempt.connect() }.getOrNull()
            if (!submit { bluetoothDialFinished(attempt, link) }) link?.close()
        }
        return true
    }

    private fun bluetoothDialFinished(attempt: BleDialer, link: OpenLink?) {
        if (bleDialer !== attempt) {
            link?.close()
            return
        }
        stopBluetoothDial()
        if (active != null || pendingPairing != null || !getBluetoothFallbackEnabled()) {
            link?.close()
        } else if (link != null) {
            activate(link)
        } else if (dialer == null && retry == null) {
            publish(ConnectionStatus.DISCONNECTED)
        }
    }

    private fun stopBluetoothDial() {
        bleTimeout?.cancel(false)
        bleTimeout = null
        bleDialer?.close()
        bleDialer = null
    }

    private fun networkAvailable() {
        if (running && active?.link?.transport != ConnectionTransport.WIFI &&
            dialer == null && retry == null
        ) startRecovery()
    }

    private fun networkLost(network: Network) {
        submit {
            val removedAddresses = networkAddresses.remove(network).orEmpty()
            active?.takeIf { it.link.usesNetwork(network, removedAddresses) }
                ?.let { lose(it, reconnect = true) }
        }
    }

    private fun startRecovery() {
        stopRecovery()
        if (!running || active?.link?.transport == ConnectionTransport.WIFI) return
        val service = pendingPairing?.ticket?.service ?: trusted?.peer?.service ?: return
        if (pendingPairing != null || !startTrustedDiscovery()) startBoundedDiscovery(service)
        connect()
        if (networks.current().isEmpty()) startBluetoothDial()
    }

    private fun startTrustedDiscovery(ignoreCachedEndpoint: Boolean = false): Boolean {
        if (trustedDiscovery != null) return true
        if (Build.VERSION.SDK_INT < 34 || !running || pendingPairing != null ||
            active?.link?.transport == ConnectionTransport.WIFI) return false
        val peer = trusted?.peer ?: return false
        var ignoreCached = ignoreCachedEndpoint
        lateinit var observer: TrustedPeerDiscovery
        observer = TrustedPeerDiscovery(nsd, peer.service, changed = { endpoints ->
            submit {
                if (trustedDiscovery !== observer) return@submit
                val previous = trustedEndpoints
                trustedEndpoints = endpoints
                // A cached advertisement does not establish that a sleeping Mac has returned.
                val cached = ignoreCached && endpoints.any { it.host == peer.host && it.port == peer.port }
                ignoreCached = false
                if (cached || endpoints.none { it !in previous }) return@submit
                if (dialer != null) {
                    discoveredDuringDial = true
                } else {
                    startRecovery()
                }
            }
        }, failed = {
            submit {
                if (trustedDiscovery !== observer) return@submit
                stopTrustedDiscovery()
                if (dialer != null || retry != null) startBoundedDiscovery(peer.service)
            }
        })
        if (!observer.start()) return false
        trustedDiscovery = observer
        return true
    }

    private fun stopTrustedDiscovery() {
        trustedDiscovery?.close()
        trustedDiscovery = null
        trustedEndpoints = emptyList()
        discoveredDuringDial = false
    }

    private fun startBoundedDiscovery(service: String) {
        if (discovery != null) return
        lateinit var scanner: PeerDiscovery
        scanner = PeerDiscovery(nsd, wifi, service) { endpoints ->
            submit {
                if (discovery !== scanner || active?.link?.transport == ConnectionTransport.WIFI) return@submit
                val updated = (endpoints + discovered).distinct().take(8)
                if (updated == discovered) return@submit
                discovered = updated
                if (dialer == null) {
                    retry?.cancel(false)
                    retry = null
                    connect()
                }
            }
        }
        discovery = scanner
        discoveryDeadline = elapsed() + 10_000
        scanner.start()
        discoveryStop = controller.schedule({ scanner.stop() }, 12, TimeUnit.SECONDS)
    }

    private fun stopRecovery() {
        retry?.cancel(false)
        retry = null
        dialTimeout?.cancel(false)
        dialTimeout = null
        dialer?.close()
        dialer = null
        discovery?.stop()
        discoveryStop?.cancel(false)
        discoveryStop = null
        discovery = null
        discovered = emptyList()
        discoveryDeadline = 0
        discoveredDuringDial = false
        attempts = 0
    }

    private fun connect() {
        val pending = pendingPairing
        if (pending != null && elapsed() >= pending.deadline) {
            pairingFailed("Pairing code expired")
            return
        }
        val previous = trusted
        val ticket = pending?.ticket
        val secret = ticket?.secret ?: previous?.secret ?: return
        val endpoint = if (ticket != null) Endpoint(ticket.host, ticket.port)
            else previous?.peer?.let { Endpoint(it.host, it.port) } ?: return
        val service = ticket?.service ?: previous?.peer?.service ?: return
        val endpoints = trustedEndpoints + discovered + endpoint
        discoveredDuringDial = false
        attempts++
        if (active == null) publish(if (ticket == null) ConnectionStatus.CONNECTING else ConnectionStatus.PAIRING)
        val attempt = TcpDialer(networks, endpoints.distinct(), secret, localName)
        dialer = attempt
        dialTimeout = controller.schedule({
            attempt.close()
            dialFinished(attempt, null, service, secret)
        }, 12, TimeUnit.SECONDS)
        io.execute {
            val link = runCatching { attempt.connect() }.getOrNull()
            if (!submit { dialFinished(attempt, link, service, secret) }) link?.close()
        }
    }

    private fun dialFinished(attempt: TcpDialer, link: OpenLink?, service: String, secret: ByteArray) {
        if (dialer !== attempt) {
            link?.close()
            return
        }
        dialer = null
        dialTimeout?.cancel(false)
        dialTimeout = null
        if (link == null) {
            if (attempts >= 3 && discoveredDuringDial) {
                attempts = 0
                connect()
            } else if (attempts < 3) {
                retry = controller.schedule({
                    retry = null
                    connect()
                }, if (attempts == 1) 1L else 3L, TimeUnit.SECONDS)
            } else {
                val grace = discoveryDeadline - elapsed()
                if (grace > 0 && discovered.isEmpty()) {
                    retry = controller.schedule({ recoveryFailed() }, grace, TimeUnit.MILLISECONDS)
                } else {
                    recoveryFailed()
                }
            }
            return
        }

        val pairing = pendingPairing
        if (pairing != null && elapsed() >= pairing.deadline) {
            link.close()
            pairingFailed("Pairing code expired")
            return
        }

        val endpoint = requireNotNull(link.endpoint)
        val record = TrustedRecord(TrustedPeer(link.name, service, endpoint.host, endpoint.port), secret)
        val saved = if (pairing != null || record.peer != trusted?.peer) store.write(record) else true
        if (!saved && pairing != null) {
            link.close()
            pairingFailed("Couldn’t save pairing securely")
            return
        }
        if (saved) trusted = record
        pendingPairing = null
        stopRecovery()
        stopTrustedDiscovery()
        stopBluetoothDial()
        activate(link)
    }

    private fun activate(link: OpenLink) {
        val previous = active
        cancelLiveness()
        val session = Session(link)
        active = session
        previous?.link?.close()
        enqueue(session, presenceMessage(localPresence).toString().encodeToByteArray())
        publish(ConnectionStatus.CONNECTED)
        scheduleIdleCheck(session)
        main.post {
            submit { if (active === session) io.execute { read(session) } }
        }
    }

    private fun recoveryFailed() {
        if (pendingPairing != null) {
            pairingFailed("Couldn’t authenticate the Mac. Check Wi-Fi and open a fresh pairing code.")
        } else {
            stopRecovery()
            if (active == null && !startBluetoothDial() && bleDialer == null) {
                publish(ConnectionStatus.DISCONNECTED)
            }
        }
    }

    private fun pairingFailed(detail: String) {
        stopRecovery()
        pendingPairing = null
        publish(ConnectionStatus.DISCONNECTED, detail)
    }

    private fun read(session: Session) {
        try {
            while (active === session) {
                val message = session.link.frames.read()
                if (active !== session) return
                if (message.opt("type") == "hello") throw IOException("Unexpected hello")
                session.lastHeard = elapsed()
                session.lastSeenAt = System.currentTimeMillis()
                session.received++
                if (session.link.transport == ConnectionTransport.BLUETOOTH &&
                    message.optString("type") !in bleMessageTypes
                ) continue
                when (message.optString("type")) {
                    "ping" -> {
                        val pong = JSONObject().put("type", "pong")
                        (message.opt("id") as? String)?.let { pong.put("id", it) }
                        if (!enqueue(session, pong.toString().encodeToByteArray())) {
                            throw IOException("Could not queue a liveness response")
                        }
                    }
                    "pong" -> Unit
                    "presence" -> {
                        val presence = PeerPresence.entries.firstOrNull {
                            it != PeerPresence.UNKNOWN && it.wireName == message.opt("state")
                        } ?: throw IOException("Invalid presence")
                        submit { receivePresence(session, presence) }
                    }
                    else -> onMessage(message)
                }
            }
        } catch (_: Exception) {
            submit { lose(session, reconnect = true) }
        }
    }

    private fun receivePresence(session: Session, presence: PeerPresence) {
        if (active !== session) return
        session.presence = presence
        if (presence == PeerPresence.CLOSING) {
            lose(session, reconnect = true)
            return
        }
        publish(ConnectionStatus.CONNECTED)
        if (presence == PeerPresence.AWAKE) scheduleIdleCheck(session) else cancelLiveness()
    }

    private fun enqueue(session: Session, bytes: ByteArray): Boolean = try {
        writer.execute { write(session, bytes) }
        true
    } catch (_: RejectedExecutionException) {
        false
    }

    private fun write(session: Session, bytes: ByteArray): Boolean {
        if (active !== session) return false
        // Closing the link releases both a blocked socket write and any writer waiting behind it.
        val writing = AtomicBoolean(true)
        val timeout = try {
            controller.schedule({
                if (writing.compareAndSet(true, false)) lose(session, reconnect = true)
            }, WRITE_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (_: RejectedExecutionException) {
            return false
        }
        return try {
            session.link.frames.write(bytes)
            writing.compareAndSet(true, false)
        } catch (_: Exception) {
            submit { lose(session, reconnect = true) }
            false
        } finally {
            writing.set(false)
            timeout.cancel(false)
        }
    }

    private fun lose(session: Session, reconnect: Boolean) {
        if (active !== session) return
        active = null
        session.link.close()
        cancelLiveness()
        state = state.copy(lastSeenAtMillis = session.lastSeenAt)
        publish(ConnectionStatus.DISCONNECTED)
        if (reconnect && running && dialer == null && retry == null) {
            if (session.presence == PeerPresence.SLEEPING) startTrustedDiscovery(ignoreCachedEndpoint = true)
            else startRecovery()
        }
    }

    private fun scheduleIdleCheck(session: Session) {
        cancelLiveness()
        val remaining = (IDLE_BEFORE_PROBE - (elapsed() - session.lastHeard)).coerceAtLeast(1)
        liveness = controller.schedule({
            if (active !== session) return@schedule
            val lastHeard = session.lastHeard
            if (elapsed() - lastHeard >= IDLE_BEFORE_PROBE) {
                probe(session, session.received, 0)
            } else {
                scheduleIdleCheck(session)
            }
        }, remaining, TimeUnit.MILLISECONDS)
    }

    private fun probe(session: Session, received: Long, index: Int, recoverOnFailure: Boolean = false) {
        if (active !== session) return
        if (session.received != received) {
            if (session.presence != PeerPresence.SLEEPING && session.presence != PeerPresence.CLOSING) {
                scheduleIdleCheck(session)
            }
            return
        }
        if (index == 3) {
            lose(session, reconnect = false)
            if (recoverOnFailure && running && dialer == null && retry == null) startRecovery()
            else startTrustedDiscovery(ignoreCachedEndpoint = true)
            return
        }
        val ping = JSONObject().put("type", "ping").put("id", UUID.randomUUID().toString())
        enqueue(session, ping.toString().encodeToByteArray())
        liveness = controller.schedule({
            probe(session, received, index + 1, recoverOnFailure)
        }, 8, TimeUnit.SECONDS)
    }

    private fun cancelLiveness() {
        liveness?.cancel(false)
        liveness = null
    }

    private fun publish(status: ConnectionStatus, detail: String? = null) {
        val session = active
        val next = ConnectionState(
            status = status,
            peerName = session?.link?.name ?: trusted?.peer?.name,
            detail = detail,
            presence = session?.presence
                ?: state.presence.takeIf { trusted != null && it == PeerPresence.SLEEPING }
                ?: PeerPresence.UNKNOWN,
            lastSeenAtMillis = session?.lastSeenAt ?: state.lastSeenAtMillis.takeIf { trusted != null },
            transport = session?.link?.transport,
        )
        if (state == next) return
        state = next
        main.post { onState(next) }
    }

    private fun submit(task: () -> Unit): Boolean {
        if (disposed.get()) return false
        return try {
            controller.execute(task)
            true
        } catch (_: RejectedExecutionException) {
            false
        }
    }

    private data class PendingPairing(val ticket: PairingTicket, val deadline: Long)

    private class Session(val link: OpenLink) {
        @Volatile var lastHeard = elapsed()
        @Volatile var lastSeenAt = System.currentTimeMillis()
        @Volatile var received = 0L
        var presence = PeerPresence.UNKNOWN
    }

    private companion object {
        const val IDLE_BEFORE_PROBE = 30 * 60 * 1000L
        const val TICKET_LIFETIME = 3 * 60 * 1000L
        const val WRITE_TIMEOUT_SECONDS = 15L
        const val BLUETOOTH_FALLBACK = "bluetooth-fallback"
        fun elapsed() = SystemClock.elapsedRealtime()
        fun presenceMessage(presence: PeerPresence) =
            JSONObject().put("type", "presence").put("state", presence.wireName)
    }
}
