package dev.paperclip.connection

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.net.InetSocketAddress
import java.net.Socket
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
        socket.connect(InetSocketAddress(host, port), 3_000)
        socket.soTimeout = 5_000
        val input = DataInputStream(socket.getInputStream())
        if (mode == "closed") {
            check(input.read() == -1)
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
        val ble = mode == "ble-frames"
        val (frames, name) = if (ble) {
            SecureFrames.connect(socket.getInputStream(), socket.getOutputStream(), secret, "Kotlin peer",
                transport = "ble/", maximumRecordSize = 8192)
        } else {
            SecureFrames.connect(socket, secret, "Kotlin peer")
        }
        check(name.isNotBlank())
        check(frames.read().getString("state") == "awake")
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

private fun hmac(key: ByteArray, input: ByteArray): ByteArray =
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256"))
        doFinal(input)
    }
