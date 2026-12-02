package dev.paperclip.features.transfer

import android.net.Uri
import org.json.JSONObject

enum class TransferDirection { INCOMING, OUTGOING }

enum class TransferStatus {
    PREPARING, QUEUED, AWAITING_ACCEPTANCE, TRANSFERRING, PAUSED,
    COMPLETED, REJECTED, CANCELED, FAILED
}

data class TransferEntry(
    val id: String,
    val name: String,
    val size: Long,
    val bytes: Long,
    val direction: TransferDirection,
    val status: TransferStatus,
    val uri: Uri? = null,
    val error: String? = null
)

internal class TransferRecord(
    var entry: TransferEntry,
    var approved: Boolean = false,
    var localPause: Boolean = false,
    var remotePause: Boolean = false,
    var offered: Boolean = false,
    var pendingCancellation: Boolean = false,
    var retired: Boolean = false,
    var outboxSource: Uri? = null,
    var sha256: String? = null,
    var destination: Uri? = null,
    var commitUri: Uri? = null,
    var commitName: String? = null,
    var photoRequestId: String? = null
) {
    var historyCleared = false
    var sentEnd = false
    var binaryChunks = false
    val id get() = entry.id
    val terminal get() = entry.status in terminalStatuses

    fun encode() = JSONObject().apply {
        put("id", id)
        put("name", entry.name)
        put("size", entry.size)
        put("bytes", entry.bytes)
        put("direction", entry.direction.name)
        put("status", entry.status.name)
        put("uri", entry.uri?.toString())
        put("error", entry.error)
        put("approved", approved)
        put("localPause", localPause)
        put("remotePause", remotePause)
        put("offered", offered)
        put("pendingCancellation", pendingCancellation)
        if (historyCleared) put("historyCleared", true)
        put("retired", retired)
        put("outboxSource", outboxSource?.toString())
        put("sha256", sha256)
        put("destination", destination?.toString())
        put("commitUri", commitUri?.toString())
        put("commitName", commitName)
        put("photoRequestId", photoRequestId)
    }

    companion object {
        private val terminalStatuses = setOf(
            TransferStatus.COMPLETED, TransferStatus.REJECTED, TransferStatus.CANCELED,
            TransferStatus.FAILED
        )

        fun decode(json: JSONObject) = with(json) {
            TransferRecord(
                TransferEntry(
                    id = getString("id"),
                    name = getString("name"),
                    size = getLong("size"),
                    bytes = getLong("bytes"),
                    direction = TransferDirection.valueOf(getString("direction")),
                    status = TransferStatus.valueOf(getString("status")),
                    uri = optionalString("uri")?.let(Uri::parse),
                    error = optionalString("error")
                ),
                approved = optBoolean("approved"),
                localPause = optBoolean("localPause"),
                remotePause = optBoolean("remotePause"),
                offered = optBoolean("offered"),
                pendingCancellation = optBoolean("pendingCancellation"),
                retired = optBoolean("retired"),
                outboxSource = optionalString("outboxSource")?.let(Uri::parse),
                sha256 = optionalString("sha256"),
                destination = optionalString("destination")?.let(Uri::parse),
                commitUri = optionalString("commitUri")?.let(Uri::parse),
                commitName = optionalString("commitName"),
                photoRequestId = optionalString("photoRequestId")
            ).apply { historyCleared = json.optBoolean("historyCleared") }
        }

        private fun JSONObject.optionalString(key: String) = opt(key) as? String
    }
}
