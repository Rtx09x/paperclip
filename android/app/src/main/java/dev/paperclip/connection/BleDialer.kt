package dev.paperclip.connection

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

private const val LOG_TAG = "PaperClipBluetooth"
internal val GATT_SERVICE = UUID.fromString("b4817810-b88c-4d86-ba6b-bdcf870c34d0")
internal val bleMessageTypes = setOf(
    "ping", "pong", "presence", "battery", "ring", "stopRing", "ringState", "callState",
    "callRefresh", "callCommand", "link", "error", "proximity", "proximitySample",
)
internal val bleFeatureTypes = setOf(
    "capabilities", "clipboard", "getClipboard", "mediaRequest", "mediaState", "mediaCommand",
    "photoRequest", "photoCanceled", "photoResult",
)

/** Scans for PaperClip peripherals and accepts only the remembered authenticated peer. */
@SuppressLint("MissingPermission")
internal class BleDialer(
    private val context: Context,
    private val secret: ByteArray,
    private val localName: String,
    private val purpose: String? = null,
) : Closeable {
    private val closed = AtomicBoolean(false)
    private val candidates = ArrayBlockingQueue<BluetoothDevice>(6)
    private val pipe = AtomicReference<BlePipe?>()

    fun connect(): OpenLink? {
        if (!available(context)) {
            Log.d(LOG_TAG, "Bluetooth unavailable")
            return null
        }
        val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter ?: return null
        val scanner = adapter.bluetoothLeScanner ?: return null
        val seen = mutableSetOf<BluetoothDevice>()
        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                if (!closed.get() && synchronized(seen) { seen.add(result.device) }) {
                    candidates.offer(result.device)
                }
            }

            override fun onScanFailed(errorCode: Int) {
                Log.d(LOG_TAG, "Bluetooth scan failed: $errorCode")
            }
        }

        try {
            Log.d(LOG_TAG, "Looking for the paired Bluetooth service")
            scanner.startScan(
                listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(GATT_SERVICE)).build()),
                ScanSettings.Builder().setScanMode(if (purpose == "proximity") ScanSettings.SCAN_MODE_BALANCED else ScanSettings.SCAN_MODE_LOW_LATENCY).build(),
                callback,
            )
            repeat(3) {
                var device: BluetoothDevice? = null
                val deadline = android.os.SystemClock.elapsedRealtime() + 8_000
                while (!closed.get() && device == null && android.os.SystemClock.elapsedRealtime() < deadline) {
                    device = candidates.poll(500, TimeUnit.MILLISECONDS)
                }
                if (closed.get() || device == null) return null
                Log.d(LOG_TAG, "PaperClip Bluetooth advertisement found")
                runCatching { authenticate(device) }.getOrNull()?.let { return it }
            }
            return null
        } finally {
            runCatching { scanner.stopScan(callback) }
            candidates.clear()
        }
    }

    private fun authenticate(device: BluetoothDevice): OpenLink {
        val connection = BlePipe(context, requestLargerMtu = purpose == null)
        pipe.set(connection)
        try {
            if (closed.get()) throw IOException("Bluetooth connection cancelled")
            connection.connect(device)
            val (frames, name) = SecureFrames.connect(
                connection.input, connection.output, secret, localName,
                transport = "ble/", maximumRecordSize = BLE_RECORD_MAX, purpose = purpose,
            )
            connection.useNegotiatedPacketSize = frames.bluetoothPayloads
            if (closed.get() || !pipe.compareAndSet(connection, null)) {
                throw IOException("Bluetooth connection cancelled")
            }
            Log.d(LOG_TAG, "Bluetooth link authenticated")
            return OpenLink(frames, name, ConnectionTransport.BLUETOOTH, connection, readRssi = connection::readRssi)
        } catch (exception: Exception) {
            Log.d(LOG_TAG, "Bluetooth connection ended: ${exception.javaClass.simpleName}")
            pipe.compareAndSet(connection, null)
            connection.close()
            throw exception
        }
    }

    override fun close() {
        closed.set(true)
        candidates.clear()
        pipe.getAndSet(null)?.close()
    }

    companion object {
        fun available(context: Context): Boolean {
            val permissions = if (Build.VERSION.SDK_INT >= 31) {
                listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
            } else {
                listOf(Manifest.permission.ACCESS_FINE_LOCATION)
            }
            if (permissions.any { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) return false
            return runCatching {
                context.getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled == true
            }.getOrDefault(false)
        }

    }
}

