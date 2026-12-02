package dev.paperclip.connection

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.net.ConnectException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.json.JSONObject

fun main(args: Array<String>) {
    val mode = args.single()
    val host = readln()
    val port = readln().toInt()
    val secret = Base64.getUrlDecoder().decode(readln())
    Socket().use { socket ->
        if (mode == "closed") {
            check(runCatching { socket.connect(InetSocketAddress(host, port), 3_000) }.exceptionOrNull() is ConnectException)
            return
        }
        socket.connect(InetSocketAddress(host, port), 3_000)
        socket.soTimeout = 5_000
        val input = DataInputStream(socket.getInputStream())
        if (mode == "ble-wrong-key") {
            secret[0] = (secret[0].toInt() xor 1).toByte()
            check(runCatching {
                SecureFrames.connect(socket.getInputStream(), socket.getOutputStream(), secret, "Wrong key",
                    transport = "ble/", maximumRecordSize = 8192,
                purpose = "proximity".takeIf { mode == "ble-proximity" })
            }.exceptionOrNull() is EOFException)
            return
        }
        if (mode in setOf("wrong-key", "expired-ticket")) {
            if (mode == "wrong-key") secret[0] = (secret[0].toInt() xor 1).toByte()
            check(runCatching { SecureFrames.connect(socket, secret, "Kotlin peer") }.exceptionOrNull() is EOFException)
            return
        }
        if (mode in setOf("truncated", "overlong", "not-hello", "ble-overlong")) {
            val output = DataOutputStream(socket.getOutputStream())
            val clientRandom = ByteArray(32).also(SecureRandom()::nextBytes)
            output.writeBytes("PCL1")
            output.write(clientRandom)
            output.flush()
            val serverRandom = ByteArray(32).also(input::readFully)
            when (mode) {
                "truncated" -> {
                    output.writeInt(30)
                    output.write(byteArrayOf(1, 2, 3))
                    socket.shutdownOutput()
                }
                "overlong" -> output.writeInt(SecureFrames.MAX_RECORD + 1)
                "ble-overlong" -> output.writeInt(8193)
                "not-hello" -> {
                    val extracted = hmac(clientRandom + serverRandom, secret)
                    val key = hmac(extracted, "PaperClip/PCL1/c2s".encodeToByteArray() + 1.toByte())
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, ByteArray(12)))
                    val record = cipher.doFinal("""{"type":"test"}""".encodeToByteArray())
                    output.writeInt(record.size)
                    output.write(record)
                }
            }
            output.flush()
            check(input.read() == -1)
            return
        }
        val ble = mode in setOf("ble-frames", "ble-lan-hint", "ble-proximity", "ble-payload")
        val (frames, name) = if (ble) {
            SecureFrames.connect(socket.getInputStream(), socket.getOutputStream(), secret, "Kotlin peer",
                transport = "ble/", maximumRecordSize = 8192,
                purpose = "proximity".takeIf { mode == "ble-proximity" })
        } else {
            SecureFrames.connect(socket, secret, "Kotlin peer")
        }
        check(name.isNotBlank())
        if (mode == "ble-proximity") {
            val sample = JSONObject().put("type", "proximitySample").put("rssi", -73)
            frames.write(sample.toString().encodeToByteArray())
            val reply = frames.read()
            check(reply.getString("type") == "proximitySample" && reply.getInt("rssi") == -73)
            return
        }
        val initial = frames.read()
        check(initial.getString("state") == "awake")
        when (mode) {
            "ble-payload" -> {
                check(frames.bluetoothPayloads)
                val clipboard = JSONObject().put("type", "clipboard").put("text", "🌿".repeat(9000))
                val payload = clipboard.toString().encodeToByteArray()
                for (offset in payload.indices step BluetoothPayloads.CHUNK_SIZE) {
                    frames.write(BluetoothPayloads.chunk(payload, offset))
                }
                val receiver = BluetoothPayloads()
                var result: JSONObject? = null
                while (result == null) result = receiver.accept(frames.read())
                check(result.getString("text") == clipboard.getString("text"))
            }
            "ble-lan-hint" -> {
                val hint = PeerLANHint()
                check(hint.address == null)
                frames.write("""{"type":"testLANHint"}""".encodeToByteArray())
                val first = frames.read().getJSONObject("lan")
                check(hint.update(first) && hint.address == PeerLANHint.Address("192.168.1.42", 33110))
                check(!hint.update(frames.read().getJSONObject("lan")))
                check(!hint.update(JSONObject().put("host", "192.168.001.42").put("port", 33110)))
                check(!hint.update(JSONObject().put("host", "8.8.8.8").put("port", 33110)))
                check(!hint.update(JSONObject().put("host", "192.168.1.44").put("port", 0)))
                check(!hint.update(JSONObject().put("host", "192.168.1.44").put("port", "33110")))
                check(hint.address == PeerLANHint.Address("192.168.1.42", 33110))
                check(hint.update(frames.read().getJSONObject("lan")))
                check(hint.address == PeerLANHint.Address("192.168.160.58", 33110))
                check(!hint.update(null) && hint.address == null)
                return
            }
            "file-legacy", "file-binary" -> {
                checkTransfers(frames, binary = mode == "file-binary")
                return
            }
            "empty-chunk", "oversized-chunk", "negative-offset", "invalid-chunk-id" -> {
                val header = byteArrayOf(0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 'x'.code.toByte())
                val badChunk = when (mode) {
                    "empty-chunk" -> header
                    "oversized-chunk" -> header + ByteArray(SecureFrames.BINARY_CHUNK_SIZE + 1)
                    "negative-offset" -> header.also { it[2] = -1 } + byteArrayOf(1)
                    else -> header.also { it[10] = -1 } + byteArrayOf(1)
                }
                frames.write(badChunk)
                check(runCatching { frames.read() }.exceptionOrNull() is EOFException)
                return
            }
        }
        if (mode == "reconnect") {
            frames.write(JSONObject().put("type", "testLifecycle").put("event", "sleep").toString().encodeToByteArray())
            val sleeping = frames.read()
            check(sleeping.getString("state") == "sleeping" && sleeping.getString("wake") == initial.getString("wake"))
            frames.write(JSONObject().put("type", "testLifecycle").put("event", "wake").toString().encodeToByteArray())
            val awake = frames.read()
            check(awake.getString("state") == "awake" && awake.getString("wake") != sleeping.getString("wake"))
            val probe = frames.read()
            check(probe.getString("type") == "ping")
            frames.write(JSONObject().put("type", "pong").put("id", probe.getString("id")).toString().encodeToByteArray())
        }
        frames.write(JSONObject().put("type", "ping").put("id", "abc").toString().encodeToByteArray())
        val pong = frames.read()
        check(pong.getString("type") == "pong" && pong.getString("id") == "abc")
        if (ble) {
            frames.write(JSONObject().put("type", "battery").put("level", 63).toString().encodeToByteArray())
            check(frames.read().getInt("level") == 63)
            return
        }
        frames.write(JSONObject().put("type", "test").put("value", "authenticated").toString().encodeToByteArray())
        frames.write(JSONObject().put("type", "ping").put("id", "after-echo").toString().encodeToByteArray())
        val echo = frames.read()
        check(echo.getString("type") == "echo" && echo.getString("value") == "authenticated")
        val next = frames.read()
        check(next.getString("type") == "pong" && next.getString("id") == "after-echo")
    }
}

