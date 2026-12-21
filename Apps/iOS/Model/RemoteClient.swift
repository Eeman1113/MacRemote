import MacRemoteKit
import Network
import os
import UIKit

/// Discovers Macs, pairs, keeps one authenticated session alive and exposes the Mac's state to the UI.
@MainActor
@Observable
final class RemoteClient {
    enum Phase: Equatable {
        case idle
        case connecting(hostID: UUID, isReconnect: Bool)
        /// Pairing: both screens show `code`; `confirmed` once the user tapped “Codes Match”.
        case pairing(hostID: UUID, hostName: String, code: String?, confirmed: Bool)
        case connected(hostID: UUID)
        case failed(hostID: UUID?, message: String)
    }

    enum Availability: Equatable {
        case connected, connecting, available, offline
    }

    /// A row in the device picker.
    struct HostEntry: Identifiable, Equatable {
        var id: UUID
        var name: String
        var isTrusted: Bool
        var availability: Availability
        /// The typed address, when the Mac is reachable only by address (not seen via Bonjour).
        var viaAddress: String?
        /// Has a manually added address that can be removed from this row.
        var hasManualAddress: Bool
    }

    /// A Mac added by typing its address (Tailscale or another routed network, where Bonjour doesn't reach).
    struct ManualHost: Codable, Identifiable, Equatable, Sendable {
        /// Local placeholder identifier, used until the Mac's real ID is known.
        var id: UUID
        var host: String
        var port: UInt16
        /// The Mac's real host ID, learned after pairing or authenticating.
        var hostID: UUID?
        var name: String?

        /// The identifier the host list and connection logic use for this entry.
        var rowID: UUID { hostID ?? id }

        var endpoint: NWEndpoint {
            .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any)
        }

        var displayAddress: String {
            guard port != ProtocolInfo.defaultPort else { return host }
            return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        }

