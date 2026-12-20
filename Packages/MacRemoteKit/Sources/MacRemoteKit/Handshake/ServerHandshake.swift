import CryptoKit
import Foundation

/// A pairing request waiting for the Mac user's decision.
public struct PairingApprovalRequest: Equatable, Sendable {
    public var deviceID: UUID
    public var deviceName: String
    public var code: String
}

/// Host-side handshake state machine. Pure logic: the caller feeds messages in and performs the actions out.
public struct ServerHandshake {
    public enum Action {
        case send(HandshakeMessage)
        /// Ask the Mac user to compare the code and approve. Answer with `userDecided(approved:)`.
        case requestApproval(PairingApprovalRequest)
        /// Persist this newly trusted device.
        case paired(PairedPeer)
        /// Authentication succeeded; switch the connection to the encrypted channel.
        case established(peer: PairedPeer, cipher: SessionCipher)
        /// Send the failure (already included as a `.send` before this) and close the connection.
        case close(HandshakeFailure)
    }

    private enum State {
        case awaitingFirstMessage
        case awaitingReveal(request: PairRequest, privateKey: Curve25519.KeyAgreement.PrivateKey, nonce: Data)
        case awaitingConfirmations(peer: PairedPeer, userApproved: Bool, clientConfirmed: Bool)
        case awaitingHello(justPaired: PairedPeer)
        case awaitingFinish(peer: PairedPeer, clientNonce: Data, serverNonce: Data)
        case established
        case closed
    }

    public let hostID: UUID
    public let hostName: String
    private let pairingAllowed: () -> Bool
    private let lookupPeer: (UUID) -> PairedPeer?
    private var state = State.awaitingFirstMessage

    public init(hostID: UUID, hostName: String, pairingAllowed: @escaping () -> Bool, lookupPeer: @escaping (UUID) -> PairedPeer?) {
        self.hostID = hostID
        self.hostName = hostName
        self.pairingAllowed = pairingAllowed
        self.lookupPeer = lookupPeer
    }

    public var isEstablished: Bool {
        if case .established = state { true } else { false }
    }

    /// True while a pairing exchange is in progress (used for a longer timeout).
    public var isPairing: Bool {
        switch state {
        case .awaitingReveal, .awaitingConfirmations: true
        default: false
        }
    }

