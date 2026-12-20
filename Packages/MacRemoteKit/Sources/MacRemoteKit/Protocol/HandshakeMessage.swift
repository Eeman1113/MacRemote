import Foundation

/// Plaintext messages exchanged before the encrypted channel exists.
///
/// Pairing (first contact, mutual user confirmation of a 6-digit code):
/// ```
/// phone → mac  pairRequest   deviceID, name, commitment = H(phonePublicKey ‖ phoneNonce)
/// mac → phone  pairChallenge hostID, name, macPublicKey, macNonce
/// phone → mac  pairReveal    phonePublicKey, phoneNonce      (mac verifies commitment)
///              both screens show the same code; the user confirms on both devices
/// phone → mac  pairConfirm
/// mac → phone  pairResult    accepted / rejected
/// ```
/// Authentication (every connection, also right after pairing):
/// ```
/// phone → mac  hello         deviceID, protocolVersion, clientNonce
/// mac → phone  challenge     hostID, serverNonce, serverProof = HMAC(key, …)
/// phone → mac  finish        clientProof = HMAC(key, …)
/// mac → phone  authenticated (both switch to the encrypted channel)
/// ```
public enum HandshakeMessage: Equatable, Sendable {
    case pairRequest(PairRequest)
    case pairChallenge(PairChallenge)
    case pairReveal(PairReveal)
    case pairConfirm
    case pairResult(accepted: Bool)
    case hello(ClientHello)
    case challenge(ServerChallenge)
    case finish(ClientFinish)
    case authenticated
    case failure(HandshakeFailure)
}

public struct PairRequest: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var deviceID: UUID
    public var deviceName: String
    public var commitment: Data
}

public struct PairChallenge: Codable, Equatable, Sendable {
    public var hostID: UUID
    public var hostName: String
    public var publicKey: Data
    public var nonce: Data
}

public struct PairReveal: Codable, Equatable, Sendable {
    public var publicKey: Data
    public var nonce: Data
}

public struct ClientHello: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var deviceID: UUID
    public var nonce: Data
}

public struct ServerChallenge: Codable, Equatable, Sendable {
    public var hostID: UUID
    public var hostName: String
    public var nonce: Data
    public var proof: Data
}

public struct ClientFinish: Codable, Equatable, Sendable {
    public var proof: Data
}

public struct HandshakeFailure: Codable, Equatable, Sendable, Error {
    public enum Reason: String, Codable, Sendable {
        case unsupportedVersion
        /// The Mac doesn't trust this phone (never paired, or revoked).
        case unknownDevice
        case authenticationFailed
        case pairingRejected
        case pairingUnavailable
        case protocolViolation
        case busy
    }

    public var reason: Reason
    public var message: String

    public init(_ reason: Reason, _ message: String) {
        self.reason = reason
        self.message = message
    }
}

extension HandshakeMessage: Codable {
    private enum Key: String, CodingKey { case type, body }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .type) {
        case "pairRequest": self = .pairRequest(try c.decode(PairRequest.self, forKey: .body))
        case "pairChallenge": self = .pairChallenge(try c.decode(PairChallenge.self, forKey: .body))
        case "pairReveal": self = .pairReveal(try c.decode(PairReveal.self, forKey: .body))
        case "pairConfirm": self = .pairConfirm
        case "pairResult": self = .pairResult(accepted: try c.decode(Bool.self, forKey: .body))
        case "hello": self = .hello(try c.decode(ClientHello.self, forKey: .body))
        case "challenge": self = .challenge(try c.decode(ServerChallenge.self, forKey: .body))
        case "finish": self = .finish(try c.decode(ClientFinish.self, forKey: .body))
        case "authenticated": self = .authenticated
        case "failure": self = .failure(try c.decode(HandshakeFailure.self, forKey: .body))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown handshake message \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .pairRequest(let v): try c.encode("pairRequest", forKey: .type); try c.encode(v, forKey: .body)
        case .pairChallenge(let v): try c.encode("pairChallenge", forKey: .type); try c.encode(v, forKey: .body)
        case .pairReveal(let v): try c.encode("pairReveal", forKey: .type); try c.encode(v, forKey: .body)
        case .pairConfirm: try c.encode("pairConfirm", forKey: .type)
        case .pairResult(let accepted): try c.encode("pairResult", forKey: .type); try c.encode(accepted, forKey: .body)
        case .hello(let v): try c.encode("hello", forKey: .type); try c.encode(v, forKey: .body)
        case .challenge(let v): try c.encode("challenge", forKey: .type); try c.encode(v, forKey: .body)
        case .finish(let v): try c.encode("finish", forKey: .type); try c.encode(v, forKey: .body)
        case .authenticated: try c.encode("authenticated", forKey: .type)
        case .failure(let v): try c.encode("failure", forKey: .type); try c.encode(v, forKey: .body)
        }
    }
}
