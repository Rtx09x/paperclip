package dev.paperclip.connection

import org.json.JSONObject
import java.util.Base64

internal const val BLE_RECORD_MAX = 8192

/** Reassembles one bounded feature message split across authenticated Bluetooth records. */
internal class BluetoothPayloads {
    private var bytes: ByteArray? = null
    private var received = 0

    fun accept(packet: JSONObject): JSONObject? {
        val size = packet.opt("size") as? Int
        val offset = packet.opt("offset") as? Int
        val encoded = packet.opt("data") as? String
        if (size == null || size !in (BLE_RECORD_MAX - SecureFrames.TAG_BYTES + 1)..MAX_SIZE ||
            offset == null || offset !in 0 until size || encoded == null
        ) return discard()
        val length = minOf(CHUNK_SIZE, size - offset)
        if (encoded.length != ((length + 2) / 3) * 4) return discard()
        val data = runCatching { Base64.getDecoder().decode(encoded) }.getOrNull()
        if (data == null || data.size != length) return discard()

        if (offset == 0) {
            bytes = ByteArray(size)
            received = 0
        }
        val payload = bytes ?: return null
        if (payload.size != size || offset != received) return discard()
        data.copyInto(payload, offset)
        received += length
        if (received < size) return null
        discard()
        return runCatching { SecureFrames.decodeJson(payload) }.getOrNull()
            ?.takeIf { it.optString("type") in fragmentTypes }
    }

    private fun discard(): JSONObject? {
        bytes = null
        received = 0
        return null
    }

    companion object {
        const val TYPE = "blePayload"
        const val MAX_SIZE = SecureFrames.MAX_RECORD
        const val CHUNK_SIZE = 6000
        val fragmentTypes = setOf("clipboard", "photoResult", "mediaState")

        fun chunk(bytes: ByteArray, offset: Int): ByteArray {
            val length = minOf(CHUNK_SIZE, bytes.size - offset)
            val encoded = Base64.getEncoder().encodeToString(bytes.copyOfRange(offset, offset + length))
            // Base64 is JSON-safe. Writing it directly avoids optional slash escaping consuming record space.
            return """{"type":"$TYPE","size":${bytes.size},"offset":$offset,"data":"$encoded"}""".encodeToByteArray()
        }
    }
}
