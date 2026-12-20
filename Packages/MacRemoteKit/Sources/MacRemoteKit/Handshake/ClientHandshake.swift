import CryptoKit
import Foundation

/// Phone-side handshake state machine. Pure logic: the caller feeds messages in and performs the actions out.
public struct ClientHandshake {
    public enum Mode {
        /// First contact with this Mac.
        case pair
        /// Reconnect to a trusted Mac.
        case authenticate(PairedPeer)
    }

    public enum Action {
        case send(HandshakeMessage)
        /// Show the code to the user; answer with `confirmCode()` once they verify it matches the Mac.
        case showCode(code: String, hostName: String)
        /// Persist this newly trusted Mac.
        case paired(PairedPeer)
        /// Switch the connection to the encrypted channel.
        case established(host: PairedPeer, hostName: String, cipher: SessionCipher)
        case failed(HandshakeFailure)
    }

    private enum State {
        case idle
        case awaitingPairChallenge(privateKey: Curve25519.KeyAgreement.PrivateKey, nonce: Data)
        case awaitingPairResult(host: PairedPeer, confirmed: Bool)
        case awaitingChallenge(host: PairedPeer, nonce: Data)
        case awaitingAuthenticated(host: PairedPeer, hostName: String, cipher: SessionCipher)
        case established
        case failed
    }

    public let deviceID: UUID
    public let deviceName: String
    private let mode: Mode
    private var state = State.idle

    public init(deviceID: UUID, deviceName: String, mode: Mode) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.mode = mode
    }

    /// The first message to send once the connection is ready.
    public mutating func start() -> HandshakeMessage {
        switch mode {
        case .pair:
            let key = Curve25519.KeyAgreement.PrivateKey()
            let nonce = PairingCrypto.randomNonce()
            state = .awaitingPairChallenge(privateKey: key, nonce: nonce)
            return .pairRequest(PairRequest(protocolVersion: ProtocolInfo.version, deviceID: deviceID,
                                            deviceName: String(deviceName.prefix(64)),
                                            commitment: PairingCrypto.commitment(publicKey: key.publicKey.rawRepresentation, nonce: nonce)))
        case .authenticate(let host):
            return hello(host: host)
        }
    }

    public mutating func receive(_ message: HandshakeMessage) -> [Action] {
        switch (state, message) {
        case (_, .failure(let failure)):
            state = .failed
            return [.failed(failure)]

        case (.awaitingPairChallenge(let privateKey, let clientNonce), .pairChallenge(let challenge)):
            guard challenge.nonce.count == PairingCrypto.nonceLength,
                  let key = try? PairingCrypto.pairingKey(privateKey: privateKey, peerPublicKey: challenge.publicKey,
                                                          clientNonce: clientNonce, serverNonce: challenge.nonce,
                                                          deviceID: deviceID, hostID: challenge.hostID) else {
                return fail("The Mac sent an invalid pairing challenge.")
            }
            let clientPublicKey = privateKey.publicKey.rawRepresentation
            let code = PairingCrypto.shortCode(clientPublicKey: clientPublicKey, serverPublicKey: challenge.publicKey,
                                               clientNonce: clientNonce, serverNonce: challenge.nonce)
            state = .awaitingPairResult(host: PairedPeer(id: challenge.hostID, name: challenge.hostName, key: key), confirmed: false)
            return [.send(.pairReveal(PairReveal(publicKey: clientPublicKey, nonce: clientNonce))),
                    .showCode(code: code, hostName: challenge.hostName)]

        case (.awaitingPairResult(let host, true), .pairResult(accepted: true)):
            return [.paired(host), .send(hello(host: host))]

        case (.awaitingPairResult, .pairResult(accepted: false)):
            state = .failed
            return [.failed(HandshakeFailure(.pairingRejected, "Pairing was declined on the Mac."))]

        case (.awaitingChallenge(let host, let clientNonce), .challenge(let challenge)):
            guard challenge.hostID == host.id,
                  PairingCrypto.verifyProof(challenge.proof, role: .server, key: host.key, deviceID: deviceID, hostID: host.id,
                                            clientNonce: clientNonce, serverNonce: challenge.nonce) else {
                state = .failed
                return [.failed(HandshakeFailure(.authenticationFailed, "This Mac couldn’t prove its identity."))]
            }
            let proof = PairingCrypto.proof(role: .client, key: host.key, deviceID: deviceID, hostID: host.id,
                                            clientNonce: clientNonce, serverNonce: challenge.nonce)
            let keys = PairingCrypto.sessionKeys(key: host.key, clientNonce: clientNonce, serverNonce: challenge.nonce)
            state = .awaitingAuthenticated(host: host, hostName: challenge.hostName,
                                           cipher: SessionCipher(sendKey: keys.clientToServer, receiveKey: keys.serverToClient))
            return [.send(.finish(ClientFinish(proof: proof)))]

        case (.awaitingAuthenticated(let host, let hostName, let cipher), .authenticated):
            state = .established
            return [.established(host: host, hostName: hostName, cipher: cipher)]

        default:
            return fail("Unexpected response from the Mac.")
        }
    }

    /// The user verified that the code on the phone matches the code on the Mac.
    public mutating func confirmCode() -> [Action] {
        guard case .awaitingPairResult(let host, false) = state else { return [] }
        state = .awaitingPairResult(host: host, confirmed: true)
        return [.send(.pairConfirm)]
    }

    private mutating func hello(host: PairedPeer) -> HandshakeMessage {
        let nonce = PairingCrypto.randomNonce()
        state = .awaitingChallenge(host: host, nonce: nonce)
        return .hello(ClientHello(protocolVersion: ProtocolInfo.version, deviceID: deviceID, nonce: nonce))
    }

    private mutating func fail(_ message: String) -> [Action] {
        state = .failed
        return [.failed(HandshakeFailure(.protocolViolation, message))]
    }
}
