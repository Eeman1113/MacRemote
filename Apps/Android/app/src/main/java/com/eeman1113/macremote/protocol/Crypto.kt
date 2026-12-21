package com.eeman1113.macremote.protocol

import org.bouncycastle.crypto.agreement.X25519Agreement
import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.macs.HMac
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID

/** A Mac this phone paired with. [key] is the 32-byte long-term secret. */
data class PairedPeer(val id: UUID, val name: String, val key: ByteArray, val pairedAtMs: Long = System.currentTimeMillis()) {
    override fun equals(other: Any?): Boolean =
        other is PairedPeer && other.id == id && other.name == name && other.key.contentEquals(key)

    override fun hashCode(): Int = id.hashCode()
}

/** Mirror of MacRemoteKit `PairingCrypto`: byte-for-byte the same derivations. */
object PairingCrypto {
    const val NONCE_LENGTH = 32
    const val KEY_LENGTH = 32

    private val random = SecureRandom()

    fun randomNonce(): ByteArray = ByteArray(NONCE_LENGTH).also(random::nextBytes)

    class KeyPair(val privateKey: X25519PrivateKeyParameters) {
        val publicKey: ByteArray = privateKey.generatePublicKey().encoded
    }

    fun generateKeyPair(): KeyPair = KeyPair(X25519PrivateKeyParameters(random))

    fun sha256(vararg parts: ByteArray): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        parts.forEach(digest::update)
        return digest.digest()
    }

    fun commitment(publicKey: ByteArray, nonce: ByteArray): ByteArray =
        sha256("MacRemote-commit-v1".toByteArray(), publicKey, nonce)

    /** The 6-digit code both devices display. */
    fun shortCode(clientPublicKey: ByteArray, serverPublicKey: ByteArray, clientNonce: ByteArray, serverNonce: ByteArray): String {
        val digest = sha256("MacRemote-sas-v1".toByteArray(), clientPublicKey, serverPublicKey, clientNonce, serverNonce)
        val value = ByteBuffer.wrap(digest, 0, 4).int.toLong() and 0xFFFF_FFFFL
        return "%06d".format(value % 1_000_000)
    }

    fun hkdf(ikm: ByteArray, salt: ByteArray, info: ByteArray, length: Int = KEY_LENGTH): ByteArray {
        val generator = HKDFBytesGenerator(SHA256Digest())
        generator.init(HKDFParameters(ikm, salt, info))
        return ByteArray(length).also { generator.generateBytes(it, 0, length) }
    }

    /** Long-term pairing key, bound to both identities and both nonces. */
    fun pairingKey(privateKey: X25519PrivateKeyParameters, peerPublicKey: ByteArray, clientNonce: ByteArray,
                   serverNonce: ByteArray, deviceId: UUID, hostId: UUID): ByteArray {
        require(peerPublicKey.size == 32) { "Invalid public key" }
        val agreement = X25519Agreement()
        agreement.init(privateKey)
        val shared = ByteArray(agreement.agreementSize)
        // Throws on an all-zero (low-order point) result, as CryptoKit does.
        agreement.calculateAgreement(X25519PublicKeyParameters(peerPublicKey, 0), shared, 0)
        return hkdf(shared, clientNonce + serverNonce, "MacRemote-pairing-v1".toByteArray() + deviceId.bytes() + hostId.bytes())
    }

    enum class Role(val label: String) { SERVER("server"), CLIENT("client") }

    fun proof(role: Role, key: ByteArray, deviceId: UUID, hostId: UUID, clientNonce: ByteArray, serverNonce: ByteArray): ByteArray {
        val mac = HMac(SHA256Digest())
        mac.init(KeyParameter(key))
        val message = "MacRemote-auth-v1-${role.label}".toByteArray() + deviceId.bytes() + hostId.bytes() + clientNonce + serverNonce
        mac.update(message, 0, message.size)
        return ByteArray(mac.macSize).also { mac.doFinal(it, 0) }
    }

    fun verifyProof(candidate: ByteArray, role: Role, key: ByteArray, deviceId: UUID, hostId: UUID,
                    clientNonce: ByteArray, serverNonce: ByteArray): Boolean =
        MessageDigest.isEqual(candidate, proof(role, key, deviceId, hostId, clientNonce, serverNonce))

    /** (clientToServer, serverToClient) session keys. */
    fun sessionKeys(key: ByteArray, clientNonce: ByteArray, serverNonce: ByteArray): Pair<ByteArray, ByteArray> {
        val salt = clientNonce + serverNonce
        return hkdf(key, salt, "MacRemote-session-v1-c2s".toByteArray()) to hkdf(key, salt, "MacRemote-session-v1-s2c".toByteArray())
    }
}

fun UUID.bytes(): ByteArray = ByteBuffer.allocate(16).putLong(mostSignificantBits).putLong(leastSignificantBits).array()

/**
 * ChaCha20-Poly1305 with per-direction keys and implicit 64-bit counters as nonces
 * (4 zero bytes + big-endian counter). Any replayed, dropped or tampered frame fails.
 */
class SessionCipher(private val sendKey: ByteArray, private val receiveKey: ByteArray) {
    class AuthenticationFailed : Exception("Authentication failed")

    private var sendCounter = 0L
    private var receiveCounter = 0L

    @Synchronized
    fun seal(plaintext: ByteArray): ByteArray {
        val out = run(true, sendKey, sendCounter, plaintext)
        sendCounter++
        return out
    }

    @Synchronized
    fun open(frame: ByteArray): ByteArray {
        if (frame.size < TAG_LENGTH) throw AuthenticationFailed()
        val out = try {
            run(false, receiveKey, receiveCounter, frame)
        } catch (e: Exception) {
            throw AuthenticationFailed()
        }
        receiveCounter++
        return out
    }

    private fun run(encrypt: Boolean, key: ByteArray, counter: Long, input: ByteArray): ByteArray {
        val cipher = ChaCha20Poly1305()
        cipher.init(encrypt, AEADParameters(KeyParameter(key), TAG_LENGTH * 8, nonce(counter)))
        val output = ByteArray(cipher.getOutputSize(input.size))
        val n = cipher.processBytes(input, 0, input.size, output, 0)
        val total = n + cipher.doFinal(output, n)
        return if (total == output.size) output else output.copyOf(total)
    }

    companion object {
        const val TAG_LENGTH = 16
        fun nonce(counter: Long): ByteArray = ByteBuffer.allocate(12).putInt(0).putLong(counter).array()
    }
}
