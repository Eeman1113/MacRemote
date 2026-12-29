import Foundation
import MacRemoteKit
import Network

/// One phone connection: handshake, then encrypted command/state traffic.
@MainActor
final class HostSession: Identifiable {
    let id = UUID()
    let connection: SecureConnection
    private var handshake: ServerHandshake
    private(set) var peer: PairedPeer?
    private(set) var pendingApproval: PairingApprovalRequest?

    /// Hooks supplied by `HostController`.
    struct Hooks {
        var requestApproval: (HostSession, PairingApprovalRequest) -> Void
        var paired: (PairedPeer) -> Void
        var established: (HostSession) -> Void
        var command: (HostSession, CommandEnvelope) -> CommandResponse?
        var windowStateChanged: (HostSession) -> Void
        /// Builds this phone's file receiver (Send to Mac) on its first file message.
        var makeFileReceiver: (HostSession) -> FileReceiver
        /// A long-press menu request (app actions); the controller replies with `.appActions`.
        var appActions: (HostSession, AppActionsRequest) -> Void
        var closed: (HostSession) -> Void
    }

    private let hooks: Hooks
    /// This phone's Window stream. Created on first use; torn down with the session.
    private(set) var window: WindowStreamCoordinator?
    /// Files this phone is sending. Created on first use; partial files are deleted with the session.
    private(set) var files: FileReceiver?
    private var timeout: Task<Void, Never>?
    private var lastActivity = Date()

    /// The phone pings every 5 s; drop silent sessions after this long.
    private static let idleLimit: Duration = .seconds(20)

    init(connection: NWConnection, handshake: ServerHandshake, hooks: Hooks) {
        self.connection = SecureConnection(connection: connection)
        self.handshake = handshake
        self.hooks = hooks
    }

    var isEstablished: Bool { peer != nil && handshake.isEstablished }

    func start() {
        connection.onHandshake = { [weak self] message in self?.receive(message) }
        connection.onMessage = { [weak self] message in self?.receive(message) }
        connection.onClose = { [weak self] _ in
            guard let self else { return }
            timeout?.cancel()
            // Never leave the screen being captured for a phone that's gone.
            window?.serially { await $0.stop(reason: .requested, notify: false) }
            files?.cancelAll()
            hooks.closed(self)
        }
        connection.start()
        armHandshakeTimeout(.seconds(15))
    }

    func close() {
        connection.close()
    }

    func send(_ message: WireMessage) {
        guard isEstablished else { return }
        connection.send(message)
    }

    /// The Mac user's answer to a pairing prompt.
    func decide(approved: Bool) {
        pendingApproval = nil
        perform(handshake.userDecided(approved: approved))
    }

    // MARK: Handshake

    private func receive(_ message: HandshakeMessage) {
        perform(handshake.receive(message))
        // Pairing waits on a human, so it gets a longer deadline than authentication.
        if handshake.isPairing { armHandshakeTimeout(.seconds(120)) }
    }

    private func perform(_ actions: [ServerHandshake.Action]) {
        for action in actions {
            switch action {
            case .send(let message):
                connection.sendHandshake(message)
            case .requestApproval(let request):
                pendingApproval = request
                hooks.requestApproval(self, request)
            case .paired(let peer):
                hooks.paired(peer)
            case .established(let peer, let cipher):
                connection.upgrade(with: cipher)
                self.peer = peer
                timeout?.cancel()
                armIdleTimeout()
                hooks.established(self)
            case .close:
                // Let the failure frame flush before tearing the socket down.
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(200))
                    self?.close()
                }
            }
        }
    }

    private func armHandshakeTimeout(_ limit: Duration) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self, !self.isEstablished else { return }
            self.close()
        }
    }

    // MARK: Encrypted traffic

    private func receive(_ message: WireMessage) {
        lastActivity = Date()
        switch message {
        case .command(let envelope):
            if let response = hooks.command(self, envelope) { send(.response(response)) }
        case .ping(let value):
            send(.pong(value))
        case .goodbye:
            close()
        case .window(let message):
            windowCoordinator().handle(message)
        case .fileOffer, .fileChunk, .fileEnd, .fileCancel:
            fileReceiver().handle(message)
        case .appActionsRequest(let request):
            hooks.appActions(self, request)
        case .response, .state, .apps, .artwork, .pong, .windowEvent, .fileEvent, .appActions:
            break
        }
    }

    private func fileReceiver() -> FileReceiver {
        if let files { return files }
        let receiver = hooks.makeFileReceiver(self)
        files = receiver
        return receiver
    }

    private func windowCoordinator() -> WindowStreamCoordinator {
        if let window { return window }
        let coordinator = WindowStreamCoordinator(
            send: { [weak self] message in self?.send(message) },
            sendBinary: { [weak self] packet in
                guard let self, self.isEstablished else { return }
                self.connection.sendBinary(packet)
            },
            socketBacklog: { [weak self] in self?.connection.unsentBytes ?? 0 }
        )
        coordinator.onStateChange = { [weak self] in
            guard let self else { return }
            self.hooks.windowStateChanged(self)
        }
        window = coordinator
        return coordinator
    }

    private func armIdleTimeout() {
        timeout = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                if Date().timeIntervalSince(self.lastActivity) > Double(Self.idleLimit.components.seconds) {
                    self.close()
                    return
                }
            }
        }
    }
}
