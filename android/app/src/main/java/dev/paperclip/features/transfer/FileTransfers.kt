package dev.paperclip.features.transfer

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import dev.paperclip.connection.SecureFrames
import java.io.IOException
import java.io.RandomAccessFile
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONObject

class FileTransfers(context: Context, private val send: (JSONObject) -> Boolean) {
    private val app = context.applicationContext
    private val store = TransferStorage(app)
    private val main = Handler(Looper.getMainLooper())
    private val owner = Executors.newSingleThreadExecutor()
    private val preparation = Executors.newSingleThreadExecutor()
    private val sender = Executors.newSingleThreadExecutor()
    private val finishing = Executors.newSingleThreadExecutor()
    private val received = Semaphore(8)
    private val generation = AtomicLong()
    private val connectedSignal = AtomicBoolean()
    private val peerEpoch = AtomicLong()
    private val ignorePeer = AtomicBoolean()
    private val notificationPending = AtomicBoolean()
    private val records = LinkedHashMap<String, TransferRecord>()
    private val preparing = mutableMapOf<String, AtomicBoolean>()
    private val finalizing = mutableMapOf<String, AtomicBoolean>()
    private val outbox = TransferOutbox(app.contentResolver, store, main, ::scanOutbox)
    private var connected = false
    private var writing = false
    private var lastProgressUpdate = 0L

    @Volatile private var closed = false
    @Volatile var entries: List<TransferEntry> = emptyList()
        private set
    @Volatile var onChanged: (() -> Unit)? = null
    @Volatile private var automatic = true
    @Volatile private var folder: Uri? = null
    @Volatile private var watchOutbox = false
    private val notifyChanges = Runnable {
        notificationPending.set(false)
        if (!closed) onChanged?.invoke()
    }

    var autoAccept: Boolean
        get() = automatic
        set(value) { enqueue { automatic = value; changed() } }

    var receiveFolder: Uri?
        get() = folder
        set(value) {
            enqueue {
                folder = value
                changed()
                refreshOutbox()
            }
        }

    var watchSendFolder: Boolean
        get() = watchOutbox
        set(value) {
            enqueue {
                watchOutbox = value
                changed()
                refreshOutbox()
            }
        }

    init {
        enqueue {
            val json = try {
                store.restore()
            } catch (error: Exception) {
                android.util.Log.w("PaperClipTransfers", "Unable to read transfer history", error)
                return@enqueue
            }
            automatic = json.optBoolean("autoAccept", true)
            watchOutbox = json.optBoolean("watchSendFolder")
            folder = (json.opt("receiveFolder") as? String)?.let(Uri::parse)
            val history = json.optJSONArray("history") ?: JSONArray()
            for (index in 0 until history.length()) {
                val record = runCatching { TransferRecord.decode(history.getJSONObject(index)) }.getOrNull() ?: continue
                if (!transferIdPattern.matches(record.id)) continue
                records[record.id] = record
            }
            outbox.restore(json.optJSONObject("outbox") ?: JSONObject())
            records.values.toList().forEach(::restore)
            changed()
            store.cleanOrphans(records.values.filterNot(TransferRecord::terminal).mapTo(HashSet()) { it.id })
            refreshOutbox()
        }
    }

    fun share(uri: Uri, photoRequestId: String? = null) { enqueue { prepare(uri, photoRequestId = photoRequestId) } }
    fun scanOutbox() { enqueue { refreshOutbox() } }

    fun onMessage(message: JSONObject): Boolean {
        if (message.optString("type") !in FILE_TYPES) return false
        if (closed || ignorePeer.get()) return true
        val peer = peerEpoch.get()
        // The link calls this on its reader, so socket backpressure bounds queued file data.
        if (Looper.myLooper() == main.looper) {
            check(received.tryAcquire()) { "Transfer frames must be routed from the connection reader" }
        } else {
            try {
                received.acquire()
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return true
            }
        }
        if (!enqueue {
            try {
                if (!ignorePeer.get() && peer == peerEpoch.get()) receive(message)
            } finally {
                received.release()
            }
        }) received.release()
        return true
    }