private fun checkTransfers(frames: SecureFrames, binary: Boolean) {
    // Each side sends a full chunk, followed by data that crosses the chunk boundary.
    val byteCount = 965 * 1024
    val outgoing = ByteArray(byteCount) { (it * 17 + 9).toByte() }
    val expected = ByteArray(byteCount) { (it * 31 + 19).toByte() }
    val chunkSize = if (binary) SecureFrames.BINARY_CHUNK_SIZE else 128 * 1024
    val incomingId = if (binary) "kotlin-é" else "kotlin-legacy"
    val binaryFlag = "binaryChunks"

    val offer = JSONObject().put("type", "fileOffer").put("id", incomingId)
        .put("name", "$incomingId.bin").put("size", outgoing.size)
    if (binary) offer.put(binaryFlag, true)
    frames.write(checkNotNull(SecureFrames.encode(offer)))
    val acceptance = frames.read()
    check(acceptance.getString("type") == "fileAccept" && acceptance.getString("id") == incomingId)
    check(acceptance.getLong("offset") == 0L && acceptance.optBoolean(binaryFlag) == binary)
    for (offset in outgoing.indices step chunkSize) {
        val bytes = outgoing.copyOfRange(offset, minOf(offset + chunkSize, outgoing.size))
        val payload = if (binary) bytes else Base64.getEncoder().encodeToString(bytes)
        val chunk = JSONObject().put("type", "fileChunk").put("id", incomingId)
            .put("offset", offset.toLong()).put("data", payload)
        frames.write(checkNotNull(SecureFrames.encode(chunk)))
    }
    val end = JSONObject().put("type", "fileEnd").put("id", incomingId)
        .put("sha256", digest(outgoing))
    frames.write(checkNotNull(SecureFrames.encode(end)))
    val completion = frames.read()
    check(completion.getString("type") == "fileComplete" && completion.getString("id") == incomingId)

    frames.write("""{"type":"testFileSend"}""".encodeToByteArray())
    val swiftOffer = frames.read()
    check(swiftOffer.getString("type") == "fileOffer" && swiftOffer.optBoolean(binaryFlag))
    check(swiftOffer.getLong("size") == expected.size.toLong())
    val id = swiftOffer.getString("id")
    val reply = JSONObject().put("type", "fileAccept").put("id", id).put("offset", 0)
    if (binary) reply.put(binaryFlag, true)
    frames.write(checkNotNull(SecureFrames.encode(reply)))
    for (offset in expected.indices step chunkSize) {
        val chunk = frames.read()
        check(chunk.getString("type") == "fileChunk" && chunk.getString("id") == id)
        check(chunk.getLong("offset") == offset.toLong())
        val payload = chunk.opt("data")
        val bytes = if (binary) payload as ByteArray else Base64.getDecoder().decode(payload as String)
        check(bytes.contentEquals(expected.copyOfRange(offset, minOf(offset + chunkSize, expected.size))))
    }
    val swiftEnd = frames.read()
    check(swiftEnd.getString("type") == "fileEnd" && swiftEnd.getString("id") == id)
    check(swiftEnd.getString("sha256") == digest(expected))
    val swiftCompletion = JSONObject().put("type", "fileComplete").put("id", id)
    frames.write(checkNotNull(SecureFrames.encode(swiftCompletion)))
}

private fun digest(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

private fun hmac(key: ByteArray, input: ByteArray): ByteArray =
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256"))
        doFinal(input)
    }
