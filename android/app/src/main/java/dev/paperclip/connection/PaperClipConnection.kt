package dev.paperclip.connection

import android.content.Context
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
import java.net.InetAddress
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
    val checking: Boolean = false,
)

/** State is delivered on the main thread. Messages are delivered in order on the socket reader. */
class PaperClipConnection(
    context: Context,
    private val onState: (ConnectionState) -> Unit,
    private val onMessage: (JSONObject) -> Unit,
) : AutoCloseable {
    private val app = context.applicationContext
    private val store = TrustedPeerStore(app)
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
    @Volatile private var active: LinkSession? = null
    @Volatile private var state = ConnectionState(ConnectionStatus.DISCONNECTED, trusted?.peer?.name)

    private var running = false
    private var localPresence = PeerPresence.AWAKE
    private var pendingPairing: PendingPairing? = null
    private var dialer: TcpDialer? = null
    private var dialTimeout: ScheduledFuture<*>? = null
    private var proximityRequested = false
    private var proximity: ProximitySampling? = null
    private var proximityRetry: ScheduledFuture<*>? = null
    private var discovery: PeerDiscovery? = null
    private var discoveryStop: ScheduledFuture<*>? = null
    private var discovered = emptyList<Endpoint>()
    private var trustedDiscovery: AutoCloseable? = null
    private var trustedEndpoints = emptyList<Endpoint>()
    private var discoveredDuringDial = false
    private var retry: ScheduledFuture<*>? = null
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
    private val bluetooth = BluetoothFallback(
        app, controller, io, ::submit, ::refreshBluetoothFallback, ::bluetoothDialFinished,
    )

    fun getPeer(): TrustedPeer? = trusted?.peer

    fun getState(): ConnectionState = state

    fun getBluetoothFallbackEnabled(): Boolean = bluetooth.enabled

    fun setBluetoothFallbackEnabled(enabled: Boolean) {
        bluetooth.enabled = enabled
        refreshBluetoothFallback()
    }

    fun refreshBluetoothFallback() {
        submit {
            bluetooth.updateMonitoring(running)
            if (!bluetooth.available) {
                val connecting = bluetooth.dialing
                bluetooth.stopDial()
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
            bluetooth.stopDial()
            setProximityRequested(false)
            active?.let { lose(it, reconnect = false) }
            pendingPairing = PendingPairing(ticket, elapsed() + TICKET_LIFETIME)
            startRecovery()
        }
    }

    fun reconnect(manual: Boolean = false) {
        submit {
            if (!running) startMonitoring()
            val session = active
            if ((session == null || session.link.transport == ConnectionTransport.BLUETOOTH) &&
                dialer == null && retry == null
            ) {
                startRecovery()
            }
            if (session != null) {
                if (manual) {
                    session.manuallyChecking = true
                    publish(ConnectionStatus.CONNECTED)
                }
                session.checkNow(recoverOnFailure = true)
            }
        }
    }

    fun disconnectPeer() {
        submit {
            pendingPairing = null
            stopRecovery()
            stopTrustedDiscovery()
            bluetooth.stopDial()
            setProximityRequested(false)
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
            active?.sendPresence(presence)
        }
    }

    fun send(message: JSONObject): Boolean = active?.send(message) == true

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
        bluetooth.updateMonitoring(running)
        networks.start()
    }

    private fun stopInternal() {
        running = false
        bluetooth.updateMonitoring(running)
        networks.stop()
        networkAddresses.clear()
        pendingPairing = null
        stopRecovery()
        stopTrustedDiscovery()
        bluetooth.stopDial()
        setProximityRequested(false)
        active?.let { lose(it, reconnect = false) }
        publish(ConnectionStatus.DISCONNECTED)
    }

    private fun startBluetoothDial(): Boolean {
        if (!running || active != null || pendingPairing != null || bluetooth.dialing || !bluetooth.available) return false
        val record = trusted ?: return false
        setProximityRequested(false)
        publish(ConnectionStatus.CONNECTING)
        bluetooth.dial(record.secret, localName)
        return true
    }

    private fun bluetoothDialFinished(link: OpenLink?) {
        if (active != null || pendingPairing != null || !bluetooth.enabled) {
            link?.close()
        } else if (link != null) {
            activate(link)
        } else if (dialer == null && retry == null) {
            publish(ConnectionStatus.DISCONNECTED)
        }
    }

    private fun setProximityRequested(enabled: Boolean) {
        proximityRequested = enabled
        if (enabled) {
            startProximitySampling()
        } else {
            proximityRetry?.cancel(false)
            proximityRetry = null
            proximity?.close()
            proximity = null
        }
    }

    private fun startProximitySampling() {
        val session = active ?: return
        if (!running || !proximityRequested || proximity != null || proximityRetry != null) return
        val dialer = if (session.link.transport == ConnectionTransport.WIFI) {
            val record = trusted ?: return
            BleDialer(app, record.secret, localName, purpose = "proximity")
        } else null
        val sampling = ProximitySampling(dialer)
        proximity = sampling
        io.execute {
            sampling.run(session)
            submit {
                if (proximity !== sampling) return@submit
                proximity = null
                if (proximityRequested) {
                    proximityRetry = controller.schedule({
                        proximityRetry = null
                        startProximitySampling()
                    }, if (BleDialer.available(app)) 10 else 30, TimeUnit.SECONDS)
                }
            }
        }
    }

    private fun networkAvailable() {
        if (!running) return
        val session = active
        if (session?.link?.transport == ConnectionTransport.WIFI) {
            if (!session.probing && session.presence == PeerPresence.AWAKE) {
                session.checkNow(intervalSeconds = 2)
            }
        } else if (dialer == null && retry == null) {
            startRecovery()
        }
    }

    private fun networkLost(network: Network) {
        submit {
            val removedAddresses = networkAddresses.remove(network).orEmpty()
            active?.takeIf { it.link.usesNetwork(network, removedAddresses) }
                ?.let { lose(it, reconnect = true) }
        }
    }

    private fun startRecovery(tryBluetooth: Boolean = false) {
        stopRecovery()
        if (!running || active?.link?.transport == ConnectionTransport.WIFI) return
        val service = pendingPairing?.ticket?.service ?: trusted?.peer?.service ?: return
        if (pendingPairing != null || !startTrustedDiscovery()) startBoundedDiscovery(service)
        connect()
        if (tryBluetooth || networks.current().isEmpty()) startBluetoothDial()
    }

    private fun startTrustedDiscovery(ignoreCachedEndpoint: Boolean = false, sleepingWakeID: String? = null): Boolean {
        if (trustedDiscovery != null) return true
        if (Build.VERSION.SDK_INT < 34 || !running || pendingPairing != null ||
            active?.link?.transport == ConnectionTransport.WIFI) return false
        val peer = trusted?.peer ?: return false
        var awaitingWake = ignoreCachedEndpoint
        lateinit var observer: TrustedPeerDiscovery
        observer = TrustedPeerDiscovery(nsd, peer.service, changed = { endpoints, wakeID ->
            submit {
                if (trustedDiscovery !== observer) return@submit
                val previous = trustedEndpoints
                trustedEndpoints = endpoints
                // A cached advertisement does not establish that a sleeping Mac has returned.
                val newWake = awaitingWake && sleepingWakeID != null && wakeID != null && wakeID != sleepingWakeID
                if (awaitingWake && !newWake && endpoints.any { it.host == peer.host && it.port == peer.port }) {
                    // Older Macs have no wake ID. Wait for their next discovery change.
                    if (sleepingWakeID == null || wakeID == null) awaitingWake = false
                    return@submit
                }
                awaitingWake = false
                if (!newWake && endpoints.none { it !in previous }) return@submit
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
        val bluetoothHint = active?.lanHint?.address?.let { Endpoint(it.host, it.port) }
        val endpoints = listOfNotNull(bluetoothHint) + trustedEndpoints + discovered + endpoint
        discoveredDuringDial = false
        attempts++
        if (active == null) publish(if (ticket == null) ConnectionStatus.CONNECTING else ConnectionStatus.PAIRING)
        val attempt = TcpDialer(networks, endpoints.distinct(), secret, localName, bluetoothHint)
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
            if (attempts == 1 && pendingPairing == null && discovery == null && trustedEndpoints.isEmpty()) {
                startBoundedDiscovery(service)
            }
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
        bluetooth.stopDial()
        activate(link)
    }

    private fun activate(link: OpenLink) {
        setProximityRequested(false)
        val previous = active
        val session = LinkSession(
            link, controller, writer, ::submit, { active === it },
            onMessage = onMessage,
            onProximity = ::setProximityRequested,
            onPresence = ::receivePresence,
            onLost = { lose(it, reconnect = true) },
            onProbeFailed = ::probeFailed,
            onCheckFinished = { publish(ConnectionStatus.CONNECTED) },
        )
        active = session
        previous?.close()
        session.sendPresence(localPresence)
        publish(ConnectionStatus.CONNECTED)
        session.scheduleIdleCheck()
        main.post {
            submit { if (active === session) io.execute(session::read) }
        }
    }

    private fun recoveryFailed() {
        if (pendingPairing != null) {
            pairingFailed("Couldn’t authenticate the Mac. Check Wi-Fi and open a fresh pairing code.")
        } else {
            stopRecovery()
            if (active == null && !startBluetoothDial() && !bluetooth.dialing) {
                publish(ConnectionStatus.DISCONNECTED)
            }
        }
    }

    private fun pairingFailed(detail: String) {
        stopRecovery()
        pendingPairing = null
        publish(ConnectionStatus.DISCONNECTED, detail)
    }

    private fun receivePresence(session: LinkSession, presence: PeerPresence, message: JSONObject) {
        if (active !== session) return
        session.presence = presence
        session.wakeID = message.opt("wake") as? String
        if (presence == PeerPresence.CLOSING || presence == PeerPresence.SLEEPING) setProximityRequested(false)
        if (presence == PeerPresence.CLOSING) {
            lose(session, reconnect = true)
            return
        }
        publish(ConnectionStatus.CONNECTED)
        session.updateLiveness()
        if (session.link.transport == ConnectionTransport.BLUETOOTH &&
            session.lanHint.update(message.opt("lan").takeIf { presence == PeerPresence.AWAKE })
        ) startRecovery()
    }

    private fun lose(session: LinkSession, reconnect: Boolean) {
        if (active !== session) return
        setProximityRequested(false)
        active = null
        session.close()
        state = state.copy(lastSeenAtMillis = session.lastSeenAt, presence = session.presence)
        publish(ConnectionStatus.DISCONNECTED)
        if (reconnect && running && dialer == null && retry == null) {
            if (session.presence == PeerPresence.SLEEPING) startTrustedDiscovery(ignoreCachedEndpoint = true, sleepingWakeID = session.wakeID)
            else startRecovery(tryBluetooth = session.link.transport == ConnectionTransport.WIFI)
        }
    }

    private fun probeFailed(session: LinkSession, recoverOnFailure: Boolean) {
        lose(session, reconnect = false)
        if ((recoverOnFailure || session.presence != PeerPresence.SLEEPING) && running && dialer == null && retry == null) {
            startRecovery(tryBluetooth = session.link.transport == ConnectionTransport.WIFI)
        } else {
            startTrustedDiscovery(ignoreCachedEndpoint = true, sleepingWakeID = session.wakeID)
        }
    }

    private fun publish(status: ConnectionStatus, detail: String? = null) {
        val session = active
        val next = ConnectionState(
            status = status,
            peerName = session?.link?.name ?: trusted?.peer?.name,
            detail = detail,
            presence = session?.presence
                ?: state.presence.takeIf {
                    trusted != null && (it == PeerPresence.SLEEPING || it == PeerPresence.CLOSING)
                }
                ?: PeerPresence.UNKNOWN,
            lastSeenAtMillis = session?.lastSeenAt ?: state.lastSeenAtMillis.takeIf { trusted != null },
            transport = session?.link?.transport,
            checking = session?.manuallyChecking == true,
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

    private companion object {
        const val TICKET_LIFETIME = 3 * 60 * 1000L
        fun elapsed() = SystemClock.elapsedRealtime()
    }
}
