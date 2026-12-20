import CryptoKit
import Foundation

/// A device that completed pairing. The 32-byte key is the long-term shared secret and lives only in the Keychain.
public struct PairedPeer: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var key: Data
    public var pairedAt: Date

    public init(id: UUID, name: String, key: Data, pairedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.key = key
        self.pairedAt = pairedAt
    }
}

/// Primitives for the commitment-based pairing (short authentication string) and session authentication.
///
/// Pairing is an X25519 key agreement where the phone commits to its public key before seeing the Mac's.
/// That stops an active attacker from choosing keys that produce a matching code, so a man-in-the-middle
/// succeeds with probability 10⁻⁶ per attempt. Both users confirm the code, so neither side trusts blindly.
public enum PairingCrypto {
    public static let nonceLength = 32
    public static let keyLength = 32

    public static func randomNonce() -> Data {
        var bytes = [UInt8](repeating: 0, count: nonceLength)
        var rng = SystemRandomNumberGenerator()
        for i in bytes.indices { bytes[i] = rng.next() }
        return Data(bytes)
    }

    public static func commitment(publicKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: Data("MacRemote-commit-v1".utf8) + publicKey + nonce))
    }

    /// The 6-digit code both devices display.
    public static func shortCode(clientPublicKey: Data, serverPublicKey: Data, clientNonce: Data, serverNonce: Data) -> String {
        let digest = SHA256.hash(data: Data("MacRemote-sas-v1".utf8) + clientPublicKey + serverPublicKey + clientNonce + serverNonce)
        let value = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06u", value % 1_000_000)
    }

    /// Long-term pairing key, bound to both identities and both nonces.
    public static func pairingKey(privateKey: Curve25519.KeyAgreement.PrivateKey, peerPublicKey: Data,
                                  clientNonce: Data, serverNonce: Data, deviceID: UUID, hostID: UUID) throws -> Data {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: clientNonce + serverNonce,
            sharedInfo: Data("MacRemote-pairing-v1".utf8) + deviceID.bytes + hostID.bytes,
            outputByteCount: keyLength
        )
        return key.withUnsafeBytes { Data($0) }
    }

    // MARK: Session authentication

    enum Role: String { case server, client }

    static func proof(role: Role, key: Data, deviceID: UUID, hostID: UUID, clientNonce: Data, serverNonce: Data) -> Data {
        let message = Data("MacRemote-auth-v1-\(role.rawValue)".utf8) + deviceID.bytes + hostID.bytes + clientNonce + serverNonce
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }

    static func verifyProof(_ candidate: Data, role: Role, key: Data, deviceID: UUID, hostID: UUID,
                            clientNonce: Data, serverNonce: Data) -> Bool {
        let message = Data("MacRemote-auth-v1-\(role.rawValue)".utf8) + deviceID.bytes + hostID.bytes + clientNonce + serverNonce
        return HMAC<SHA256>.isValidAuthenticationCode(candidate, authenticating: message, using: SymmetricKey(data: key))
    }

    static func sessionKeys(key: Data, clientNonce: Data, serverNonce: Data) -> (clientToServer: SymmetricKey, serverToClient: SymmetricKey) {
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: clientNonce + serverNonce,
                                   info: Data("MacRemote-session-v1-\(label)".utf8), outputByteCount: 32)
        }
        return (derive("c2s"), derive("s2c"))
    }
}

extension UUID {
    var bytes: Data {
        withUnsafeBytes(of: uuid) { Data($0) }
    }
}
