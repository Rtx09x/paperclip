package dev.paperclip.connection

import android.os.Looper
import android.os.SystemClock
import org.json.JSONObject
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** One authenticated stream. The connection controller owns its presence and replacement policy. */
internal class LinkSession(
    val link: OpenLink,
    private val controller: ScheduledExecutorService,
    private val writer: Executor,
    private val submit: (() -> Unit) -> Boolean,
    private val isActive: (LinkSession) -> Boolean,
    private val onMessage: (JSONObject) -> Unit,
    private val onProximity: (Boolean) -> Unit,
    private val onPresence: (LinkSession, PeerPresence, JSONObject) -> Unit,
    private val onLost: (LinkSession) -> Unit,
    private val onProbeFailed: (LinkSession, Boolean) -> Unit,
    private val onCheckFinished: () -> Unit,
) : AutoCloseable {
    @Volatile private var lastHeard = elapsed()
    @Volatile var lastSeenAt = System.currentTimeMillis()
        private set
    @Volatile private var received = 0L
    @Volatile var manuallyChecking = false
    var probing = false
        private set
    var presence = PeerPresence.UNKNOWN
    var wakeID: String? = null
    val lanHint = PeerLANHint()
    private var liveness: ScheduledFuture<*>? = null
    private val reassembly = BluetoothPayloads()
    private val bluetoothWrites = ArrayDeque<BluetoothWrite>()

    fun sendPresence(presence: PeerPresence) {
        val packet = JSONObject().put("type", "presence").put("state", presence.wireName)
        enqueue(packet.toString().encodeToByteArray())
    }

    fun checkNow(recoverOnFailure: Boolean = false, intervalSeconds: Long = 8) {
        cancelLiveness()
        probe(received, 0, recoverOnFailure, intervalSeconds)
    }

    override fun close() {
        link.close()
        cancelLiveness()
    }

    /** App UI calls enqueue a bounded write. Calls off the main thread wait for the record to be written. */
    fun send(message: JSONObject): Boolean {
        if (!isActive(this)) return false
        val type = message.opt("type")
        if (type !is String || type == "hello") return false
        val bluetooth = link.transport == ConnectionTransport.BLUETOOTH
        if (bluetooth && !allowsBluetoothType(type)) return false
        val bytes = SecureFrames.encode(message) ?: return false
        val fragmented = bytes.size > link.frames.maximumRecordSize - SecureFrames.TAG_BYTES
        if (bluetooth && link.frames.bluetoothPayloads && type in BluetoothPayloads.fragmentTypes) {
            return bytes.size <= BluetoothPayloads.MAX_SIZE && enqueueBluetoothWrite(bytes, fragmented)
        }
        if (fragmented) return false
        if ((type == "notification" || type == "fileOffer") && elapsed() - lastHeard >= DELIVERY_CHECK_AFTER) {
            submit {
                if (isActive(this) && !probing && presence != PeerPresence.SLEEPING) {
                    checkNow(intervalSeconds = if (type == "fileOffer") 2 else 8)
                }
            }
        }
        return if (Looper.myLooper() == Looper.getMainLooper()) enqueue(bytes) else write(bytes)
    }

    fun read() {
        try {
            while (isActive(this)) {
                var message = link.frames.read()
                if (!isActive(this)) return
                if (message.opt("type") == "hello") throw IOException("Unexpected hello")
                lastHeard = elapsed()
                lastSeenAt = System.currentTimeMillis()
                received++
                if (link.transport == ConnectionTransport.BLUETOOTH) {
                    if (message.optString("type") == BluetoothPayloads.TYPE && link.frames.bluetoothPayloads) {
                        message = reassembly.accept(message) ?: continue
                    }
                    if (!allowsBluetoothType(message.optString("type"))) continue
                }
                when (message.optString("type")) {
                    "ping" -> {
                        val pong = JSONObject().put("type", "pong")
                        (message.opt("id") as? String)?.let { pong.put("id", it) }
                        if (!enqueue(pong.toString().encodeToByteArray())) {
                            throw IOException("Could not queue a liveness response")
                        }
                    }
                    "pong" -> Unit
                    "proximity" -> {
                        val enabled = message.opt("enabled") as? Boolean ?: continue
                        submit { if (isActive(this)) onProximity(enabled) }
                    }
                    "presence" -> {
                        val presence = PeerPresence.entries.firstOrNull {
                            it != PeerPresence.UNKNOWN && it.wireName == message.opt("state")
                        } ?: throw IOException("Invalid presence")
                        submit { if (isActive(this)) onPresence(this, presence, message) }
                    }
                    else -> onMessage(message)
                }
                if (manuallyChecking) {
                    submit {
                        if (isActive(this) && manuallyChecking) {
                            finishManualCheck()
                            if (presence == PeerPresence.AWAKE || presence == PeerPresence.UNKNOWN) {
                                scheduleIdleCheck()
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
            submit { onLost(this) }
        }
    }

    private fun allowsBluetoothType(type: String) =
        type in bleMessageTypes || link.frames.bluetoothPayloads && type in bleFeatureTypes

    private data class BluetoothWrite(val bytes: ByteArray, val fragmented: Boolean, var offset: Int = 0)

    private fun enqueueBluetoothWrite(bytes: ByteArray, fragmented: Boolean): Boolean = synchronized(bluetoothWrites) {
        if (bluetoothWrites.size >= MAX_BLUETOOTH_WRITES) return@synchronized false
        bluetoothWrites.addLast(BluetoothWrite(bytes, fragmented))
        if (bluetoothWrites.size == 1 && !scheduleBluetoothWrite()) {
            bluetoothWrites.clear()
            return@synchronized false
        }
        true
    }

    // Feature payloads share a FIFO, with one record per turn so commands can run between chunks.
    private fun scheduleBluetoothWrite(): Boolean = try {
        writer.execute(::writeBluetoothRecord)
        true
    } catch (_: RejectedExecutionException) {
        false
    }

    private fun writeBluetoothRecord() {
        val item = synchronized(bluetoothWrites) { bluetoothWrites.firstOrNull() } ?: return
        val record = if (item.fragmented) BluetoothPayloads.chunk(item.bytes, item.offset) else item.bytes
        val written = write(record)
        val rejected = synchronized(bluetoothWrites) {
            if (!written) {
                bluetoothWrites.clear()
                return
            }
            item.offset += if (item.fragmented) BluetoothPayloads.CHUNK_SIZE else item.bytes.size
            if (item.offset >= item.bytes.size) bluetoothWrites.removeFirst()
            val rejected = bluetoothWrites.isNotEmpty() && !scheduleBluetoothWrite()
            if (rejected) bluetoothWrites.clear()
            rejected
        }
        if (rejected) submit { onLost(this) }
    }

    private fun enqueue(bytes: ByteArray): Boolean = try {
        writer.execute { write(bytes) }
        true
    } catch (_: RejectedExecutionException) {
        false
    }

    private fun write(bytes: ByteArray): Boolean {
        if (!isActive(this)) return false
        // Closing the link releases both a blocked socket write and any writer waiting behind it.
        val writing = AtomicBoolean(true)
        val timeout = try {
            controller.schedule({
                if (writing.compareAndSet(true, false)) onLost(this)
            }, WRITE_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (_: RejectedExecutionException) {
            return false
        }
        return try {
            link.frames.write(bytes)
            writing.compareAndSet(true, false)
        } catch (_: Exception) {
            submit { onLost(this) }
            false
        } finally {
            writing.set(false)
            timeout.cancel(false)
        }
    }

    fun updateLiveness() {
        if (presence == PeerPresence.AWAKE) scheduleIdleCheck() else cancelLiveness()
    }

    fun scheduleIdleCheck() {
        cancelLiveness()
        probing = false
        val remaining = (IDLE_BEFORE_PROBE - (elapsed() - lastHeard)).coerceAtLeast(1)
        liveness = controller.schedule({
            if (!isActive(this)) return@schedule
            if (elapsed() - lastHeard >= IDLE_BEFORE_PROBE) {
                probe(received, 0)
            } else {
                scheduleIdleCheck()
            }
        }, remaining, TimeUnit.MILLISECONDS)
    }

    private fun probe(
        received: Long, index: Int, recoverOnFailure: Boolean = false, intervalSeconds: Long = 8,
    ) {
        if (!isActive(this)) return
        probing = true
        if (this.received != received) {
            probing = false
            finishManualCheck()
            if (presence != PeerPresence.SLEEPING && presence != PeerPresence.CLOSING) {
                scheduleIdleCheck()
            }
            return
        }
        if (index == 3) {
            onProbeFailed(this, recoverOnFailure)
            return
        }
        val ping = JSONObject().put("type", "ping").put("id", UUID.randomUUID().toString())
        enqueue(ping.toString().encodeToByteArray())
        liveness = controller.schedule({
            probe(received, index + 1, recoverOnFailure, intervalSeconds)
        }, intervalSeconds, TimeUnit.SECONDS)
    }

    private fun finishManualCheck() {
        if (!manuallyChecking) return
        manuallyChecking = false
        onCheckFinished()
    }

    private fun cancelLiveness() {
        liveness?.cancel(false)
        liveness = null
    }

    private companion object {
        const val MAX_BLUETOOTH_WRITES = 4
        const val DELIVERY_CHECK_AFTER = 8_000L
        const val IDLE_BEFORE_PROBE = 30 * 60 * 1000L
        const val WRITE_TIMEOUT_SECONDS = 15L
        fun elapsed() = SystemClock.elapsedRealtime()
    }
}