    fun connectionChanged(isConnected: Boolean) {
        if (connectedSignal.getAndSet(isConnected) == isConnected) return
        generation.incrementAndGet()
        if (isConnected) ignorePeer.set(false)
        enqueue {
            connected = isConnected
            records.values.toList().forEach { record ->
                if (isConnected && record.pendingCancellation) sendCancellation(record)
                if (record.terminal || record.entry.status == TransferStatus.PREPARING || record.localPause) return@forEach
                if (isConnected && record.entry.direction == TransferDirection.OUTGOING) {
                    offer(record)
                } else if (!isConnected && record.entry.status == TransferStatus.TRANSFERRING && record.id !in finalizing) {
                    record.status(TransferStatus.QUEUED)
                }
            }
            changed()
            if (isConnected) refreshOutbox()
        }
    }

    fun clearHistory(ids: Set<String>) {
        enqueue {
            // Keep bounded protocol receipts so a reconnect cannot deliver the same file twice.
            ids.forEach { id -> records[id]?.takeIf { it.terminal }?.historyCleared = true }
            changed()
        }
    }

    fun forgetPeer() {
        ignorePeer.set(true)
        peerEpoch.incrementAndGet()
        generation.incrementAndGet()
        connectedSignal.set(false)
        enqueue {
            connected = false
            val previous = records.values.toList()
            for (record in previous) {
                record.retired = true
                record.pendingCancellation = false
                if (!record.terminal) end(record, TransferStatus.CANCELED)
            }
            changed()
        }
    }

    fun accept(id: String) { enqueue { records[id]?.let(::approve) } }

    fun reject(id: String) {
        enqueue {
            val record = records[id] ?: return@enqueue
            if (record.entry.direction == TransferDirection.INCOMING && !record.approved && !record.terminal) {
                end(record, TransferStatus.REJECTED, "fileReject")
            }
        }
    }

    fun pause(id: String) {
        enqueue {
            val record = records[id] ?: return@enqueue
            if (record.terminal || record.entry.status == TransferStatus.PREPARING ||
                (record.entry.direction == TransferDirection.INCOMING && !record.approved)) return@enqueue
            record.localPause = true
            stopFinalizing(record)
            record.status(TransferStatus.PAUSED)
            if (record.offered || record.approved) transmit("filePause", id)
            changed()
        }
    }

    fun resume(id: String) {
        enqueue {
            val record = records[id] ?: return@enqueue
            if (record.entry.status != TransferStatus.PAUSED && record.entry.status != TransferStatus.QUEUED) return@enqueue
            record.localPause = false
            // The receiving end always chooses the next offset.
            if (record.entry.direction == TransferDirection.OUTGOING) offer(record) else if (record.approved) approve(record)
            changed()
        }
    }

