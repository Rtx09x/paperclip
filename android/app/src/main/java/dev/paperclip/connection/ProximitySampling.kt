package dev.paperclip.connection

import android.util.Log
import org.json.JSONObject
import java.io.Closeable
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Reads the authenticated Bluetooth connection, creating a separate one when the main link is Wi-Fi. */
internal class ProximitySampling(private val dialer: BleDialer?) : Closeable {
    private val stopping = CountDownLatch(1)
    private val link = AtomicReference<OpenLink?>()

    fun run(session: LinkSession) {
        try {
            val connected = if (dialer == null) session.link else {
                val dedicated = dialer.connect() ?: return
                link.set(dedicated)
                dedicated
            }
            val readRssi = connected.readRssi ?: return
            var missedReadings = 0
            while (stopping.count > 0) {
                val rssi = runCatching(readRssi).getOrNull()
                if (stopping.count == 0L) return
                if (rssi != null && rssi in -110..-1) {
                    missedReadings = 0
                    val sample = JSONObject().put("type", "proximitySample").put("rssi", rssi)
                    if (dialer == null) {
                        if (!session.send(sample)) return
                    } else {
                        connected.frames.write(sample.toString().encodeToByteArray())
                    }
                } else if (++missedReadings == 3) {
                    Log.d("PaperClipBluetooth", "Could not read proximity signal on ${session.link.transport}")
                    return
                }
                if (stopping.await(2, TimeUnit.SECONDS)) return
            }
        } catch (_: Exception) {
            // Bluetooth interruptions never produce a low signal-strength sample.
        } finally {
            close()
        }
    }

    override fun close() {
        stopping.countDown()
        dialer?.close()
        link.getAndSet(null)?.close()
    }
}
