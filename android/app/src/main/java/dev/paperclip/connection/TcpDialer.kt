package dev.paperclip.connection

import android.net.Network
import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

internal class TcpDialer(
    private val localNetworks: LocalNetworks,
    private val endpoints: List<Endpoint>,
    private val secret: ByteArray,
    private val localName: String,
    private val bluetoothHint: Endpoint? = null,
) : Closeable {
    private var closed = false
    private var socket: Socket? = null

    fun connect(): OpenLink? {
        val available = localNetworks.current()
        for (endpoint in endpoints) {
            // Android hotspot interfaces need not appear in ConnectivityManager's list.
            val routes = if (endpoint == bluetoothHint) listOf(null) + available
                else listOfNotNull(endpoint.network) + available + listOf(null)
            val networks = routes.distinct()
            for (network in networks) {
                if (isClosed()) return null
                val addresses = runCatching {
                    network?.getAllByName(endpoint.host) ?: InetAddress.getAllByName(endpoint.host)
                }.getOrNull() ?: continue
                for (address in addresses) {
                    if (isClosed()) return null
                    val link = runCatching { connect(network, address, endpoint.port) }.getOrNull()
                    if (link != null) return link
                }
            }
        }
        return null
    }

    private fun connect(network: Network?, address: InetAddress, port: Int): OpenLink {
        val candidate = network?.socketFactory?.createSocket() ?: Socket()
        synchronized(this) {
            if (closed) {
                candidate.close()
                throw IOException("Connection cancelled")
            }
            socket = candidate
        }
        try {
            candidate.tcpNoDelay = true
            candidate.soTimeout = 4_000
            candidate.connect(InetSocketAddress(address, port), 2_000)
            val (frames, peerName) = SecureFrames.connect(candidate, secret, localName)
            candidate.soTimeout = 0
            synchronized(this) {
                if (closed) throw IOException("Connection cancelled")
                socket = null
            }
            return OpenLink(
                frames, peerName, ConnectionTransport.WIFI, candidate,
                network, Endpoint(address.hostAddress ?: address.hostName, port), candidate.localAddress,
            )
        } catch (exception: Exception) {
            runCatching { candidate.close() }
            synchronized(this) { if (socket === candidate) socket = null }
            throw exception
        }
    }

    @Synchronized
    private fun isClosed() = closed

    @Synchronized
    override fun close() {
        closed = true
        runCatching { socket?.close() }
        socket = null
    }
}

internal class OpenLink(
    val frames: SecureFrames,
    val name: String,
    val transport: ConnectionTransport,
    private val underlying: Closeable,
    val network: Network? = null,
    val endpoint: Endpoint? = null,
    val localAddress: InetAddress? = null,
    val readRssi: (() -> Int?)? = null,
) : Closeable {
    fun usesNetwork(candidate: Network, addresses: Set<InetAddress>): Boolean =
        transport == ConnectionTransport.WIFI &&
            (network == candidate || (network == null && localAddress in addresses))

    override fun close() {
        runCatching { underlying.close() }
    }
}
