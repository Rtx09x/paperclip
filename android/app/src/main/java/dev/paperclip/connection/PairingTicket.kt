package dev.paperclip.connection

import android.util.Base64
import java.net.URI
import java.net.URLDecoder

data class TrustedPeer(val name: String, val service: String, val host: String, val port: Int)

class PairingTicket private constructor(
    val host: String,
    val port: Int,
    val service: String,
    internal val secret: ByteArray,
) {
    companion object {
        private val fields = setOf("v", "host", "port", "key", "service")
        private val keyPattern = Regex("[A-Za-z0-9_-]{43}")
        private val hostPattern = Regex("[A-Za-z0-9.:_%\\-]{1,253}")

        fun parse(value: String): PairingTicket? = runCatching {
            require(value.length <= 2048)
            val uri = URI(value)
            require(uri.scheme == "paperclip" && uri.rawAuthority == "pair")
            require(uri.rawPath.isNullOrEmpty() && uri.rawFragment == null)
            val parameters = mutableMapOf<String, String>()
            for (field in requireNotNull(uri.rawQuery).split('&')) {
                val pieces = field.split('=', limit = 2)
                require(pieces.size == 2 && pieces[0] in fields)
                val decoded = URLDecoder.decode(pieces[1].replace("+", "%2B"), "UTF-8")
                require(parameters.put(pieces[0], decoded) == null)
            }
            require(parameters.keys == fields && parameters["v"] == "1")
            val host = parameters.getValue("host").removeSurrounding("[", "]")
            val portText = parameters.getValue("port")
            val service = parameters.getValue("service")
            val keyText = parameters.getValue("key")
            require(hostPattern.matches(host))
            require(portText.length in 1..5 && portText.all { it in '0'..'9' })
            val port = portText.toInt()
            require(port in 1..65535)
            require(service.isNotBlank() && service.toByteArray(Charsets.UTF_8).size <= 63)
            require(service.none { it.isISOControl() || it == '\uFFFD' })
            require(keyPattern.matches(keyText))
            val key = Base64.decode(keyText, Base64.URL_SAFE or Base64.NO_WRAP)
            require(key.size == 32 && Base64.encodeToString(
                key, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
            ) == keyText)
            PairingTicket(host, port, service, key)
        }.getOrNull()
    }
}

internal data class TrustedRecord(val peer: TrustedPeer, val secret: ByteArray)