@SuppressLint("MissingPermission")
@Suppress("DEPRECATION")
private class BlePipe(
    private val context: Context,
    private val requestLargerMtu: Boolean,
) : Closeable {
    private val established = CompletableFuture<Unit>()
    private val pendingWrite = AtomicReference<CompletableFuture<Unit>?>()
    private val pendingRssi = AtomicReference<CompletableFuture<Int?>?>()
    private val gattOperations = Any()
    private val closed = AtomicBoolean(false)
    private val gatt = AtomicReference<BluetoothGatt?>()
    private val received = ArrayBlockingQueue<ByteArray>(512)
    private val discovering = AtomicBoolean(false)
    @Volatile private var c2s: BluetoothGattCharacteristic? = null
    @Volatile private var packetSize = DEFAULT_PACKET_SIZE
    @Volatile var useNegotiatedPacketSize = false

    val input: InputStream = object : InputStream() {
        private var packet = ByteArray(0)
        private var position = 0

        override fun read(): Int {
            val one = ByteArray(1)
            return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 0xff
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            if (closed.get()) return -1
            if (position == packet.size) {
                packet = received.take()
                position = 0
                if (packet.isEmpty()) return -1
            }
            val count = minOf(length, packet.size - position)
            packet.copyInto(buffer, offset, position, position + count)
            position += count
            return count
        }
    }

    val output: OutputStream = object : OutputStream() {
        override fun write(value: Int) = write(byteArrayOf(value.toByte()), 0, 1)

        override fun write(buffer: ByteArray, offset: Int, length: Int) {
            var position = offset
            val end = offset + length
            val limit = if (useNegotiatedPacketSize) packetSize else DEFAULT_PACKET_SIZE
            while (position < end) {
                val next = minOf(position + limit, end)
                writePacket(buffer.copyOfRange(position, next))
                position = next
            }
        }
    }

    private val callbacks = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(link: BluetoothGatt, status: Int, newState: Int) {
            if (closed.get()) return
            Log.d(LOG_TAG, "GATT connection state: $newState, status: $status")
            if (status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED) {
                if (!requestLargerMtu || !runCatching { link.requestMtu(MAX_PACKET_SIZE + 3) }.getOrDefault(false)) {
                    discoverServices(link)
                }
            } else if (status != BluetoothGatt.GATT_SUCCESS || newState == BluetoothProfile.STATE_DISCONNECTED) {
                close()
            }
        }

        override fun onMtuChanged(link: BluetoothGatt, mtu: Int, status: Int) {
            if (closed.get() || !requestLargerMtu) return
            if (status == BluetoothGatt.GATT_SUCCESS) {
                packetSize = (mtu - 3).coerceIn(DEFAULT_PACKET_SIZE, MAX_PACKET_SIZE)
            }
            discoverServices(link)
        }

        override fun onServicesDiscovered(link: BluetoothGatt, status: Int) {
            if (closed.get()) return
            Log.d(LOG_TAG, "GATT service discovery status: $status")
            if (status != BluetoothGatt.GATT_SUCCESS || !runCatching { subscribe(link) }.getOrDefault(false)) {
                close()
            }
        }

        override fun onDescriptorWrite(link: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            if (descriptor.uuid != CCCD || descriptor.characteristic.uuid != S2C) return
            Log.d(LOG_TAG, "GATT indication subscription status: $status")
            if (status == BluetoothGatt.GATT_SUCCESS) established.complete(Unit) else close()
        }

        override fun onCharacteristicWrite(link: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            if (characteristic.uuid != C2S) return
            val write = pendingWrite.get()
            if (status == BluetoothGatt.GATT_SUCCESS) write?.complete(Unit) else close()
        }

        override fun onReadRemoteRssi(link: BluetoothGatt, rssi: Int, status: Int) {
            pendingRssi.get()?.complete(rssi.takeIf { status == BluetoothGatt.GATT_SUCCESS })
        }

        override fun onCharacteristicChanged(link: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            characteristic.value?.let { consume(characteristic, it) }
        }

        override fun onCharacteristicChanged(
            link: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray,
        ) = consume(characteristic, value)

        private fun consume(characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            if (closed.get() || characteristic.uuid != S2C) return
            if (value.size !in 1..MAX_PACKET_SIZE || !received.offer(value.copyOf())) close()
        }
    }

    fun connect(device: BluetoothDevice) {
        if (closed.get()) throw IOException("Bluetooth connection closed")
        val link = device.connectGatt(context, false, callbacks, BluetoothDevice.TRANSPORT_LE)
            ?: throw IOException("Could not open Bluetooth connection")
        gatt.set(link)
        if (closed.get()) {
            gatt.getAndSet(null)?.let(::closeGatt)
            throw IOException("Bluetooth connection closed")
        }
        established.get(10, TimeUnit.SECONDS)
        // The Mac can acknowledge subscription before its indication path is ready.
        // This runs once on the Bluetooth dial worker, before the first handshake write.
        Thread.sleep(500)
        if (closed.get()) throw IOException("Bluetooth connection closed")
    }

    fun readRssi(): Int? = synchronized(gattOperations) {
        val link = gatt.get() ?: return@synchronized null
        val completion = CompletableFuture<Int?>()
        if (!pendingRssi.compareAndSet(null, completion)) return@synchronized null
        try {
            if (!closed.get() && link.readRemoteRssi()) completion.get(3, TimeUnit.SECONDS) else null
        } finally {
            pendingRssi.compareAndSet(completion, null)
        }
    }

    private fun discoverServices(link: BluetoothGatt) {
        if (discovering.compareAndSet(false, true) &&
            !runCatching { link.discoverServices() }.getOrDefault(false)
        ) close()
    }

    private fun subscribe(link: BluetoothGatt): Boolean {
        val peripheral = link.getService(GATT_SERVICE) ?: return missingGatt("PaperClip transport service")
        val write = peripheral.getCharacteristic(C2S) ?: return missingGatt("write characteristic")
        val read = peripheral.getCharacteristic(S2C) ?: return missingGatt("indication characteristic")
        val descriptor = read.getDescriptor(CCCD) ?: return missingGatt("indication descriptor")
        if (write.properties and BluetoothGattCharacteristic.PROPERTY_WRITE == 0 ||
            read.properties and BluetoothGattCharacteristic.PROPERTY_INDICATE == 0 ||
            !link.setCharacteristicNotification(read, true)
        ) return false
        c2s = write
        return if (Build.VERSION.SDK_INT >= 33) {
            link.writeDescriptor(descriptor, BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) == BluetoothStatusCodes.SUCCESS
        } else {
            descriptor.value = BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
            link.writeDescriptor(descriptor)
        }
    }

    private fun missingGatt(component: String): Boolean {
        Log.d(LOG_TAG, "GATT discovery omitted $component")
        return false
    }

    private fun writePacket(bytes: ByteArray) = synchronized(gattOperations) {
        val link = gatt.get() ?: throw IOException("Bluetooth connection closed")
        val characteristic = c2s ?: throw IOException("Bluetooth characteristic unavailable")
        val completion = CompletableFuture<Unit>()
        if (!pendingWrite.compareAndSet(null, completion)) throw IOException("Bluetooth write already pending")
        try {
            if (closed.get()) throw IOException("Bluetooth connection closed")
            val submitted = if (Build.VERSION.SDK_INT >= 33) {
                link.writeCharacteristic(characteristic, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) ==
                    BluetoothStatusCodes.SUCCESS
            } else {
                characteristic.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                characteristic.value = bytes
                link.writeCharacteristic(characteristic)
            }
            if (!submitted) throw IOException("Could not write Bluetooth chunk")
            completion.get(4, TimeUnit.SECONDS)
        } catch (exception: Exception) {
            close()
            throw exception
        } finally {
            pendingWrite.compareAndSet(completion, null)
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        val failure = IOException("Bluetooth connection closed")
        established.completeExceptionally(failure)
        pendingWrite.getAndSet(null)?.completeExceptionally(failure)
        pendingRssi.getAndSet(null)?.completeExceptionally(failure)
        received.clear()
        received.offer(ByteArray(0))
        gatt.getAndSet(null)?.let(::closeGatt)
    }

    private fun closeGatt(link: BluetoothGatt) {
        runCatching { link.disconnect() }
        runCatching { link.close() }
    }

    companion object {
        private const val DEFAULT_PACKET_SIZE = 20
        private const val MAX_PACKET_SIZE = 512
        private val C2S = UUID.fromString("b4817810-b88c-4d86-ba6b-bdcf870c34d1")
        private val S2C = UUID.fromString("b4817810-b88c-4d86-ba6b-bdcf870c34d2")
        private val CCCD = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
