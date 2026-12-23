import Foundation
import Network
import os

/// A framed TCP connection that starts in plaintext handshake mode and is upgraded to the encrypted channel.
///
/// All callbacks are delivered on the main actor; the underlying `NWConnection` runs on the main queue.
@MainActor
public final class SecureConnection {
    public enum CloseReason: Sendable, Equatable {
        case local
        case remoteClosed
        case failed(String)
    }

    public let connection: NWConnection
    public var onReady: (() -> Void)?
    public var onHandshake: ((HandshakeMessage) -> Void)?
    public var onMessage: ((WireMessage) -> Void)?
    /// Binary payloads (Window video fragments). They share the session's encryption and counters.
    public var onBinary: ((Data) -> Void)?
    public var onClose: ((CloseReason) -> Void)?

    private var decoder = FrameDecoder()
    private var cipher: SessionCipher?
    private var isClosed = false
    /// Bytes handed to the socket that the network stack hasn't taken yet — the sender's backpressure signal.
    public private(set) var unsentBytes = 0
    private static let log = Logger(subsystem: "MacRemoteKit", category: "SecureConnection")

    public init(connection: NWConnection) {
        self.connection = connection
    }

    /// TCP parameters used by both sides.
    ///
    /// - Parameter peerToPeer: also advertise, browse and connect over AWDL (direct Wi-Fi, no router). Off by
    ///   default: AWDL is the link AirDrop, Sidecar and Universal Control use, and keeping it busy with
    ///   discovery and video makes AirDrop fail. Over a shared Wi-Fi network it isn't needed.
    public nonisolated static func parameters(peerToPeer: Bool = false) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = peerToPeer
        parameters.serviceClass = .responsiveData
        return parameters
    }

    public var isEncrypted: Bool { cipher != nil }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        connection.start(queue: .main)
        receive()
    }

    public func sendHandshake(_ message: HandshakeMessage) {
        guard cipher == nil else { return }
        do {
            write(try WireCoding.encode(message))
        } catch {
            close(.failed("Encoding failed: \(error)"))
        }
    }

    /// Switch to the encrypted channel. Every frame after this point is sealed.
    public func upgrade(with cipher: SessionCipher) {
        self.cipher = cipher
    }

    public func send(_ message: WireMessage) {
        guard var cipher else { return }
        do {
            let sealed = try cipher.seal(try WireCoding.encode(message))
            self.cipher = cipher
            write(sealed)
        } catch {
            close(.failed("Encryption failed: \(error)"))
        }
    }

    /// Sends a binary payload (e.g. a Window video fragment) through the encrypted channel.
    /// The first byte must be a non-JSON marker such as `WindowVideoPacket.marker`.
    public func sendBinary(_ payload: Data) {
        guard var cipher, payload.first != UInt8(ascii: "{") else { return }
        do {
            let sealed = try cipher.seal(payload)
            self.cipher = cipher
            write(sealed)
        } catch {
            close(.failed("Encryption failed: \(error)"))
        }
    }

    public func close(_ reason: CloseReason = .local) {
        guard !isClosed else { return }
        isClosed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose?(reason)
        onClose = nil
        onMessage = nil
        onBinary = nil
        onHandshake = nil
        onReady = nil
    }

    private func write(_ payload: Data) {
        guard !isClosed else { return }
        do {
            let frame = try FrameCodec.encode(payload)
            let size = frame.count
            unsentBytes += size
            connection.send(content: frame, completion: .contentProcessed { [weak self] error in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.unsentBytes -= size
                    if let error { self.close(.failed(error.localizedDescription)) }
                }
            })
        } catch {
            close(.failed("\(error)"))
        }
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            onReady?()
        case .failed(let error):
            close(.failed(error.localizedDescription))
        case .waiting(let error):
            // Unreachable for now (e.g. Wi-Fi off); treat as failure so the caller can retry with backoff.
            close(.failed(error.localizedDescription))
        case .cancelled:
            close(.remoteClosed)
        default:
            break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if let data, !data.isEmpty { self.process(data) }
                if let error {
                    self.close(.failed(error.localizedDescription))
                } else if isComplete {
                    self.close(.remoteClosed)
                } else if !self.isClosed {
                    self.receive()
                }
            }
        }
    }

    private func process(_ bytes: Data) {
        do {
            for frame in try decoder.append(bytes) {
                guard !isClosed else { return }
                if var cipher {
                    let plaintext = try cipher.open(frame)
                    self.cipher = cipher
                    if WindowVideoPacket.isVideo(plaintext) {
                        onBinary?(plaintext)
                    } else {
                        onMessage?(try WireCoding.decode(WireMessage.self, from: plaintext))
                    }
                } else {
                    onHandshake?(try WireCoding.decode(HandshakeMessage.self, from: frame))
                }
            }
        } catch {
            Self.log.error("Dropping connection: \(String(describing: error), privacy: .public)")
            close(.failed("Invalid data from peer"))
        }
    }
}
