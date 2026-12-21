package com.eeman1113.macremote.client

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.eeman1113.macremote.diagnostics.AppLog
import com.eeman1113.macremote.protocol.PairedPeer
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Trusted Macs and their pairing keys. The list is sealed with an AES-GCM key that never leaves the
 * Android Keystore, and it's excluded from backups, so it stays on this device only.
 */
class TrustStore(context: Context) {
    private val prefs = context.getSharedPreferences("trust", Context.MODE_PRIVATE)
    private var cache: List<PairedPeer>? = null

    fun all(): List<PairedPeer> = cache ?: load().also { cache = it }

    fun save(peer: PairedPeer) {
        write(all().filter { it.id != peer.id } + peer)
    }

    fun remove(id: UUID) {
        write(all().filter { it.id != id })
    }

    private fun load(): List<PairedPeer> {
        val blob = prefs.getString(KEY_BLOB, null) ?: return emptyList()
        return try {
            val bytes = Base64.decode(blob, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, bytes, 0, IV_LENGTH))
            val json = JSONArray(String(cipher.doFinal(bytes, IV_LENGTH, bytes.size - IV_LENGTH), Charsets.UTF_8))
            (0 until json.length()).map { i ->
                val o = json.getJSONObject(i)
                PairedPeer(UUID.fromString(o.getString("id")), o.getString("name"),
                    Base64.decode(o.getString("key"), Base64.NO_WRAP), o.optLong("pairedAt"))
            }
        } catch (e: Exception) {
            AppLog.e(TAG, "Couldn't read trusted Macs", e)
            emptyList()
        }
    }

    private fun write(peers: List<PairedPeer>) {
        cache = peers
        val json = JSONArray(peers.map {
            JSONObject().put("id", it.id.toString()).put("name", it.name)
                .put("key", Base64.encodeToString(it.key, Base64.NO_WRAP)).put("pairedAt", it.pairedAtMs)
        })
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val sealed = cipher.iv + cipher.doFinal(json.toString().toByteArray(Charsets.UTF_8))
        prefs.edit().putString(KEY_BLOB, Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build())
        return generator.generateKey()
    }

    private companion object {
        const val TAG = "TrustStore"
        const val ALIAS = "macremote-trusted-macs"
        const val KEY_BLOB = "peers"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_LENGTH = 12
    }
}
