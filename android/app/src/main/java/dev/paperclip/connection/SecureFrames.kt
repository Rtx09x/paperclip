package dev.paperclip.connection

import org.json.JSONObject
import org.json.JSONTokener
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.Socket
import java.nio.ByteBuffer
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal class SecureFrames private constructor(
    private val input: DataInputStream,
    private val output: DataOutputStream,
    private val encryptor: RecordCipher,
    private val decryptor: RecordCipher,
    val maximumRecordSize: Int,
) {
    fun read(): JSONObject {
        val size = input.readInt()
        if (size !in (TAG_BYTES + 1)..maximumRecordSize) throw IOException("Invalid record length")
        val ciphertext = ByteArray(size)
        input.readFully(ciphertext)
        val plaintext = decryptor.transform(Cipher.DECRYPT_MODE, ciphertext)
            .decodeToString(throwOnInvalidSequence = true)
        if ('\u0000' in plaintext) throw IOException("Invalid JSON")
        val tokener = JSONTokener(plaintext)
        val message = tokener.nextValue() as? JSONObject ?: throw IOException("Expected an object")
        val type = message.opt("type")
        if (tokener.nextClean() != '\u0000' || type !is String || type.isEmpty()) {
            throw IOException("Invalid message")
        }
        return message
    }

    @Synchronized
    fun write(plaintext: ByteArray) {
        require(plaintext.size in 1..(maximumRecordSize - TAG_BYTES))
        val ciphertext = encryptor.transform(Cipher.ENCRYPT_MODE, plaintext)
        output.writeInt(ciphertext.size)
        output.write(ciphertext)
        output.flush()
    }

    private class RecordCipher(key: ByteArray) {
        private val key = SecretKeySpec(key, "AES")
        private val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        private var counter = 0L

        fun transform(mode: Int, bytes: ByteArray): ByteArray {
            if (counter == -1L) throw IOException("Record counter exhausted")
            val nonce = ByteBuffer.allocate(12).putInt(0).putLong(counter).array()
            cipher.init(mode, key, GCMParameterSpec(128, nonce))
            val result = cipher.doFinal(bytes)
            counter++
            return result
        }
    }

    companion object {
        const val MAX_RECORD = 512 * 1024
        const val TAG_BYTES = 16
        private val magic = byteArrayOf(0x50, 0x43, 0x4C, 0x31)
        private val random = SecureRandom()

        fun connect(socket: Socket, secret: ByteArray, localName: String): Pair<SecureFrames, String> {
            return connect(socket.getInputStream(), socket.getOutputStream(), secret, localName)
        }

        fun connect(
            inputStream: InputStream,
            outputStream: OutputStream,
            secret: ByteArray,
            localName: String,
            transport: String = "",
            maximumRecordSize: Int = MAX_RECORD,
        ): Pair<SecureFrames, String> {
            val input = DataInputStream(inputStream.buffered())
            val output = DataOutputStream(outputStream.buffered())
            val clientRandom = ByteArray(32).also(random::nextBytes)
            output.write(magic)
            output.write(clientRandom)
            output.flush()
            val serverRandom = ByteArray(32).also(input::readFully)
            val extracted = hmac(clientRandom + serverRandom, secret)
            val frames = SecureFrames(
                input,
                output,
                RecordCipher(hmac(extracted, "PaperClip/PCL1/${transport}c2s".encodeToByteArray() + 1.toByte())),
                RecordCipher(hmac(extracted, "PaperClip/PCL1/${transport}s2c".encodeToByteArray() + 1.toByte())),
                maximumRecordSize,
            )
            frames.write(JSONObject().put("type", "hello").put("name", localName).toString().encodeToByteArray())
            val response = frames.read()
            val name = response.opt("name")
            if (response.opt("type") != "hello" || name !is String || name.isBlank() || name.length > 256) {
                throw IOException("Invalid peer hello")
            }
            return frames to name
        }

        private fun hmac(key: ByteArray, input: ByteArray): ByteArray =
            Mac.getInstance("HmacSHA256").run {
                init(SecretKeySpec(key, "HmacSHA256"))
                doFinal(input)
            }
    }
}
