import CryptoKit
import Foundation
import Testing
@testable import MacRemoteKit

@Suite("Framing")
struct FramingTests {
    @Test("Frames split across arbitrary chunk boundaries are reassembled")
    func reassembly() throws {
        let payloads = [Data("hello".utf8), Data(), Data(repeating: 7, count: 70_000), Data("end".utf8)]
        let stream = try payloads.map(FrameCodec.encode).reduce(Data(), +)
        for chunkSize in [1, 3, 4, 5, 1024, stream.count] {
            var decoder = FrameDecoder()
            var output: [Data] = []
            var index = 0
            while index < stream.count {
                let end = min(index + chunkSize, stream.count)
                output += try decoder.append(stream.subdata(in: index..<end))
                index = end
            }
            #expect(output == payloads)
        }
    }

    @Test("Oversized frames are rejected before buffering")
    func oversized() {
        var decoder = FrameDecoder(maxFrameSize: 16)
        #expect(throws: FrameCodec.FrameError.frameTooLarge(17)) {
            try decoder.append(Data([0, 0, 0, 17]))
        }
        #expect(throws: FrameCodec.FrameError.self) {
            try FrameCodec.encode(Data(count: ProtocolInfo.maxFrameSize + 1))
        }
    }
}

@Suite("Session cipher")
struct CipherTests {
    static func pair() -> (SessionCipher, SessionCipher) {
        let a = SymmetricKey(size: .bits256), b = SymmetricKey(size: .bits256)
        return (SessionCipher(sendKey: a, receiveKey: b), SessionCipher(sendKey: b, receiveKey: a))
    }

    @Test("Messages decrypt in order")
    func roundTrip() throws {
        var (phone, mac) = Self.pair()
        for i in 0..<5 {
            let message = Data("message \(i)".utf8)
            #expect(try mac.open(phone.seal(message)) == message)
            #expect(try phone.open(mac.seal(message)) == message)
        }
    }

    @Test("Replayed frames fail")
    func replay() throws {
        var (phone, mac) = Self.pair()
        let frame = try phone.seal(Data("play".utf8))
        _ = try mac.open(frame)
        #expect(throws: SessionCipher.CipherError.authenticationFailed) { try mac.open(frame) }
    }

    @Test("Reordered frames fail")
    func reorder() throws {
        var (phone, mac) = Self.pair()
        _ = try phone.seal(Data("first".utf8))
        let second = try phone.seal(Data("second".utf8))
        #expect(throws: SessionCipher.CipherError.authenticationFailed) { try mac.open(second) }
    }

    @Test("Tampered frames fail")
    func tamper() throws {
        var (phone, mac) = Self.pair()
        var frame = try phone.seal(Data("volume 0.1".utf8))
        frame[0] ^= 0x01
        #expect(throws: SessionCipher.CipherError.authenticationFailed) { try mac.open(frame) }
        #expect(throws: SessionCipher.CipherError.frameTooShort) { try mac.open(Data(count: 3)) }
    }

    @Test("A frame for one direction can't be reflected back")
    func reflection() throws {
        var (phone, _) = Self.pair()
        let frame = try phone.seal(Data("x".utf8))
        #expect(throws: SessionCipher.CipherError.authenticationFailed) { try phone.open(frame) }
    }
}

@Suite("Pairing crypto")
struct PairingCryptoTests {
    @Test("Short code is six digits and depends on every input")
    func shortCode() {
        let k1 = Data(repeating: 1, count: 32), k2 = Data(repeating: 2, count: 32)
        let n1 = Data(repeating: 3, count: 32), n2 = Data(repeating: 4, count: 32)
        let code = PairingCrypto.shortCode(clientPublicKey: k1, serverPublicKey: k2, clientNonce: n1, serverNonce: n2)
        #expect(code.count == 6 && code.allSatisfy(\.isNumber))
        #expect(code != PairingCrypto.shortCode(clientPublicKey: k2, serverPublicKey: k1, clientNonce: n1, serverNonce: n2))
        #expect(code != PairingCrypto.shortCode(clientPublicKey: k1, serverPublicKey: k2, clientNonce: n2, serverNonce: n1))
    }

    @Test("Nonces are random")
    func nonces() {
        #expect(PairingCrypto.randomNonce() != PairingCrypto.randomNonce())
        #expect(PairingCrypto.randomNonce().count == 32)
    }
}
