package dev.paperclip.connection

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class TrustedPeerStore(context: Context) {
    private val preferences = context.getSharedPreferences("connection", Context.MODE_PRIVATE)

    fun read(): TrustedRecord? = runCatching {
        val encoded = preferences.getString(RECORD, null) ?: return null
        val encrypted = Base64.decode(encoded, Base64.NO_WRAP)
        require(encrypted.size >= IV_BYTES + 16)
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(
            Cipher.DECRYPT_MODE,
            keyStore().getKey(KEY_ALIAS, null) as SecretKey,
            GCMParameterSpec(128, encrypted, 0, IV_BYTES),
        )
        val record = JSONObject(cipher.doFinal(encrypted, IV_BYTES, encrypted.size - IV_BYTES).decodeToString())
        val peer = TrustedPeer(
            name = record.getString("name"),
            service = record.getString("service"),
            host = record.getString("host"),
            port = record.getInt("port"),
        )
        val secret = Base64.decode(record.getString("key"), Base64.NO_WRAP)
        require(secret.size == 32 && peer.port in 1..65535)
        TrustedRecord(peer, secret)
    }.getOrNull()

    fun write(record: TrustedRecord): Boolean = runCatching {
        val plaintext = JSONObject()
            .put("name", record.peer.name)
            .put("service", record.peer.service)
            .put("host", record.peer.host)
            .put("port", record.peer.port)
            .put("key", Base64.encodeToString(record.secret, Base64.NO_WRAP))
            .toString()
            .encodeToByteArray()
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        require(cipher.iv.size == IV_BYTES)
        val encrypted = cipher.iv + cipher.doFinal(plaintext)
        preferences.edit().putString(RECORD, Base64.encodeToString(encrypted, Base64.NO_WRAP)).commit()
    }.getOrDefault(false)

    fun clear(): Boolean {
        val removed = preferences.edit().remove(RECORD).commit()
        val erasedKey = runCatching { keyStore().deleteEntry(KEY_ALIAS) }.isSuccess
        return removed || erasedKey
    }

    private fun getOrCreateKey(): SecretKey {
        (keyStore().getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
            init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setKeySize(256)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build(),
            )
            generateKey()
        }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private companion object {
        const val RECORD = "trusted-peer-v1"
        const val KEY_ALIAS = "dev.paperclip.connection.peer.v1"
        const val KEYSTORE = "AndroidKeyStore"
        const val CIPHER = "AES/GCM/NoPadding"
        const val IV_BYTES = 12
    }
}