        /// Normalises user input: trims whitespace, strips a URL scheme, path and brackets, and takes a
        /// trailing `:port` from the address over `port`. Returns nil when the host or port is invalid.
        static func parse(address: String, port portText: String) -> (host: String, port: UInt16)? {
            var host = address.trimmingCharacters(in: .whitespacesAndNewlines)
            var portText = portText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let scheme = host.range(of: "://") { host = String(host[scheme.upperBound...]) }
            if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
            if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
                // [IPv6] or [IPv6]:port
                let rest = host[host.index(after: close)...]
                if rest.hasPrefix(":") { portText = String(rest.dropFirst()) }
                host = String(host[host.index(after: host.startIndex)..<close])
            } else if host.filter({ $0 == ":" }).count == 1, let colon = host.lastIndex(of: ":") {
                // host:port (a bare IPv6 address has several colons and is left alone)
                portText = String(host[host.index(after: colon)...])
                host = String(host[..<colon])
            }
            host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty, !host.contains(where: \.isWhitespace),
                  let port = Int(portText), (1...65535).contains(port) else { return nil }
            return (host, UInt16(port))
        }
    }

    // MARK: Observable state

    private(set) var phase = Phase.idle
    private(set) var hostState: HostState?
    private(set) var apps: [AppInfo] = []
    private(set) var artwork: (id: String, image: UIImage)?
    private(set) var trusted: [PairedPeer] = []
    private(set) var discovered: [UUID: (name: String, endpoint: NWEndpoint)] = [:]
    private(set) var manualHosts: [ManualHost] = [] {
        didSet { saveManualHosts() }
    }
    private(set) var browserError: String?
    /// Short-lived error banner from a failed command.
    private(set) var notice: String?

    var deviceName: String {
        didSet { UserDefaults.standard.set(deviceName, forKey: "deviceName") }
    }

    var isConnected: Bool {
        if case .connected = phase { true } else { false }
    }

    var connectedHostID: UUID? {
        if case .connected(let id) = phase { id } else { nil }
    }

    var connectedHostName: String? {
        hostState?.hostName ?? connectedHostID.flatMap { id in trusted.first { $0.id == id }?.name }
    }

    var hosts: [HostEntry] {
        let trustedIDs = Set(trusted.map(\.id))
        let mine = trusted.map { peer in
            HostEntry(id: peer.id, name: discovered[peer.id]?.name ?? peer.name, isTrusted: true,
                      availability: availability(of: peer.id), viaAddress: viaAddress(of: peer.id),
                      hasManualAddress: manualHost(for: peer.id) != nil)
        }
        var nearby = discovered
            .filter { !trustedIDs.contains($0.key) }
            .map { HostEntry(id: $0.key, name: $0.value.name, isTrusted: false, availability: availability(of: $0.key),
                             viaAddress: nil, hasManualAddress: manualHost(for: $0.key) != nil) }
        // Manual entries not already shown as a trusted or discovered Mac (merged by real host ID).
        var shown = trustedIDs.union(discovered.keys)
        for manual in manualHosts where !shown.contains(manual.rowID) {
            shown.insert(manual.rowID)
            nearby.append(HostEntry(id: manual.rowID, name: manual.name ?? manual.displayAddress, isTrusted: false,
                                    availability: availability(of: manual.rowID), viaAddress: manual.displayAddress,
                                    hasManualAddress: true))
        }
        nearby.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return mine + nearby
    }

    // MARK: Private

    private let deviceID: UUID
    private let trustStore = KeychainTrustStore(service: "com.eeman1113.macremote.trusted-macs")
    private var browser: NWBrowser?
    private var connection: SecureConnection?
    private var handshake: ClientHandshake?
    private var activeHostID: UUID?
    /// The current attempt uses a typed address rather than a Bonjour endpoint.
    private var activeViaAddress: String?
    private var browseStartedAt = Date.distantPast
    private var autoConnectRetry: Task<Void, Never>?
    private var userClosed = false
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var connectTimeout: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var lastHeard = Date()
    private var pingCounter: UInt64 = 0
    private var pendingCommands: [UUID: String] = [:]
    private var isActive = true
    private static let log = Logger(subsystem: "com.eeman1113.macremote", category: "Client")

    private var lastHostID: UUID? {
        get { UserDefaults.standard.string(forKey: "lastHostID").flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "lastHostID") }
    }

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: "deviceID").flatMap(UUID.init(uuidString:)) {
            deviceID = saved
        } else {
            deviceID = UUID()
            defaults.set(deviceID.uuidString, forKey: "deviceID")
        }
        deviceName = defaults.string(forKey: "deviceName") ?? UIDevice.current.name
        trusted = trustStore.all()
        if let data = defaults.data(forKey: "manualHosts"),
           let saved = try? JSONDecoder().decode([ManualHost].self, from: data) {
            manualHosts = saved
        }
    }

    private func availability(of id: UUID) -> Availability {
        switch phase {
        case .connected(id): .connected
        case .connecting(id, _), .pairing(id, _, _, _): .connecting
        default: isReachable(id) ? .available : .offline
        }
    }

    /// Seen via Bonjour, or has a typed address (whose reachability we only learn by trying).
    private func isReachable(_ id: UUID) -> Bool {
        discovered[id] != nil || manualHost(for: id) != nil
    }

    /// The typed address to show when the Mac isn't also visible via Bonjour.
    private func viaAddress(of id: UUID) -> String? {
        discovered[id] == nil ? manualHost(for: id)?.displayAddress : nil
    }

    private func manualHost(for id: UUID) -> ManualHost? {
        manualHosts.first { $0.hostID == id } ?? manualHosts.first { $0.id == id }
    }

    // MARK: Manual addresses

    /// Adds a Mac by address. Returns the row ID to connect to.
    @discardableResult
    func addManualHost(host: String, port: UInt16) -> UUID {
        if let existing = manualHosts.first(where: { $0.host.caseInsensitiveCompare(host) == .orderedSame && $0.port == port }) {
            return existing.rowID
        }
        let entry = ManualHost(id: UUID(), host: host, port: port, hostID: nil, name: nil)
        manualHosts.append(entry)
        return entry.rowID
    }

    /// Removes the typed address for a row (an unpaired Mac disappears; a trusted one stays).
    func removeManualHost(_ rowID: UUID) {
        if activeHostID == rowID, discovered[rowID] == nil { disconnect() }
        manualHosts.removeAll { $0.id == rowID || $0.hostID == rowID }
    }

    private func saveManualHosts() {
        if let data = try? JSONEncoder().encode(manualHosts) {
            UserDefaults.standard.set(data, forKey: "manualHosts")
        }
    }

    /// Pairing learned the real host ID: record it on the manual entry and re-key the session to it.
    private func adoptPairedPeer(_ peer: PairedPeer) {
        guard let active = activeHostID else { return }
        if let index = manualHosts.firstIndex(where: { $0.id == active || $0.hostID == active }) {
            var entry = manualHosts[index]
            entry.hostID = peer.id
            entry.name = peer.name
            var updated = manualHosts
            updated[index] = entry
            // One address per Mac: drop older entries that resolved to the same Mac.
            updated.removeAll { $0.id != entry.id && $0.hostID == peer.id }
            manualHosts = updated
        }
        guard active != peer.id else { return }
        activeHostID = peer.id
        if case .pairing(_, let name, let code, let confirmed) = phase {
            phase = .pairing(hostID: peer.id, hostName: name, code: code, confirmed: confirmed)
        }
    }

    // MARK: Lifecycle

    func sceneBecameActive() {
        isActive = true
        startBrowsing()
        autoConnectIfPossible()
    }

    func sceneEnteredBackground() {
        isActive = false
        reconnectTask?.cancel()
        // Keep a pairing in progress; otherwise drop the socket and reconnect on return.
        if case .pairing = phase { return }
        if connection != nil {
            closeConnection()
            phase = .idle
        }
    }

    // MARK: Discovery

    func startBrowsing() {
        guard browser == nil else { return }
        browseStartedAt = Date()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: ProtocolInfo.bonjourServiceType, domain: nil),
                                using: SecureConnection.parameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.browserChanged(state) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func browserChanged(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            browserError = nil
        case .waiting(let error), .failed(let error):
            if case .dns(let code) = error, code == -65570 /* kDNSServiceErr_PolicyDenied */ {
                browserError = "Allow Local Network access for MacRemote in Settings › Privacy & Security › Local Network."
            } else {
                browserError = error.localizedDescription
            }
            if case .failed = state {
                browser?.cancel()
                browser = nil
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    self?.startBrowsing()
                }
            }
        default:
            break
        }
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [UUID: (name: String, endpoint: NWEndpoint)] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata,
                  let id = txt[ProtocolInfo.txtHostIDKey].flatMap(UUID.init(uuidString:)),
                  case .service(let name, _, _, _) = result.endpoint else { continue }
            found[id] = (name, result.endpoint)
        }
        discovered = found
        autoConnectIfPossible()
    }

    private func autoConnectIfPossible() {
        guard isActive, connection == nil, reconnectTask == nil else { return }
        switch phase {
        case .idle, .failed(nil, _): break
        default: return
        }
        // Prefer the last Mac; otherwise the only trusted Mac nearby.
        let nearbyTrusted = trusted.filter { isReachable($0.id) }
        let target: UUID?
        if let last = lastHostID, nearbyTrusted.contains(where: { $0.id == last }) {
            target = last
        } else if nearbyTrusted.count == 1, lastHostID == nil {
            target = nearbyTrusted[0].id
        } else {
            target = nil
        }
        guard let target else { return }
        // Give Bonjour a moment after browsing starts, so the same Wi-Fi wins over a typed address.
        let wait = 1.5 - Date().timeIntervalSince(browseStartedAt)
        if discovered[target] == nil, wait > 0 {
            guard autoConnectRetry == nil else { return }
            autoConnectRetry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled else { return }
                self.autoConnectRetry = nil
                self.autoConnectIfPossible()
            }
            return
        }
        connect(to: target)
    }

    // MARK: Connecting

    func connect(to hostID: UUID, isReconnect: Bool = false) {
        // Bonjour wins when the Mac is on the same network; otherwise use the typed address.
        let endpoint: NWEndpoint
        let viaAddress: String?
        if let bonjour = discovered[hostID]?.endpoint {
            endpoint = bonjour
            viaAddress = nil
        } else if let manual = manualHost(for: hostID) {
            endpoint = manual.endpoint
            viaAddress = manual.displayAddress
        } else {
            phase = .failed(hostID: hostID, message: "That Mac isn’t nearby. Make sure MacRemote Host is running on it.")
            return
        }
        autoConnectRetry?.cancel()
        autoConnectRetry = nil
        closeConnection()
        userClosed = false
        activeHostID = hostID
        activeViaAddress = viaAddress

        let mode: ClientHandshake.Mode
        if let peer = trusted.first(where: { $0.id == hostID }) {
            mode = .authenticate(peer)
            phase = .connecting(hostID: hostID, isReconnect: isReconnect)
        } else {
            mode = .pair
            let name = discovered[hostID]?.name ?? manualHost(for: hostID).map { $0.name ?? $0.displayAddress } ?? "Mac"
            phase = .pairing(hostID: hostID, hostName: name, code: nil, confirmed: false)
        }

        handshake = ClientHandshake(deviceID: deviceID, deviceName: deviceName, mode: mode)
        let connection = SecureConnection(connection: NWConnection(to: endpoint, using: SecureConnection.parameters()))
        connection.onReady = { [weak self, weak connection] in
            guard let self, let connection, var handshake = self.handshake else { return }
            connection.sendHandshake(handshake.start())
            self.handshake = handshake
        }
        connection.onHandshake = { [weak self] message in self?.receive(message) }
        connection.onMessage = { [weak self] message in self?.receive(message) }
        connection.onClose = { [weak self, weak connection] reason in
            guard let self, let connection, connection === self.connection else { return }
            self.connectionClosed(reason)
        }
        self.connection = connection
        connection.start()

        connectTimeout?.cancel()
        connectTimeout = Task { [weak self] in
            // Tailscale may need a few extra seconds to wake up or relay.
            try? await Task.sleep(for: .seconds(viaAddress == nil ? 10 : 15))
            guard let self, !Task.isCancelled else { return }
            switch self.phase {
            case .connecting, .pairing(_, _, nil, _):
                if let viaAddress {
                    self.fail("Couldn’t reach the Mac at \(viaAddress). Check that Tailscale (or your VPN) is connected on both devices and MacRemote Host is running.")
                } else {
                    self.fail("Couldn’t reach the Mac. Check that both devices are on the same network.")
                }
            default: break
            }
        }
    }

    /// The user verified the code matches the one on the Mac.
    func confirmPairingCode() {
        guard case .pairing(let id, let name, let code?, false) = phase, var handshake else { return }
        let actions = handshake.confirmCode()
        self.handshake = handshake
        phase = .pairing(hostID: id, hostName: name, code: code, confirmed: true)
        perform(actions)
    }

    /// Cancel a pairing or connection attempt, or disconnect.
    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        if isConnected { connection?.send(.goodbye(reason: "Disconnected from iPhone.")) }
        userClosed = true
        closeConnection()
        phase = .idle
    }

    func dismissFailure() {
        if case .failed = phase { phase = .idle }
    }

    func forget(_ hostID: UUID) {
        if activeHostID == hostID { disconnect() }
        try? trustStore.remove(id: hostID)
        trusted = trustStore.all()
        manualHosts.removeAll { $0.hostID == hostID || $0.id == hostID }
        if lastHostID == hostID { lastHostID = nil }
    }

    // MARK: Handshake

    private func receive(_ message: HandshakeMessage) {
        guard var handshake else { return }
        let actions = handshake.receive(message)
        self.handshake = handshake
        perform(actions)
    }

    private func perform(_ actions: [ClientHandshake.Action]) {
        for action in actions {
            switch action {
            case .send(let message):
                connection?.sendHandshake(message)
            case .showCode(let code, let hostName):
                connectTimeout?.cancel()
                if case .pairing(let id, _, _, let confirmed) = phase {
                    phase = .pairing(hostID: id, hostName: hostName, code: code, confirmed: confirmed)
                }
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case .paired(let peer):
                do {
                    try trustStore.save(peer)
                } catch {
                    Self.log.error("Saving pairing failed: \(String(describing: error), privacy: .public)")
                }
                trusted = trustStore.all()
                adoptPairedPeer(peer)
            case .established(let host, _, let cipher):
                connection?.upgrade(with: cipher)
                established(host)
            case .failed(let failure):
                if failure.reason == .unknownDevice, let id = activeHostID {
                    // The Mac revoked us; the stored key is useless now.
                    try? trustStore.remove(id: id)
                    trusted = trustStore.all()
                }
                fail(failure.message)
            }
        }
    }

    private func established(_ host: PairedPeer) {
        connectTimeout?.cancel()
        reconnectAttempt = 0
        lastHostID = host.id
        lastHeard = Date()
        phase = .connected(hostID: host.id)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        startHeartbeat()
    }

    // MARK: Session traffic

    private func receive(_ message: WireMessage) {
        lastHeard = Date()
        switch message {
        case .state(let state):
            hostState = state
            if state.nowPlaying?.artworkID == nil { artwork = nil }
        case .apps(let apps):
            self.apps = apps
        case .artwork(let artwork):
            if let image = UIImage(data: artwork.jpeg) { self.artwork = (artwork.id, image) }
        case .response(let response):
            let command = pendingCommands.removeValue(forKey: response.id)
            if let error = response.error {
                Self.log.info("\(command ?? "?", privacy: .public) failed: \(error.message, privacy: .public)")
                show(notice: error.message)
            }
        case .goodbye(let reason):
            userClosed = true
            closeConnection()
            phase = .failed(hostID: activeHostID, message: reason)
        case .pong, .ping, .command:
            break
        }
    }

    /// Sends a command to the connected Mac. High-frequency commands are fire-and-forget.
    func send(_ command: RemoteCommand) {
        guard isConnected, let connection else { return }
        let envelope = CommandEnvelope(command: command)
        if envelope.wantsResponse {
            if pendingCommands.count > 64 { pendingCommands.removeAll() }
            pendingCommands[envelope.id] = command.type
        }
        connection.send(.command(envelope))
    }

    func show(notice: String) {
        self.notice = notice
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.isConnected else { return }
                if Date().timeIntervalSince(self.lastHeard) > 15 {
                    self.connection?.close(.failed("Timed out"))
                    return
                }
                self.pingCounter += 1
                self.connection?.send(.ping(self.pingCounter))
            }
        }
    }

    // MARK: Teardown and reconnect

    private func connectionClosed(_ reason: SecureConnection.CloseReason) {
        let wasConnected = isConnected
        let hostID = activeHostID
        closeConnection()
        guard !userClosed else { return }

        if case .pairing = phase {
            phase = .failed(hostID: hostID, message: "Pairing was cancelled on the Mac.")
        } else if case .failed = phase {
            return
        } else if let hostID, wasConnected || reconnectAttempt > 0 || isReconnecting {
            scheduleReconnect(to: hostID)
        } else {
            phase = .failed(hostID: hostID, message: "Couldn’t connect to the Mac.")
        }
    }

    private var isReconnecting: Bool {
        if case .connecting(_, true) = phase { true } else { false }
    }

    private func scheduleReconnect(to hostID: UUID) {
        guard isActive else {
            phase = .idle
            return
        }
        guard reconnectAttempt < 6 else {
            reconnectAttempt = 0
            phase = .failed(hostID: hostID, message: "Lost connection to the Mac.")
            return
        }
        let delay = min(8, 0.5 * pow(2, Double(reconnectAttempt)))
        reconnectAttempt += 1
        phase = .connecting(hostID: hostID, isReconnect: true)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            if self.isReachable(hostID) {
                self.connect(to: hostID, isReconnect: true)
            } else {
                self.scheduleReconnect(to: hostID)
            }
        }
    }

    private func fail(_ message: String) {
        let hostID = activeHostID
        userClosed = true
        closeConnection()
        phase = .failed(hostID: hostID, message: message)
    }

    private func closeConnection() {
        connectTimeout?.cancel()
        heartbeatTask?.cancel()
        let connection = self.connection
        self.connection = nil
        handshake = nil
        connection?.close()
        hostState = nil
        apps = []
        artwork = nil
        pendingCommands.removeAll()
    }
}
