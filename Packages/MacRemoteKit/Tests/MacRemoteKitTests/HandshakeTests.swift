import Foundation
import Testing
@testable import MacRemoteKit

/// Drives a client and a server handshake against each other in memory.
struct HandshakeHarness {
    var client: ClientHandshake
    var server: ServerHandshake
    let store: InMemoryTrustStore

    var shownCode: String?
    var approvalRequest: PairingApprovalRequest?
    var clientPaired: PairedPeer?
    var clientCipher: SessionCipher?
    var serverCipher: SessionCipher?
    var clientFailure: HandshakeFailure?
    var serverFailure: HandshakeFailure?
    /// Optional man-in-the-middle hook for messages travelling phone → Mac.
    var tamperClientToServer: ((HandshakeMessage) -> HandshakeMessage)?

    init(mode: ClientHandshake.Mode, deviceID: UUID = UUID(), hostID: UUID = UUID(), store: InMemoryTrustStore = InMemoryTrustStore(),
         pairingAllowed: Bool = true) {
        self.store = store
        client = ClientHandshake(deviceID: deviceID, deviceName: "Test iPhone", mode: mode)
        server = ServerHandshake(hostID: hostID, hostName: "Test Mac", pairingAllowed: { pairingAllowed },
                                 lookupPeer: { store.peer(id: $0) })
    }

    mutating func start() {
        toServer(client.start())
    }

    mutating func toServer(_ message: HandshakeMessage) {
        let message = tamperClientToServer?(message) ?? message
        let actions = server.receive(message)
        handleServer(actions)
    }

    mutating func handleServer(_ actions: [ServerHandshake.Action]) {
        for action in actions {
            switch action {
            case .send(let message): toClient(message)
            case .requestApproval(let request): approvalRequest = request
            case .paired(let peer): try! store.save(peer)
            case .established(_, let cipher): serverCipher = cipher
            case .close(let failure): serverFailure = failure
            }
        }
    }

    mutating func toClient(_ message: HandshakeMessage) {
        handleClient(client.receive(message))
    }

    mutating func handleClient(_ actions: [ClientHandshake.Action]) {
        for action in actions {
            switch action {
            case .send(let message): toServer(message)
            case .showCode(let code, _): shownCode = code
            case .paired(let peer): clientPaired = peer
            case .established(_, _, let cipher): clientCipher = cipher
            case .failed(let failure): clientFailure = failure
            }
        }
    }

    mutating func macUserDecides(_ approved: Bool) { handleServer(server.userDecided(approved: approved)) }
    mutating func phoneUserConfirms() { handleClient(client.confirmCode()) }
}

@Suite("Handshake")
struct HandshakeTests {
    @Test("Pairing then authentication establishes a working encrypted channel")
    func pairAndAuthenticate() throws {
        let deviceID = UUID(), hostID = UUID()
        var h = HandshakeHarness(mode: .pair, deviceID: deviceID, hostID: hostID)
        h.start()

        let request = try #require(h.approvalRequest)
        #expect(request.code == h.shownCode)
        #expect(request.deviceName == "Test iPhone")
        #expect(h.store.all().isEmpty, "Nothing is trusted before both users confirm")

        h.phoneUserConfirms()
        #expect(h.clientPaired == nil && h.store.all().isEmpty, "Phone confirmation alone isn't enough")
        h.macUserDecides(true)

        let phoneSide = try #require(h.clientPaired)
        let macSide = try #require(h.store.peer(id: deviceID))
        #expect(phoneSide.id == hostID)
        #expect(phoneSide.key == macSide.key)
        #expect(phoneSide.key.count == 32)

        var phone = try #require(h.clientCipher)
        var mac = try #require(h.serverCipher)
        #expect(h.server.isEstablished)
        let payload = try WireCoding.encode(WireMessage.command(CommandEnvelope(command: .playPause)))
        #expect(try mac.open(phone.seal(payload)) == payload)
        #expect(try phone.open(mac.seal(payload)) == payload)
    }

    @Test("Approval order doesn't matter")
    func macApprovesFirst() throws {
        var h = HandshakeHarness(mode: .pair)
        h.start()
        h.macUserDecides(true)
        #expect(h.clientPaired == nil)
        h.phoneUserConfirms()
        #expect(h.clientPaired != nil && h.clientCipher != nil && h.serverCipher != nil)
    }