    fun cancel(id: String) {
        enqueue {
            val record = records[id] ?: return@enqueue
            if (!record.terminal) {
                record.pendingCancellation = record.offered || record.entry.direction == TransferDirection.INCOMING
                end(record, TransferStatus.CANCELED)
                if (record.pendingCancellation) sendCancellation(record)
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        onChanged = null
        owner.execute {
            preparing.values.forEach { it.set(true) }
            preparation.shutdownNow()
            sender.shutdownNow()
            finishing.shutdownNow()
            outbox.close()
        }
        owner.shutdown()
    }

    private fun prepare(uri: Uri, signature: String? = null, photoRequestId: String? = null): Boolean {
        if (records.values.count { !it.terminal } >= 64) return false
        val id = UUID.randomUUID().toString()
        val record = TransferRecord(TransferEntry(id, "Shared file", 0, 0, TransferDirection.OUTGOING, TransferStatus.PREPARING))
        record.photoRequestId = photoRequestId
        records[id] = record
        if (signature != null) {
            outbox.mark(uri, signature)
            record.outboxSource = uri
        }
        val canceled = AtomicBoolean()
        preparing[id] = canceled
        changed()
        preparation.execute {
            val result = runCatching {
                val file = store.prepare(id, uri) { canceled.get() || closed }
                if (signature != null && store.outboxSignature(uri) != signature) throw OutboxStillWriting()
                file
            }
            val retained = enqueue {
                preparing.remove(id)
                if (record.terminal) {
                    store.removeStage(id)
                    return@enqueue
                }
                result.fold({ file ->
                    record.entry = record.entry.copy(name = file.name, size = file.size, status = TransferStatus.QUEUED)
                    record.sha256 = file.sha256
                    record.outboxSource = null
                    changed()
                    offer(record)
                    changed()
                }, { error ->
                    if (error is OutboxStillWriting) {
                        outbox.forget(uri)
                        records.remove(id)
                        store.removeStage(id)
                        changed()
                        refreshOutbox()
                    } else end(record, TransferStatus.FAILED, error = errorMessage(error))
                })
            }
            if (!retained) store.removeStage(id)
        }
        return true
    }

    private fun receive(message: JSONObject) {
        val id = message.opt("id") as? String ?: return
        if (!transferIdPattern.matches(id)) return
        val type = message.optString("type")
        if (type == "fileOffer") {
            incomingOffer(id, message)
            return
        }
        val record = records[id]?.takeUnless { it.retired } ?: return
        val incoming = record.entry.direction == TransferDirection.INCOMING
        if (record.terminal) {
            if (type == "fileEnd" && incoming && record.entry.status == TransferStatus.COMPLETED &&
                message.opt("sha256") == record.sha256) acknowledgeCompletion(record)
            return
        }
        when (type) {
            "fileAccept" -> if (!incoming) acceptFromPeer(record, message)
            "fileReject" -> if (!incoming && record.offered) end(record, TransferStatus.REJECTED)
            "fileChunk" -> if (incoming) receiveChunk(record, message)
            "fileEnd" -> if (incoming) finishReceiving(record, message)
            "fileComplete" -> if (!incoming && record.offered) {
                record.entry = record.entry.copy(status = TransferStatus.COMPLETED, bytes = record.entry.size)
                record.photoRequestId = null
                changed()
                store.removeStage(id)
                if (watchOutbox) outbox.schedule()
            }
            "fileCancel" -> if (incoming || record.offered) end(record, TransferStatus.CANCELED)
            "filePause" -> if ((incoming && record.approved) || (!incoming && record.offered)) {
                record.remotePause = true
                stopFinalizing(record)
                record.status(TransferStatus.PAUSED)
                changed()
            }
        }
    }

    private fun incomingOffer(id: String, message: JSONObject) {
        val name = message.opt("name") as? String ?: return
        val size = message.exactCount("size")
        if (name.length !in 1..1024 || size == null) {
            transmit("fileReject", id)
            return
        }
        val normalized = safeFilename(name)
        val existing = records[id]
        if (existing != null) {
            if (existing.retired || existing.entry.direction != TransferDirection.INCOMING ||
                existing.entry.name != normalized || existing.entry.size != size) {
                transmit("fileReject", id)
                return
            }
            if (existing.entry.status != TransferStatus.TRANSFERRING) {
                existing.binaryChunks = message.opt("binaryChunks") == true
            }
            when (existing.entry.status) {
                TransferStatus.COMPLETED -> acknowledgeCompletion(existing)
                TransferStatus.CANCELED, TransferStatus.FAILED -> transmit("fileCancel", id)
                TransferStatus.REJECTED -> transmit("fileReject", id)
                else -> when {
                    existing.localPause -> transmit("filePause", id)
                    existing.approved || automatic -> approve(existing)
                    else -> Unit
                }
            }
            return
        }
        if (records.values.count { !it.terminal } >= 64 || !store.canStage(size)) {
            transmit("fileReject", id)
            return
        }
        val record = TransferRecord(TransferEntry(id, normalized, size, 0, TransferDirection.INCOMING,
            TransferStatus.AWAITING_ACCEPTANCE))
        record.binaryChunks = message.opt("binaryChunks") == true
        records[id] = record
        changed()
        if (automatic) approve(record)
    }

    private fun approve(record: TransferRecord) {
        if (record.terminal || record.entry.direction != TransferDirection.INCOMING || record.localPause ||
            record.id in finalizing) return
        try {
            if (!record.approved) {
                record.destination = folder
                if (folder == null && android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.Q) {
                    throw IOException("Choose a download folder first")
                }
                store.append(record.id, 0, byteArrayOf())
                record.approved = true
            }
            record.remotePause = false
            val offset = store.length(record.id)
            record.entry = record.entry.copy(bytes = offset, status = TransferStatus.TRANSFERRING)
            changed()
            if (!transmit("fileAccept", record.id) {
                put("offset", offset)
                if (record.binaryChunks) put("binaryChunks", true)
            }) {
                record.status(TransferStatus.QUEUED)
                changed()
            }
        } catch (error: Exception) {
            end(record, TransferStatus.FAILED, "fileCancel", errorMessage(error))
        }
    }

    private fun offer(record: TransferRecord) {
        if (record.localPause || record.terminal) return
        val entry = record.entry
        record.status(if (connected) TransferStatus.AWAITING_ACCEPTANCE else TransferStatus.QUEUED)
        if (!connected) return
        record.offered = true
        record.sentEnd = false
        if (!transmit("fileOffer", record.id) {
            put("name", entry.name)
            put("size", entry.size)
            put("binaryChunks", true)
            record.photoRequestId?.let { put("photoRequestId", it) }
        }) {
            record.status(TransferStatus.QUEUED)
        }
    }

    private fun acceptFromPeer(record: TransferRecord, message: JSONObject) {
        if (record.localPause || !record.offered) return
        val offset = message.exactCount("offset")
        if (offset == null || offset > record.entry.size) {
            end(record, TransferStatus.FAILED, "fileCancel", "The peer requested an invalid resume offset")
            return
        }
        if (record.entry.status == TransferStatus.TRANSFERRING && !record.sentEnd && offset <= record.entry.bytes) return
        record.sentEnd = false
        record.binaryChunks = message.opt("binaryChunks") == true
        record.remotePause = false
        record.entry = record.entry.copy(bytes = offset, status = TransferStatus.TRANSFERRING)
        changed()
        pump()
    }

    private fun pump() {
        if (writing) return
        val record = records.values.firstOrNull {
            it.entry.direction == TransferDirection.OUTGOING && it.entry.status == TransferStatus.TRANSFERRING && !it.sentEnd
        } ?: return
        val entry = record.entry
        val session = generation.get()
        val binary = record.binaryChunks
        val chunkSize = if (binary) SecureFrames.BINARY_CHUNK_SIZE else FILE_CHUNK_SIZE
        writing = true
        sender.execute {
            val result = runCatching {
                val remaining = entry.size - entry.bytes
                val count = minOf(chunkSize.toLong(), remaining).toInt()
                if (generation.get() != session || closed) return@runCatching null
                if (count == 0) {
                    val hash = requireNotNull(record.sha256)
                    if (transmit("fileEnd", entry.id) { put("sha256", hash) }) 0 else null
                } else {
                    val data = ByteArray(count)
                    RandomAccessFile(store.stage(entry.id), "r").use {
                        it.seek(entry.bytes)
                        it.readFully(data)
                    }
                    if (generation.get() == session && !closed && transmit("fileChunk", entry.id) {
                        put("offset", entry.bytes)
                        put("data", if (binary) data else Base64.encodeToString(data, Base64.NO_WRAP))
                    }) count else null
                }
            }
            enqueue {
                writing = false
                if (record.entry === entry && generation.get() == session) {
                    result.fold({ count ->
                        when (count) {
                            null -> { record.status(TransferStatus.QUEUED); changed() }
                            0 -> {
                                record.sentEnd = true
                                changed()
                            }
                            else -> {
                                record.entry = entry.copy(bytes = entry.bytes + count)
                                publishProgress()
                            }
                        }
                    }, { end(record, TransferStatus.FAILED, "fileCancel", errorMessage(it)) })
                }
                pump()
            }
        }
    }

    private fun receiveChunk(record: TransferRecord, message: JSONObject) {
        val entry = record.entry
        if (entry.status != TransferStatus.TRANSFERRING || !record.approved || record.id in finalizing) return
        try {
            val offset = message.exactCount("offset")
            val data = when (val payload = message.opt("data")) {
                is ByteArray -> payload.takeIf { record.binaryChunks && it.size <= SecureFrames.BINARY_CHUNK_SIZE }
                is String -> payload.takeIf { it.length in 4..MAX_BASE64 && base64Pattern.matches(it) }
                    ?.let { Base64.decode(it, Base64.NO_WRAP) }?.takeIf { it.size <= FILE_CHUNK_SIZE }
                else -> null
            }
            if (offset == null || offset > entry.size || data == null || data.isEmpty() || data.size > entry.size - offset) {
                throw IOException("The peer sent an invalid file chunk")
            }
            val end = offset + data.size
            if (end <= entry.bytes) return
            if (offset != entry.bytes) throw IOException("A file chunk arrived out of order")
            store.append(entry.id, offset, data)
            record.entry = entry.copy(bytes = end)
            publishProgress()
        } catch (error: Exception) {
            end(record, TransferStatus.FAILED, "fileCancel", errorMessage(error))
        }
    }

    private fun finishReceiving(record: TransferRecord, message: JSONObject) {
        if (!record.approved || record.entry.status != TransferStatus.TRANSFERRING || record.id in finalizing) return
        val sha = message.opt("sha256") as? String ?: ""
        if (!hashPattern.matches(sha) || record.entry.bytes != record.entry.size) {
            end(record, TransferStatus.FAILED, "fileCancel", "The file did not pass its integrity check")
            return
        }
        val interrupted = AtomicBoolean()
        finalizing[record.id] = interrupted
        try {
            record.sha256 = sha
            record.commitName = destinationName(record)
            record.commitUri = store.newDestination(record)
            save()
            copyDestination(record, interrupted)
        } catch (error: Exception) {
            end(record, TransferStatus.FAILED, "fileCancel", errorMessage(error))
        }
    }

    private fun destinationName(record: TransferRecord): String {
        val reservedNames = records.values.mapNotNull {
            if (it !== record && !it.terminal && it.destination == record.destination) it.commitName else null
        }
        return store.destinationName(record, reservedNames)
    }

    private fun copyDestination(record: TransferRecord, interrupted: AtomicBoolean, recovering: Boolean = false) {
        val plan = DestinationPlan(record.id, requireNotNull(record.commitUri), record.destination,
            requireNotNull(record.commitName), record.entry.size, requireNotNull(record.sha256), recovering)
        finishing.execute {
            val result = runCatching { store.copyForCommit(plan) { interrupted.get() || closed } }
            enqueue {
                if (finalizing[record.id] !== interrupted) return@enqueue
                val uri = try {
                    result.getOrThrow() ?: run {
                        val finalName = destinationName(record)
                        if (finalName != record.commitName) {
                            record.commitName = finalName
                            save()
                        }
                        store.publishDestination(plan.copy(name = finalName))
                    }
                } catch (error: Exception) {
                    end(record, TransferStatus.FAILED, "fileCancel", errorMessage(error))
                    return@enqueue
                }
                finalizing.remove(record.id)
                record.entry = record.entry.copy(status = TransferStatus.COMPLETED, bytes = record.entry.size, uri = uri)
                acknowledgeCompletion(record)
            }
        }
    }

    private fun stopFinalizing(record: TransferRecord) {
        finalizing.remove(record.id)?.set(true)
        store.removeDestination(record)
        record.commitUri = null
        record.commitName = null
    }

    private fun acknowledgeCompletion(record: TransferRecord) {
        changed()
        store.removeStage(record.id)
        transmit("fileComplete", record.id)
    }

    private fun restore(record: TransferRecord) {
        if (record.terminal) return
        when {
            record.commitUri != null -> try {
                val interrupted = AtomicBoolean()
                finalizing[record.id] = interrupted
                copyDestination(record, interrupted, recovering = true)
            } catch (error: Exception) {
                end(record, TransferStatus.FAILED, error = errorMessage(error))
            }
            record.entry.status == TransferStatus.PREPARING -> {
                record.outboxSource?.let(outbox::forget)
                end(record, TransferStatus.FAILED, error = "File preparation was interrupted")
            }
            record.entry.direction == TransferDirection.INCOMING && record.approved -> {
                val offset = store.length(record.id)
                record.entry = record.entry.copy(bytes = offset,
                    status = if (record.localPause || record.remotePause) TransferStatus.PAUSED else TransferStatus.QUEUED)
            }
            record.entry.direction == TransferDirection.OUTGOING -> {
                val stage = store.stage(record.id)
                if (!stage.isFile || stage.length() != record.entry.size) {
                    end(record, TransferStatus.FAILED, error = "The file staged for sending is missing or incomplete")
                } else record.status(if (record.localPause || record.remotePause) TransferStatus.PAUSED else TransferStatus.QUEUED)
            }
        }
    }

    private fun end(record: TransferRecord, status: TransferStatus, message: String? = null, error: String? = null) {
        record.entry = record.entry.copy(status = status, error = error)
        record.photoRequestId = null
        stopFinalizing(record)
        changed()
        val canceled = preparing[record.id]
        if (canceled != null) canceled.set(true) else store.removeStage(record.id)
        if (message != null) transmit(message, record.id)
        if (watchOutbox) outbox.schedule()
    }

    private fun sendCancellation(record: TransferRecord) {
        if (transmit("fileCancel", record.id)) {
            record.pendingCancellation = false
            changed()
        }
    }

    private fun refreshOutbox() = outbox.scan(folder.takeIf { watchOutbox }) { uri, signature -> prepare(uri, signature) }

    private fun changed() {
        val terminal = records.values.filter { it.terminal && !it.pendingCancellation }
        for (record in terminal.dropLast(100)) records.remove(record.id)
        save()
        publish()
    }

    private fun save() {
        store.save(JSONObject().apply {
            put("autoAccept", automatic)
            put("watchSendFolder", watchOutbox)
            put("receiveFolder", folder?.toString())
            put("history", JSONArray(records.values.map(TransferRecord::encode)))
            put("outbox", outbox.snapshot())
        })
    }

    private fun publishProgress() {
        val now = SystemClock.elapsedRealtime()
        if (now - lastProgressUpdate < 100) return
        lastProgressUpdate = now
        publish()
    }

    private fun publish() {
        entries = records.values.filterNot { it.historyCleared }.map(TransferRecord::entry).asReversed()
        if (notificationPending.compareAndSet(false, true)) main.post(notifyChanges)
    }

    private fun transmit(type: String, id: String, payload: JSONObject.() -> Unit = {}): Boolean =
        !ignorePeer.get() && send(JSONObject().apply {
            put("type", type)
            put("id", id)
            payload()
        })

    private fun enqueue(action: () -> Unit): Boolean {
        if (closed) return false
        return try {
            owner.execute {
                try { action() } catch (error: Exception) {
                    android.util.Log.w("PaperClipTransfers", "Transfer operation failed", error)
                }
            }
            true
        } catch (_: RejectedExecutionException) {
            false
        }
    }

    private fun TransferRecord.status(status: TransferStatus) { entry = entry.copy(status = status) }

    private fun JSONObject.exactCount(key: String): Long? {
        val number = when (val value = opt(key)) {
            is Int -> value.toLong()
            is Long -> value
            else -> return null
        }
        return number.takeIf { it in 0..MAX_FILE_SIZE }
    }

    private fun errorMessage(error: Throwable) = error.localizedMessage ?: "The file could not be transferred"

    private class OutboxStillWriting : IOException()

    companion object {
        private val FILE_TYPES = setOf("fileOffer", "fileAccept", "fileReject", "fileChunk", "fileEnd",
            "fileComplete", "filePause", "fileCancel")
        private val hashPattern = Regex("[a-f0-9]{64}")
        private val base64Pattern = Regex("[A-Za-z0-9+/]+={0,2}")
        private const val MAX_BASE64 = ((FILE_CHUNK_SIZE + 2) / 3) * 4
    }
}
