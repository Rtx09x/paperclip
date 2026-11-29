package dev.paperclip.connection

import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import java.net.InetAddress

internal class LocalNetworks(
    private val connectivity: ConnectivityManager,
    private val onAvailable: () -> Unit,
    private val onAddresses: (Network, Set<InetAddress>) -> Unit,
    private val onLost: (Network) -> Unit,
) {
    private val registrations = mutableListOf<ConnectivityManager.NetworkCallback>()
    private val observed = mutableMapOf<Network, MutableSet<ConnectivityManager.NetworkCallback>>()

    fun start() {
        register(
            NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
                .build(),
        )
        if (Build.VERSION.SDK_INT >= 35) {
            register(
                NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_LOCAL_NETWORK)
                    .build(),
            )
        }
    }

    fun stop() {
        registrations.forEach { runCatching { connectivity.unregisterNetworkCallback(it) } }
        registrations.clear()
        synchronized(observed) { observed.clear() }
    }

    @Suppress("DEPRECATION")
    fun current(): List<Network> = connectivity.allNetworks.filter { network ->
        val capabilities = connectivity.getNetworkCapabilities(network) ?: return@filter false
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
            (Build.VERSION.SDK_INT >= 35 && capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_LOCAL_NETWORK))
    }

    private fun register(request: NetworkRequest) {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val first = synchronized(observed) {
                    val sources = observed.getOrPut(network) { mutableSetOf() }
                    sources.add(this)
                    sources.size == 1
                }
                if (first) this@LocalNetworks.onAvailable()
            }

            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                onAddresses(network, properties.linkAddresses.map { it.address }.toSet())
            }

            override fun onLost(network: Network) {
                val last = synchronized(observed) {
                    val sources = observed[network] ?: return
                    sources.remove(this)
                    if (sources.isEmpty()) {
                        observed.remove(network)
                        true
                    } else false
                }
                if (last) this@LocalNetworks.onLost(network)
            }
        }
        runCatching { connectivity.registerNetworkCallback(request, callback) }
            .onSuccess { registrations.add(callback) }
    }
}
