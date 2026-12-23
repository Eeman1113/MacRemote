import Foundation
import Network
import Testing
@testable import MacRemoteKit

/// End-to-end over a real TCP socket on localhost: pairing, authentication, then an encrypted command round trip.
@MainActor
@Suite("Loopback TCP", .serialized)
struct LoopbackTests {
    @MainActor final class Server {
        let listener: NWListener
        var connections: [SecureConnection] = []
        var handshakes: [ObjectIdentifier: ServerHandshake] = [:]
        let store = InMemoryTrustStore()
        let hostID = UUID()
        var received: [WireMessage] = []

        init() throws {
            listener = try NWListener(using: SecureConnection.parameters(), on: .any)
        }

        func start() async throws -> NWEndpoint.Port {
            listener.newConnectionHandler = { [weak self] nw in
                MainActor.assumeIsolated { self?.accept(nw) }
            }
            return try await withCheckedThrowingContinuation { continuation in
                listener.stateUpdateHandler = { [listener] state in
                    switch state {
                    case .ready: continuation.resume(returning: listener.port!); listener.stateUpdateHandler = nil
                    case .failed(let error): continuation.resume(throwing: error); listener.stateUpdateHandler = nil
                    default: break
                    }
                }
                listener.start(queue: .main)
            }
        }

        func accept(_ nw: NWConnection) {
            let connection = SecureConnection(connection: nw)
            let key = ObjectIdentifier(connection)
            let store = store
            handshakes[key] = ServerHandshake(hostID: hostID, hostName: "Loopback Mac", pairingAllowed: { true },
                                              lookupPeer: { store.peer(id: $0) })
            connection.onHandshake = { [weak self, weak connection] message in
                guard let self, let connection else { return }
                self.run(self.handshakes[key]!.receive(message), on: connection)
            }
            connection.onMessage = { [weak self, weak connection] message in
                self?.received.append(message)
                if case .command(let envelope) = message {
                    // A multi-fragment video frame shares the encrypted channel with JSON, in order.
                    for packet in try! WindowVideoPacket.fragments(for: LoopbackTests.videoFrame) { connection?.sendBinary(packet) }
                    connection?.send(.response(CommandResponse(id: envelope.id)))
                }
            }
            connections.append(connection)
            connection.start()
        }

        func run(_ actions: [ServerHandshake.Action], on connection: SecureConnection) {
            let key = ObjectIdentifier(connection)
            for action in actions {
                switch action {
                case .send(let message): connection.sendHandshake(message)
                case .requestApproval: run(handshakes[key]!.userDecided(approved: true), on: connection)
                case .paired(let peer): try? store.save(peer)
                case .established(_, let cipher): connection.upgrade(with: cipher)
                case .close: connection.close()
                }
            }
        }
    }

    static let videoFrame: WindowVideoFrame = {
        var avcc = Data()
        for index in 0..<3 {
            avcc.appendBE(UInt32(400_000))
            avcc.append(Data(repeating: UInt8(index), count: 400_000))
        }
        return WindowVideoFrame(streamID: 1, sequence: 0, captureTime: 42, width: 1920, height: 1080, isKeyframe: true,
                                parameterSets: [Data([0x67, 0x42]), Data([0x68, 0x01])], avcc: avcc)
    }()

    @Test("Pair, authenticate and exchange an encrypted command over TCP", .timeLimit(.minutes(1)))
    func endToEnd() async throws {
        let server = try Server()
        let port = try await server.start()
        defer { server.listener.cancel() }

        let client = Client(port: port)
        let commandID = UUID()
        let response = try await client.run(commandID: commandID)

        #expect(response.id == commandID && response.succeeded)
        #expect(client.videoFrames == [Self.videoFrame], "A 1.2 MB video frame arrived intact, before the response")
        #expect(server.received == [.command(CommandEnvelope(id: commandID, command: .playPause))])
        #expect(server.store.all().map(\.name) == ["Loopback iPhone"])
        client.connection.close()
    }

    @MainActor final class Client {
        let connection: SecureConnection
        var handshake = ClientHandshake(deviceID: UUID(), deviceName: "Loopback iPhone", mode: .pair)
        var continuation: CheckedContinuation<CommandResponse, Error>?
        var commandID = UUID()
        var reassembler = WindowVideoReassembler()
        var videoFrames: [WindowVideoFrame] = []

        init(port: NWEndpoint.Port) {
            connection = SecureConnection(connection: NWConnection(host: "127.0.0.1", port: port, using: SecureConnection.parameters()))
        }

        func run(commandID: UUID) async throws -> CommandResponse {
            self.commandID = commandID
            return try await withCheckedThrowingContinuation { continuation in
                MainActor.assumeIsolated {
                    self.continuation = continuation
                    connection.onReady = { [unowned self] in connection.sendHandshake(handshake.start()) }
                    connection.onHandshake = { [unowned self] in perform(handshake.receive($0)) }
                    connection.onBinary = { [unowned self] packet in
                        if let frame = try? reassembler.append(packet) { videoFrames.append(frame) }
                    }
                    connection.onMessage = { [unowned self] message in
                        if case .response(let response) = message { finish(.success(response)) }
                    }
                    connection.onClose = { [unowned self] reason in finish(.failure(SecureConnectionTestError.closed(reason))) }
                    connection.start()
                }
            }
        }

        func finish(_ result: Result<CommandResponse, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }

        func perform(_ actions: [ClientHandshake.Action]) {
            for action in actions {
                switch action {
                case .send(let message): connection.sendHandshake(message)
                case .showCode: perform(handshake.confirmCode())
                case .paired: break
                case .established(_, _, let cipher):
                    connection.upgrade(with: cipher)
                    connection.send(.command(CommandEnvelope(id: commandID, command: .playPause)))
                case .failed(let failure): finish(.failure(failure))
                }
            }
        }
    }
}

enum SecureConnectionTestError: Error {
    case closed(SecureConnection.CloseReason)
}