    @Test("Reconnecting with a stored key authenticates without pairing")
    func reconnect() throws {
        let deviceID = UUID(), hostID = UUID()
        var first = HandshakeHarness(mode: .pair, deviceID: deviceID, hostID: hostID)
        first.start(); first.phoneUserConfirms(); first.macUserDecides(true)
        let host = try #require(first.clientPaired)

        var second = HandshakeHarness(mode: .authenticate(host), deviceID: deviceID, hostID: hostID, store: first.store)
        second.start()
        #expect(second.approvalRequest == nil)
        #expect(second.clientCipher != nil && second.serverCipher != nil)
    }

    @Test("Mac user declining aborts pairing on both sides")
    func declined() {
        var h = HandshakeHarness(mode: .pair)
        h.start(); h.phoneUserConfirms(); h.macUserDecides(false)
        #expect(h.serverFailure?.reason == .pairingRejected)
        #expect(h.clientFailure?.reason == .pairingRejected)
        #expect(h.store.all().isEmpty)
    }

    @Test("Pairing can be disabled on the Mac")
    func pairingDisabled() {
        var h = HandshakeHarness(mode: .pair, pairingAllowed: false)
        h.start()
        #expect(h.approvalRequest == nil)
        #expect(h.clientFailure?.reason == .pairingUnavailable)
    }

    @Test("A revealed key that doesn't match the commitment is rejected")
    func commitmentMismatch() {
        var h = HandshakeHarness(mode: .pair)
        h.tamperClientToServer = { message in
            guard case .pairReveal(var reveal) = message else { return message }
            reveal.nonce = PairingCrypto.randomNonce()
            return .pairReveal(reveal)
        }
        h.start()
        #expect(h.approvalRequest == nil)
        #expect(h.serverFailure?.reason == .protocolViolation)
    }

    @Test("An unknown or revoked device must pair again")
    func unknownDevice() {
        let fakeHost = PairedPeer(id: UUID(), name: "Mac", key: Data(repeating: 9, count: 32))
        var h = HandshakeHarness(mode: .authenticate(fakeHost))
        h.start()
        #expect(h.clientFailure?.reason == .unknownDevice)
    }

    @Test("Wrong keys fail authentication in both directions")
    func wrongKey() {
        let deviceID = UUID(), hostID = UUID()
        let store = InMemoryTrustStore([PairedPeer(id: deviceID, name: "iPhone", key: Data(repeating: 1, count: 32))])
        let phoneThinks = PairedPeer(id: hostID, name: "Mac", key: Data(repeating: 2, count: 32))
        var h = HandshakeHarness(mode: .authenticate(phoneThinks), deviceID: deviceID, hostID: hostID, store: store)
        h.start()
        // The phone rejects the Mac's proof first, so the Mac never learns anything about the phone's key.
        #expect(h.clientFailure?.reason == .authenticationFailed)
        #expect(h.clientCipher == nil && h.serverCipher == nil)
    }

    @Test("A Mac claiming a different identity is rejected")
    func impersonatedHost() throws {
        let deviceID = UUID()
        var first = HandshakeHarness(mode: .pair, deviceID: deviceID)
        first.start(); first.phoneUserConfirms(); first.macUserDecides(true)
        let realHost = try #require(first.clientPaired)

        // An impostor with a different host ID that somehow has the phone in its store.
        var h = HandshakeHarness(mode: .authenticate(realHost), deviceID: deviceID, hostID: UUID(), store: first.store)
        h.start()
        #expect(h.clientFailure?.reason == .authenticationFailed)
    }

    @Test("Messages out of order are protocol violations")
    func outOfOrder() {
        var server = ServerHandshake(hostID: UUID(), hostName: "Mac", pairingAllowed: { true }, lookupPeer: { _ in nil })
        let actions = server.receive(.pairConfirm)
        guard case .close(let failure)? = actions.last else { Issue.record("Expected close"); return }
        #expect(failure.reason == .protocolViolation)
        #expect(server.receive(.pairConfirm).isEmpty, "A closed handshake ignores further input")
    }

    @Test("Version mismatch is reported")
    func versionMismatch() {
        var server = ServerHandshake(hostID: UUID(), hostName: "Mac", pairingAllowed: { true }, lookupPeer: { _ in nil })
        let actions = server.receive(.pairRequest(PairRequest(protocolVersion: 99, deviceID: UUID(), deviceName: "x", commitment: Data(count: 32))))
        guard case .close(let failure)? = actions.last else { Issue.record("Expected close"); return }
        #expect(failure.reason == .unsupportedVersion)
    }
}
