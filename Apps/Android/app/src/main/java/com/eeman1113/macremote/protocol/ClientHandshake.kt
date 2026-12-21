package com.eeman1113.macremote.protocol

import java.util.UUID

/** Phone-side handshake state machine (port of MacRemoteKit `ClientHandshake`). Pure logic, not thread-safe. */
class ClientHandshake(private val deviceId: UUID, private val deviceName: String, private val mode: Mode) {
    sealed class Mode {
        data object Pair : Mode()
        data class Authenticate(val peer: PairedPeer) : Mode()
    }

    sealed class Action {
        data class Send(val message: HandshakeMessage) : Action()
        data class ShowCode(val code: String, val hostName: String) : Action()
        data class Paired(val peer: PairedPeer) : Action()
        class Established(val host: PairedPeer, val hostName: String, val cipher: SessionCipher) : Action()
        data class Failed(val reason: String, val message: String) : Action()
    }

    private sealed class State {
        data object Idle : State()
        class AwaitingPairChallenge(val keyPair: PairingCrypto.KeyPair, val nonce: ByteArray) : State()
        class AwaitingPairResult(val host: PairedPeer, val confirmed: Boolean) : State()
        class AwaitingChallenge(val host: PairedPeer, val nonce: ByteArray) : State()
        class AwaitingAuthenticated(val host: PairedPeer, val hostName: String, val cipher: SessionCipher) : State()
        data object Established : State()
        data object Failed : State()
    }

    private var state: State = State.Idle

    fun start(): HandshakeMessage = when (mode) {
        Mode.Pair -> {
            val keyPair = PairingCrypto.generateKeyPair()
            val nonce = PairingCrypto.randomNonce()
            state = State.AwaitingPairChallenge(keyPair, nonce)
            HandshakeMessage.PairRequest(ProtocolInfo.VERSION, deviceId, truncate(deviceName),
                PairingCrypto.commitment(keyPair.publicKey, nonce))
        }
        is Mode.Authenticate -> hello(mode.peer)
    }

    fun receive(message: HandshakeMessage): List<Action> {
        val current = state
        if (message is HandshakeMessage.Failure) {
            state = State.Failed
            return listOf(Action.Failed(message.reason, message.message))
        }
        return when {
            current is State.AwaitingPairChallenge && message is HandshakeMessage.PairChallenge -> {
                val key = try {
                    require(message.nonce.size == PairingCrypto.NONCE_LENGTH)
                    PairingCrypto.pairingKey(current.keyPair.privateKey, message.publicKey, current.nonce, message.nonce,
                        deviceId, message.hostId)
                } catch (e: Exception) {
                    return fail("The Mac sent an invalid pairing challenge.")
                }
                val code = PairingCrypto.shortCode(current.keyPair.publicKey, message.publicKey, current.nonce, message.nonce)
                state = State.AwaitingPairResult(PairedPeer(message.hostId, message.hostName, key), confirmed = false)
                listOf(Action.Send(HandshakeMessage.PairReveal(current.keyPair.publicKey, current.nonce)),
                    Action.ShowCode(code, message.hostName))
            }
            current is State.AwaitingPairResult && current.confirmed && message is HandshakeMessage.PairResult && message.accepted ->
                listOf(Action.Paired(current.host), Action.Send(hello(current.host)))
            current is State.AwaitingPairResult && message is HandshakeMessage.PairResult && !message.accepted -> {
                state = State.Failed
                listOf(Action.Failed("pairingRejected", "Pairing was declined on the Mac."))
            }
            current is State.AwaitingChallenge && message is HandshakeMessage.Challenge -> {
                val host = current.host
                if (message.hostId != host.id || !PairingCrypto.verifyProof(message.proof, PairingCrypto.Role.SERVER, host.key,
                        deviceId, host.id, current.nonce, message.nonce)) {
                    state = State.Failed
                    return listOf(Action.Failed("authenticationFailed", "This Mac couldn’t prove its identity."))
                }
                val proof = PairingCrypto.proof(PairingCrypto.Role.CLIENT, host.key, deviceId, host.id, current.nonce, message.nonce)
                val (c2s, s2c) = PairingCrypto.sessionKeys(host.key, current.nonce, message.nonce)
                state = State.AwaitingAuthenticated(host, message.hostName, SessionCipher(sendKey = c2s, receiveKey = s2c))
                listOf(Action.Send(HandshakeMessage.Finish(proof)))
            }
            current is State.AwaitingAuthenticated && message is HandshakeMessage.Authenticated -> {
                state = State.Established
                listOf(Action.Established(current.host, current.hostName, current.cipher))
            }
            else -> fail("Unexpected response from the Mac.")
        }
    }

    /** The user verified that the code on the phone matches the Mac's. */
    fun confirmCode(): List<Action> {
        val current = state
        if (current !is State.AwaitingPairResult || current.confirmed) return emptyList()
        state = State.AwaitingPairResult(current.host, confirmed = true)
        return listOf(Action.Send(HandshakeMessage.PairConfirm))
    }

    private fun hello(host: PairedPeer): HandshakeMessage {
        val nonce = PairingCrypto.randomNonce()
        state = State.AwaitingChallenge(host, nonce)
        return HandshakeMessage.Hello(ProtocolInfo.VERSION, deviceId, nonce)
    }

    private fun fail(message: String): List<Action> {
        state = State.Failed
        return listOf(Action.Failed("protocolViolation", message))
    }

    private fun truncate(name: String): String {
        // Swift counts grapheme clusters; trimming by code points keeps us well under the Mac's 64 limit.
        val trimmed = name.trim().ifEmpty { "Android" }
        val points = trimmed.codePoints().toArray()
        return if (points.size <= 64) trimmed else String(points, 0, 64)
    }
}
