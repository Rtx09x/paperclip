package dev.paperclip.connection

import org.json.JSONObject

/** An address offered by the authenticated peer on its current Bluetooth session. */
internal class PeerLANHint {
    data class Address(val host: String, val port: Int)

    var address: Address? = null
        private set

    /** A repeated or malformed hint never restarts a dial. */
    fun update(value: Any?): Boolean {
        if (value == null || value == JSONObject.NULL) {
            address = null
            return false
        }
        val message = value as? JSONObject ?: return false
        val host = message.opt("host") as? String ?: return false
        val port = message.opt("port") as? Int ?: return false
        if (port !in 1..65535 || host.length !in 7..15) return false
        val parts = host.split('.')
        if (parts.size != 4) return false
        val octets = parts.map {
            if (it.isEmpty() || it.any { char -> char !in '0'..'9' } || it.length > 1 && it[0] == '0') return false
            it.toIntOrNull()?.takeIf { number -> number in 0..255 } ?: return false
        }
        // This is a local recovery hint, not a request to dial an Internet address.
        val local = when (octets[0]) {
            10 -> true
            172 -> octets[1] in 16..31
            192 -> octets[1] == 168
            169 -> octets[1] == 254
            else -> false
        }
        if (!local) return false
        val proposed = Address(host, port)
        if (address == proposed) return false
        address = proposed
        return true
    }
}
