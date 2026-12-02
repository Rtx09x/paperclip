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
    var bluetoothPayloads: Boolean = false
        private set

    fun read(): JSONObject {
        val size = input.readInt()
        if (size !in (TAG_BYTES + 1)..maximumRecordSize) throw IOException("Invalid record length")
        val ciphertext = ByteArray(size)
        input.readFully(ciphertext)
        val decrypted = decryptor.decrypt(ciphertext)
        if (decrypted.first() == 0.toByte()) {
            if (maximumRecordSize != MAX_RECORD) throw IOException("Invalid Bluetooth message")
            return decodeBinaryChunk(decrypted)
        }
        return decodeJson(decrypted)
    }

    @Synchronized
    fun write(plaintext: ByteArray) {
        require(plaintext.size in 1..(maximumRecordSize - TAG_BYTES))
        output.write(encryptor.encryptFrame(plaintext))
        output.flush()
    }

    private class RecordCipher(key: ByteArray) {
        private val key = SecretKeySpec(key, "AES")
        private val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        private var counter = 0L

        fun decrypt(bytes: ByteArray): ByteArray {
            initialize(Cipher.DECRYPT_MODE)
            val plaintext = cipher.doFinal(bytes)
            counter++
            return plaintext
        }

        fun encryptFrame(plaintext: ByteArray): ByteArray {
            initialize(Cipher.ENCRYPT_MODE)
            val size = plaintext.size + TAG_BYTES
            val frame = ByteArray(4 + size)
            ByteBuffer.wrap(frame).putInt(size)
            check(cipher.doFinal(plaintext, 0, plaintext.size, frame, 4) == size)
            counter++
            return frame
        }

        private fun initialize(mode: Int) {
            if (counter == -1L) throw IOException("Record counter exhausted")
            val nonce = ByteBuffer.allocate(12).putInt(0).putLong(counter).array()
            cipher.init(mode, key, GCMParameterSpec(128, nonce))
        }
    }

    companion object {
        const val MAX_RECORD = 512 * 1024
        const val TAG_BYTES = 16
        private val magic = byteArrayOf(0x50, 0x43, 0x4C, 0x31)
        private val random = SecureRandom()

        // Authenticated payload: zero marker, one-byte ID length, big-endian
        // 64-bit offset, UTF-8 ID, then file data.
        const val BINARY_CHUNK_SIZE = 480 * 1024
        private const val FILE_CHUNK_HEADER_SIZE = 10

        fun decodeJson(bytes: ByteArray): JSONObject {
            val plaintext = bytes.decodeToString(throwOnInvalidSequence = true)
            if ('\u0000' in plaintext) throw IOException("Invalid JSON")
            val tokener = JSONTokener(plaintext)
            val message = tokener.nextValue() as? JSONObject ?: throw IOException("Expected an object")
            val type = message.opt("type")
            if (tokener.nextClean() != '\u0000' || type !is String || type.isEmpty()) {
                throw IOException("Invalid message")
            }
            return message
        }

        fun encode(message: JSONObject): ByteArray? {
            val chunk = message.opt("data") as? ByteArray
                ?: return message.toString()?.encodeToByteArray()
            val id = (message.opt("id") as? String)?.encodeToByteArray() ?: return null
            val offset = message.opt("offset") as? Long ?: return null
            if (message.opt("type") != "fileChunk" || id.size !in 1..128 || offset < 0 ||
                chunk.size !in 1..BINARY_CHUNK_SIZE
            ) return null
            return ByteBuffer.allocate(FILE_CHUNK_HEADER_SIZE + id.size + chunk.size)
                .put(0.toByte()).put(id.size.toByte()).putLong(offset).put(id).put(chunk).array()
        }

        private fun decodeBinaryChunk(plaintext: ByteArray): JSONObject {
            if (plaintext.size < FILE_CHUNK_HEADER_SIZE) throw IOException("Invalid file chunk")
            val idLength = plaintext[1].toInt() and 255
            val dataStart = FILE_CHUNK_HEADER_SIZE + idLength
            if (idLength !in 1..128 || plaintext.size - dataStart !in 1..BINARY_CHUNK_SIZE) {
                throw IOException("Invalid file chunk size")
            }
            val offset = ByteBuffer.wrap(plaintext, 2, 8).long
            if (offset < 0) throw IOException("Invalid file chunk offset")
            val id = plaintext.decodeToString(FILE_CHUNK_HEADER_SIZE, dataStart, throwOnInvalidSequence = true)
            return JSONObject().put("type", "fileChunk").put("id", id).put("offset", offset)
                .put("data", plaintext.copyOfRange(dataStart, plaintext.size))
        }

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
            purpose: String? = null,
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
            val hello = JSONObject().put("type", "hello").put("name", localName).put("purpose", purpose)
            val offerBluetoothPayloads = transport == "ble/" && purpose == null
            if (offerBluetoothPayloads) hello.put("bluetoothPayloads", 1)
            frames.write(hello.toString().encodeToByteArray())
            val response = frames.read()
            val name = response.opt("name")
            if (response.opt("type") != "hello" || response.opt("purpose") != purpose ||
                name !is String || name.isBlank() || name.length > 256
            ) {
                throw IOException("Invalid peer hello")
            }
            frames.bluetoothPayloads = offerBluetoothPayloads && response.opt("bluetoothPayloads") == 1
            return frames to name
        }

        private fun hmac(key: ByteArray, input: ByteArray): ByteArray =
            Mac.getInstance("HmacSHA256").run {
                init(SecretKeySpec(key, "HmacSHA256"))
                doFinal(input)
            }
    }
}