    public mutating func receive(_ message: HandshakeMessage) -> [Action] {
        switch (state, message) {
        case (.awaitingFirstMessage, .pairRequest(let request)):
            guard request.protocolVersion == ProtocolInfo.version else {
                return fail(.unsupportedVersion, "This Mac speaks protocol v\(ProtocolInfo.version). Update MacRemote on both devices.")
            }
            guard pairingAllowed() else {
                return fail(.pairingUnavailable, "Pairing is turned off on this Mac. Turn on “Allow New iPhones” in the MacRemote menu.")
            }
            guard request.commitment.count == 32, !request.deviceName.isEmpty, request.deviceName.count <= 64 else {
                return fail(.protocolViolation, "Malformed pairing request.")
            }
            let key = Curve25519.KeyAgreement.PrivateKey()
            let nonce = PairingCrypto.randomNonce()
            state = .awaitingReveal(request: request, privateKey: key, nonce: nonce)
            return [.send(.pairChallenge(PairChallenge(hostID: hostID, hostName: hostName,
                                                       publicKey: key.publicKey.rawRepresentation, nonce: nonce)))]

        case (.awaitingReveal(let request, let privateKey, let serverNonce), .pairReveal(let reveal)):
            guard reveal.nonce.count == PairingCrypto.nonceLength,
                  PairingCrypto.commitment(publicKey: reveal.publicKey, nonce: reveal.nonce) == request.commitment else {
                return fail(.protocolViolation, "Pairing commitment did not match.")
            }
            let serverPublicKey = privateKey.publicKey.rawRepresentation
            guard let key = try? PairingCrypto.pairingKey(privateKey: privateKey, peerPublicKey: reveal.publicKey,
                                                          clientNonce: reveal.nonce, serverNonce: serverNonce,
                                                          deviceID: request.deviceID, hostID: hostID) else {
                return fail(.protocolViolation, "Invalid public key.")
            }
            let code = PairingCrypto.shortCode(clientPublicKey: reveal.publicKey, serverPublicKey: serverPublicKey,
                                               clientNonce: reveal.nonce, serverNonce: serverNonce)
            let peer = PairedPeer(id: request.deviceID, name: request.deviceName, key: key)
            state = .awaitingConfirmations(peer: peer, userApproved: false, clientConfirmed: false)
            return [.requestApproval(PairingApprovalRequest(deviceID: request.deviceID, deviceName: request.deviceName, code: code))]

        case (.awaitingConfirmations(let peer, let userApproved, _), .pairConfirm):
            state = .awaitingConfirmations(peer: peer, userApproved: userApproved, clientConfirmed: true)
            return completePairingIfReady()

        case (.awaitingFirstMessage, .hello(let hello)):
            guard let peer = lookupPeer(hello.deviceID) else {
                return fail(.unknownDevice, "This Mac doesn’t trust this iPhone anymore. Pair again to continue.")
            }
            return challenge(peer: peer, hello: hello)

        case (.awaitingHello(let peer), .hello(let hello)):
            guard hello.deviceID == peer.id else { return fail(.protocolViolation, "Unexpected device after pairing.") }
            return challenge(peer: peer, hello: hello)

        case (.awaitingFinish(let peer, let clientNonce, let serverNonce), .finish(let finish)):
            guard PairingCrypto.verifyProof(finish.proof, role: .client, key: peer.key, deviceID: peer.id, hostID: hostID,
                                            clientNonce: clientNonce, serverNonce: serverNonce) else {
                return fail(.authenticationFailed, "Authentication failed.")
            }
            let keys = PairingCrypto.sessionKeys(key: peer.key, clientNonce: clientNonce, serverNonce: serverNonce)
            state = .established
            return [.send(.authenticated),
                    .established(peer: peer, cipher: SessionCipher(sendKey: keys.serverToClient, receiveKey: keys.clientToServer))]

        case (.closed, _):
            return []

        default:
            return fail(.protocolViolation, "Unexpected handshake message.")
        }
    }

    /// The Mac user's answer to `.requestApproval`.
    public mutating func userDecided(approved: Bool) -> [Action] {
        guard case .awaitingConfirmations(let peer, _, let clientConfirmed) = state else { return [] }
        guard approved else { return fail(.pairingRejected, "Pairing was declined on the Mac.") }
        state = .awaitingConfirmations(peer: peer, userApproved: true, clientConfirmed: clientConfirmed)
        return completePairingIfReady()
    }

    private mutating func completePairingIfReady() -> [Action] {
        guard case .awaitingConfirmations(let peer, true, true) = state else { return [] }
        state = .awaitingHello(justPaired: peer)
        return [.paired(peer), .send(.pairResult(accepted: true))]
    }

    private mutating func challenge(peer: PairedPeer, hello: ClientHello) -> [Action] {
        guard hello.protocolVersion == ProtocolInfo.version else {
            return fail(.unsupportedVersion, "This Mac speaks protocol v\(ProtocolInfo.version). Update MacRemote on both devices.")
        }
        guard hello.nonce.count == PairingCrypto.nonceLength else { return fail(.protocolViolation, "Malformed hello.") }
        let serverNonce = PairingCrypto.randomNonce()
        let proof = PairingCrypto.proof(role: .server, key: peer.key, deviceID: peer.id, hostID: hostID,
                                        clientNonce: hello.nonce, serverNonce: serverNonce)
        state = .awaitingFinish(peer: peer, clientNonce: hello.nonce, serverNonce: serverNonce)
        return [.send(.challenge(ServerChallenge(hostID: hostID, hostName: hostName, nonce: serverNonce, proof: proof)))]
    }

    private mutating func fail(_ reason: HandshakeFailure.Reason, _ message: String) -> [Action] {
        state = .closed
        let failure = HandshakeFailure(reason, message)
        return [.send(.failure(failure)), .close(failure)]
    }
}
