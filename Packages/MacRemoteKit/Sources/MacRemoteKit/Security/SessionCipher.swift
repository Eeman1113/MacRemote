import CryptoKit
import Foundation

/// Authenticated encryption for an established session (ChaCha20-Poly1305).
///
/// Each direction has its own key and a 64-bit message counter used as the nonce. The counter is never
/// sent: a replayed, dropped, reordered or tampered frame fails authentication and the session is closed.
public struct SessionCipher: Sendable {
    public enum CipherError: Error, Equatable {
        case authenticationFailed
        case counterExhausted
        case frameTooShort
    }

    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    static let tagLength = 16

    init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    public mutating func seal(_ plaintext: Data) throws -> Data {
        guard sendCounter < .max else { throw CipherError.counterExhausted }
        let box = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: Self.nonce(sendCounter))
        sendCounter += 1
        return Data(box.ciphertext) + Data(box.tag)
    }

    public mutating func open(_ frame: Data) throws -> Data {
        guard frame.count >= Self.tagLength else { throw CipherError.frameTooShort }
        guard receiveCounter < .max else { throw CipherError.counterExhausted }
        do {
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(receiveCounter),
                                               ciphertext: Data(frame.dropLast(Self.tagLength)),
                                               tag: Data(frame.suffix(Self.tagLength)))
            let plaintext = try ChaChaPoly.open(box, using: receiveKey)
            receiveCounter += 1
            return plaintext
        } catch {
            throw CipherError.authenticationFailed
        }
    }

    private static func nonce(_ counter: UInt64) -> ChaChaPoly.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        withUnsafeBytes(of: counter.bigEndian) { bytes.replaceSubrange(4..<12, with: $0) }
        return try! ChaChaPoly.Nonce(data: bytes)
    }
}
