package dev.paperclip.connection

import android.net.Network
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.ext.SdkExtensions
import androidx.annotation.RequiresApi
import java.util.concurrent.atomic.AtomicBoolean

internal data class Endpoint(val host: String, val port: Int, val network: Network? = null)

private const val SERVICE_TYPE = "_paperclip._tcp"

@RequiresApi(34)
internal class TrustedPeerDiscovery(
    private val manager: NsdManager,
    private val service: String,
    private val changed: (List<Endpoint>, String?) -> Unit,
    private val failed: () -> Unit,
) : NsdManager.ServiceInfoCallback, AutoCloseable {
    private val endpoints = linkedMapOf<Network?, List<Endpoint>>()

    fun start(): Boolean = runCatching {
        val info = NsdServiceInfo().apply {
            serviceName = service
            serviceType = SERVICE_TYPE
        }
        manager.registerServiceInfoCallback(info, Runnable::run, this)
    }.isSuccess

    override fun close() {
        runCatching { manager.unregisterServiceInfoCallback(this) }
    }

    override fun onServiceUpdated(info: NsdServiceInfo) {
        if (info.port !in 1..65535) return
        val network = info.network
        val addresses = info.hostAddresses.mapNotNull { it.hostAddress }.map { Endpoint(it, info.port, network) }
        if (addresses.isEmpty()) return
        endpoints[network] = addresses
        changed(endpoints.values.flatten().distinct(), info.attributes["wake"]?.decodeToString())
    }

    override fun onServiceLost() {
        endpoints.clear()
        changed(emptyList(), null)
    }

    override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) = failed()

    override fun onServiceInfoCallbackUnregistered() = Unit
}

@Suppress("DEPRECATION")
internal class PeerDiscovery(
    private val manager: NsdManager,
    wifi: WifiManager,
    private val service: String,
    private val found: (List<Endpoint>) -> Unit,
) : NsdManager.DiscoveryListener {
    private val active = AtomicBoolean(true)
    private val resolving = AtomicBoolean(false)
    private val multicast = if (Build.VERSION.SDK_INT < 33 ||
        SdkExtensions.getExtensionVersion(Build.VERSION_CODES.TIRAMISU) < 7
    ) wifi.createMulticastLock("PaperClip discovery").apply { setReferenceCounted(false) } else null

    fun start() {
        runCatching { multicast?.acquire() }
        runCatching { manager.discoverServices("$SERVICE_TYPE.", NsdManager.PROTOCOL_DNS_SD, this) }
            .onFailure { stop() }
    }

    fun stop() {
        if (!active.getAndSet(false)) return
        runCatching { manager.stopServiceDiscovery(this) }
        runCatching { multicast?.takeIf { it.isHeld }?.release() }
    }

    override fun onServiceFound(info: NsdServiceInfo) {
        if (!info.serviceName.equals(service, ignoreCase = true) || !active.get() ||
            !resolving.compareAndSet(false, true)
        ) return
        runCatching {
            manager.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {
                    resolving.set(false)
                }

                override fun onServiceResolved(info: NsdServiceInfo) {
                    resolving.set(false)
                    if (!active.get() || info.port !in 1..65535) return
                    val addresses = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
                    val network = if (Build.VERSION.SDK_INT >= 33) info.network else null
                    val endpoints = addresses.mapNotNull { it.hostAddress }.map { Endpoint(it, info.port, network) }
                    if (endpoints.isNotEmpty()) found(endpoints)
                }
            })
        }.onFailure { resolving.set(false) }
    }

    override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) = stop()
    override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
    override fun onDiscoveryStarted(serviceType: String) {
        if (!active.get()) runCatching { manager.stopServiceDiscovery(this) }
    }

    override fun onDiscoveryStopped(serviceType: String) = Unit
    override fun onServiceLost(info: NsdServiceInfo) = Unit
}
