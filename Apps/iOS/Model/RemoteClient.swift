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
    }

    // MARK: Observable state

    private(set) var phase = Phase.idle
    private(set) var hostState: HostState?
    /// Window (live screen view). Shares this client's session.
    let window = WindowStreamModel()
    @ObservationIgnored private var windowSupportPending = false
    /// The Mac whose screen `window` last showed.
    @ObservationIgnored private var windowHostID: UUID?
    private(set) var apps: [AppInfo] = []
    /// The long-press menu last asked for (app actions); nil while loading.
    private(set) var appActions: AppActions?
    @ObservationIgnored private var appActionsRequestID: UUID?
    private(set) var artwork: (id: String, image: UIImage)?
    private(set) var trusted: [PairedPeer] = []
    /// Macs found on the shared Wi-Fi network and over direct Wi-Fi (AWDL).
    private var wifiFound: [UUID: (name: String, endpoint: NWEndpoint)] = [:]
    private var directFound: [UUID: (name: String, endpoint: NWEndpoint)] = [:]
    /// Every Mac nearby; a Mac reachable on Wi-Fi is always reached through Wi-Fi.
    var discovered: [UUID: (name: String, endpoint: NWEndpoint)] {
        directFound.merging(wifiFound) { _, wifi in wifi }
    }
    /// How the current connection travels (nil when not connected).
    private(set) var connectedOverDirect: Bool?
    private(set) var browserError: String?
    /// Short-lived error banner from a failed command.
    private(set) var notice: String?

    /// How to find and reach Macs. Automatic (default): shared Wi-Fi first, direct Wi-Fi only as a fallback,
    /// so AirDrop (which shares the direct link) keeps working on a normal network.
    var connectionMode: ConnectionMode = ConnectionMode.stored() {
        didSet {
            guard connectionMode != oldValue else { return }
            UserDefaults.standard.set(connectionMode.rawValue, forKey: ConnectionMode.defaultsKey)
            wifiUnreachable.removeAll()
            if connectionMode == .automatic {
                // Keep the direct browser for a live direct connection, so it can reconnect the same way.
                isFallingBack = connectedOverDirect == true
            } else {
                fallbackTask?.cancel()
            }
            updateDirectDiscovery()
            if connectionMode == .automatic { scheduleFallback(restart: false) }
            // Leave a direct connection the new mode doesn't allow.
            if connectionMode == .wifiOnly, connectedOverDirect == true, let id = connectedHostID {
                closeConnection()
                phase = .idle
                if wifiFound[id] != nil { connect(to: id) }
            }
        }
    }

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
            HostEntry(id: peer.id, name: discovered[peer.id]?.name ?? peer.name, isTrusted: true, availability: availability(of: peer.id))
        }
        let nearby = discovered
            .filter { !trustedIDs.contains($0.key) }
            .map { HostEntry(id: $0.key, name: $0.value.name, isTrusted: false, availability: availability(of: $0.key)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return mine + nearby
    }

    // MARK: Private

    private let deviceID: UUID
    private let trustStore = KeychainTrustStore(service: "com.eeman1113.macremote.trusted-macs")
    private var browser: NWBrowser?
    private var directBrowser: NWBrowser?
    private var fallbackTask: Task<Void, Never>?
    private var migrateTask: Task<Void, Never>?
    /// Automatic mode found nothing on Wi-Fi in time, so it's also looking over direct Wi-Fi.
    private var isFallingBack = false
    /// Macs that Bonjour shows on Wi-Fi but that couldn't be reached there (e.g. a network that blocks
    /// device-to-device traffic). Automatic connects to these over direct Wi-Fi and doesn't migrate back.
    private var wifiUnreachable: Set<UUID> = []
    private var pendingOverDirect = false
    private var connection: SecureConnection?
    private var handshake: ClientHandshake?
    private var activeHostID: UUID?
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
    #if DEBUG
    fileprivate var isDemo = false
    #endif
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
        window.send = { [weak self] message in self?.sendWindow(message) }
        window.canSend = { [weak self] in self?.supportsWindow ?? false }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ScreenshotDemo") { loadScreenshotDemo() }
        #endif
    }

    private func availability(of id: UUID) -> Availability {
        switch phase {
        case .connected(id): .connected
        case .connecting(id, _), .pairing(id, _, _, _): .connecting
        default: discovered[id] == nil ? .offline : .available
        }
    }

    // MARK: Lifecycle

    func sceneBecameActive() {
        #if DEBUG
        if isDemo { return }
        #endif
        isActive = true
        startBrowsing()
        autoConnectIfPossible()
    }

    func sceneEnteredBackground() {
        isActive = false
        reconnectTask?.cancel()
        // Free the direct Wi-Fi link (AirDrop's) while the app isn't in use.
        fallbackTask?.cancel()
        isFallingBack = false
        // The network may be different next time; give Wi-Fi another chance.
        wifiUnreachable.removeAll()
        stopDirectBrowsing()
        // Keep a pairing in progress; otherwise drop the socket and reconnect on return.
        if case .pairing = phase { return }
        if connection != nil {
            closeConnection()
            phase = .idle
        }
    }

    // MARK: Discovery

    func startBrowsing() {
        if browser == nil {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: ProtocolInfo.bonjourServiceType, domain: nil),
                                    using: SecureConnection.parameters(peerToPeer: false))
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                MainActor.assumeIsolated { self?.update(results, direct: false) }
            }
            browser.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.browserChanged(state) }
            }
            browser.start(queue: .main)
            self.browser = browser
        }
        scheduleFallback()
        updateDirectDiscovery()
    }

    /// Automatic mode: if the Mac doesn't show up on Wi-Fi soon, also look over direct Wi-Fi.
    /// - Parameter restart: start the wait over; false keeps a wait that is already running.
    private func scheduleFallback(restart: Bool = true) {
        if !restart, let fallbackTask, !fallbackTask.isCancelled { return }
        fallbackTask?.cancel()
        guard connectionMode == .automatic, !isFallingBack else { return }
        fallbackTask = Task { [weak self] in
            try? await Task.sleep(for: ConnectionMode.fallbackDelay)
            guard let self, !Task.isCancelled else { return }
            self.fallbackTask = nil
            guard self.isActive, self.connectionMode == .automatic, self.needsDirectFallback else { return }
            Self.log.info("Mac not found on Wi-Fi; also searching over direct Wi-Fi")
            self.isFallingBack = true
            self.updateDirectDiscovery()
        }
    }

    private var isConnectedOverWiFi: Bool { isConnected && connectedOverDirect == false }

    /// Whether the Mac we want isn't reachable over the shared Wi-Fi network.
    private var needsDirectFallback: Bool {
        if isConnectedOverWiFi { return false }
        switch phase {
        case .connecting(let id, _), .pairing(let id, _, _, _):
            // Reaching one particular Mac (e.g. reconnecting): only that Mac matters, not other trusted ones.
            return wifiFound[id] == nil || wifiUnreachable.contains(id)
        default:
            // Before the first pairing any Mac on Wi-Fi will do; afterwards, any trusted one.
            if trusted.isEmpty { return wifiFound.isEmpty }
            return !trusted.contains { wifiFound[$0.id] != nil && !wifiUnreachable.contains($0.id) }
        }
    }

    /// Starts or stops the direct Wi-Fi (AWDL) browser according to the mode and the fallback state.
    private func updateDirectDiscovery() {
        let wanted: Bool = switch connectionMode {
        case .direct: isActive
        case .wifiOnly: false
        case .automatic: isActive && isFallingBack
        }
        if wanted, directBrowser == nil {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: ProtocolInfo.bonjourServiceType, domain: nil),
                                    using: SecureConnection.parameters(peerToPeer: true))
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                MainActor.assumeIsolated { self?.update(results, direct: true) }
            }
            browser.start(queue: .main)
            directBrowser = browser
        } else if !wanted {
            stopDirectBrowsing()
        }
        if connectionMode != .automatic { isFallingBack = false }
    }

    private func stopDirectBrowsing() {
        directBrowser?.cancel()
        directBrowser = nil
        directFound = [:]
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

    private func update(_ results: Set<NWBrowser.Result>, direct: Bool) {
        var found: [UUID: (name: String, endpoint: NWEndpoint)] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata,
                  let id = txt[ProtocolInfo.txtHostIDKey].flatMap(UUID.init(uuidString:)),
                  case .service(let name, _, _, _) = result.endpoint else { continue }
            found[id] = (name, result.endpoint)
        }
        if direct {
            directFound = found
        } else {
            wifiFound = found
            if connectionMode == .automatic { wifiDiscoveryChanged() }
        }
        autoConnectIfPossible()
    }

    /// Automatic mode: once the Mac is reachable on Wi-Fi again, leave direct Wi-Fi.
    private func wifiDiscoveryChanged() {
        let usingDirect = connectedOverDirect == true || (connection != nil && pendingOverDirect)
        if !needsDirectFallback, !usingDirect {
            // Found on Wi-Fi and not using direct: stop the fallback search.
            fallbackTask?.cancel()
            isFallingBack = false
            updateDirectDiscovery()
        } else if needsDirectFallback, !isFallingBack {
            // The Mac dropped off Wi-Fi: start the wait before looking over direct Wi-Fi.
            scheduleFallback(restart: false)
        }
        guard connectedOverDirect == true, let id = connectedHostID, wifiFound[id] != nil, !wifiUnreachable.contains(id) else {
            migrateTask?.cancel()
            return
        }
        // Wait a moment so a flickering network doesn't bounce the connection, then reconnect over Wi-Fi.
        guard migrateTask == nil else { return }
        migrateTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled else { return }
            self.migrateTask = nil
            guard self.connectedOverDirect == true, self.connectedHostID == id, self.wifiFound[id] != nil,
                  !self.wifiUnreachable.contains(id) else { return }
            Self.log.info("Mac reachable on Wi-Fi again; moving off direct Wi-Fi")
            self.closeConnection()
            self.phase = .idle
            // As a reconnect, so a Wi-Fi attempt that fails retries (and can fall back) instead of giving up.
            // The direct browser keeps running until the Wi-Fi connection is established.
            self.connect(to: id, isReconnect: true)
        }
    }

    private func autoConnectIfPossible() {
        guard isActive, connection == nil, reconnectTask == nil else { return }
        switch phase {
        case .idle, .failed(nil, _): break
        default: return
        }
        // Prefer the last Mac; otherwise the only trusted Mac nearby.
        let nearbyTrusted = trusted.filter { discovered[$0.id] != nil }
        if let last = lastHostID, nearbyTrusted.contains(where: { $0.id == last }) {
            connect(to: last)
        } else if nearbyTrusted.count == 1, lastHostID == nil {
            connect(to: nearbyTrusted[0].id)
        }
    }

    // MARK: Connecting

    func connect(to hostID: UUID, isReconnect: Bool = false) {
        guard let endpoint = discovered[hostID]?.endpoint else {
            phase = .failed(hostID: hostID, message: "That Mac isn’t nearby. Make sure MacRemote Host is running on it.")
            return
        }
        closeConnection()
        userClosed = false
        activeHostID = hostID

        let mode: ClientHandshake.Mode
        if let peer = trusted.first(where: { $0.id == hostID }) {
            mode = .authenticate(peer)
            phase = .connecting(hostID: hostID, isReconnect: isReconnect)
        } else {
            mode = .pair
            phase = .pairing(hostID: hostID, hostName: discovered[hostID]?.name ?? "Mac", code: nil, confirmed: false)
        }

        handshake = ClientHandshake(deviceID: deviceID, deviceName: deviceName, mode: mode)
        // Wi-Fi whenever the Mac was found there; direct Wi-Fi only for a Mac found only that way, or one that
        // Bonjour shows on Wi-Fi but that couldn't be reached there.
        let wifiUsable = wifiFound[hostID] != nil && !(connectionMode != .wifiOnly && wifiUnreachable.contains(hostID) && directFound[hostID] != nil)
        let overDirect = !wifiUsable && (connectionMode == .direct || directFound[hostID] != nil)
        pendingOverDirect = overDirect
        let target = overDirect ? directFound[hostID]?.endpoint ?? endpoint : endpoint
        let connection = SecureConnection(connection: NWConnection(to: target, using: SecureConnection.parameters(peerToPeer: overDirect)))
        connection.onReady = { [weak self, weak connection] in
            guard let self, let connection, var handshake = self.handshake else { return }
            connection.sendHandshake(handshake.start())
            self.handshake = handshake
        }
        connection.onHandshake = { [weak self] message in self?.receive(message) }
        connection.onMessage = { [weak self] message in self?.receive(message) }
        connection.onBinary = { [weak self] packet in self?.window.receive(packet: packet) }
        connection.onClose = { [weak self, weak connection] reason in
            guard let self, let connection, connection === self.connection else { return }
            self.connectionClosed(reason)
        }
        self.connection = connection
        connection.start()

        connectTimeout?.cancel()
        connectTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, !Task.isCancelled else { return }
            switch self.phase {
            case .connecting(let id, let isReconnect):
                if self.retryOverDirect(id, isReconnect: isReconnect) { return }
                self.fail("Couldn’t reach the Mac. Check that both devices are on the same network.")
            case .pairing(let id, _, nil, _):
                if self.retryOverDirect(id, isReconnect: false) { return }
                self.fail("Couldn’t reach the Mac. Check that both devices are on the same network.")
            default: break
            }
        }
    }

    /// Automatic mode: a Wi-Fi attempt failed before the session was up. Look over direct Wi-Fi too, and if the
    /// Mac is already visible there, remember that Wi-Fi doesn't work for it and retry over direct Wi-Fi at once.
    /// Returns whether a direct attempt was started.
    private func retryOverDirect(_ hostID: UUID, isReconnect: Bool) -> Bool {
        if pendingOverDirect {
            // Direct Wi-Fi didn't work either, so the Mac is simply away (asleep, restarting): Wi-Fi wasn't to blame.
            wifiUnreachable.remove(hostID)
            return false
        }
        guard connectionMode == .automatic, isActive else { return false }
        if !isFallingBack {
            isFallingBack = true
            updateDirectDiscovery()
        }
        // Only blame Wi-Fi once the Mac is known to be reachable another way; a Mac that is simply restarting
        // must not leave this phone on direct Wi-Fi (and AirDrop's link busy) once it's back.
        guard directFound[hostID] != nil else { return false }
        wifiUnreachable.insert(hostID)
        Self.log.info("Couldn’t reach the Mac over Wi-Fi; trying direct Wi-Fi")
        connect(to: hostID, isReconnect: isReconnect)
        return true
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
        connectedOverDirect = pendingOverDirect
        if connectedOverDirect == false {
            wifiUnreachable.remove(host.id)
            // Connected over Wi-Fi: the direct fallback isn't needed.
            fallbackTask?.cancel()
            isFallingBack = false
            updateDirectDiscovery()
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        startHeartbeat()
        if windowHostID != host.id {
            if windowHostID != nil { window.hostChanged() }
            windowHostID = host.id
        }
        windowSupportPending = true
    }

    // MARK: Session traffic

    private func receive(_ message: WireMessage) {
        lastHeard = Date()
        switch message {
        case .state(let state):
            hostState = state
            if state.nowPlaying?.artworkID == nil { artwork = nil }
            // The first state tells us whether this Mac supports Window; resume a viewer that was open.
            if windowSupportPending {
                windowSupportPending = false
                if supportsWindow { window.connectionEstablished() }
            }
        case .windowEvent(let event):
            window.handle(event)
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
        case .appActions(let menu):
            // Only the latest request counts; a slow answer for an earlier long-press is dropped.
            if menu.requestID == appActionsRequestID { appActions = menu }
        case .pong, .ping, .command, .window, .appActionsRequest:
            break
        }
    }

    /// Whether the connected Mac's host supports Window (older hosts would drop the session on Window messages).
    var supportsWindow: Bool {
        isConnected && hostState?.supports(HostFeature.window) == true
    }

    private func sendWindow(_ message: WindowClientMessage) {
        guard supportsWindow, let connection else { return }
        connection.send(.window(message))
    }

    /// Whether the connected Mac builds long-press menus for apps (older hosts would drop the session).
    var supportsAppActions: Bool {
        isConnected && hostState?.supports(HostFeature.appActions) == true
    }

    /// Asks the Mac for an app's long-press menu; the answer lands in `appActions`.
    func requestAppActions(for bundleID: String) {
        appActions = nil
        #if DEBUG
        if isDemo { appActions = Self.demoAppActions(for: bundleID, apps: apps); return }
        #endif
        guard supportsAppActions, let connection else { return }
        let request = AppActionsRequest(bundleID: bundleID)
        appActionsRequestID = request.requestID
        connection.send(.appActionsRequest(request))
    }

    func cancelAppActions() {
        appActionsRequestID = nil
        appActions = nil
    }

    /// Sends a command to the connected Mac. High-frequency commands are fire-and-forget.
    func send(_ command: RemoteCommand) {
        guard isConnected, let connection else { return }
        // Older hosts don't know pointer.moveTo; it only exists alongside Window.
        if case .movePointerTo = command, !supportsWindow { return }
        // Nor app.action, which only exists alongside app actions.
        if case .appAction = command, !supportsAppActions { return }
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
        let wasReconnecting = isReconnecting
        closeConnection()
        guard !userClosed else { return }

        // Never got a session over Wi-Fi: try direct Wi-Fi (Automatic) before reporting a failure.
        if !wasConnected, let hostID, case .connecting = phase, retryOverDirect(hostID, isReconnect: wasReconnecting) { return }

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
        // Automatic: if the Mac has left the Wi-Fi network, start the wait before looking over direct Wi-Fi.
        if connectionMode == .automatic, !isFallingBack, needsDirectFallback { scheduleFallback(restart: false) }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            if self.discovered[hostID] != nil {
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
        appActions = nil
        appActionsRequestID = nil
        pendingCommands.removeAll()
        windowSupportPending = false
        connectedOverDirect = nil
        migrateTask?.cancel()
        migrateTask = nil
        window.connectionLost()
    }
}

#if DEBUG
// MARK: Screenshot demo (Debug builds only; launch with -ScreenshotDemo)

extension RemoteClient {
    private static let demoHostID = UUID(uuidString: "6F1C2A4E-0B7D-4E52-9C1A-3D2B8E5F7A10")!

    private static func demoIcon(_ symbol: String, _ color: UIColor) -> Data? {
        let size = CGSize(width: 96, height: 96)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            color.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 22).fill()
            let config = UIImage.SymbolConfiguration(pointSize: 46, weight: .semibold)
            if let glyph = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                glyph.draw(at: CGPoint(x: (size.width - glyph.size.width) / 2, y: (size.height - glyph.size.height) / 2))
            }
        }.pngData()
    }

    private static func demoArtwork() -> UIImage {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.98, green: 0.36, blue: 0.42, alpha: 1).cgColor,
                          UIColor(red: 0.45, green: 0.22, blue: 0.85, alpha: 1).cgColor,
                          UIColor(red: 0.10, green: 0.55, blue: 0.95, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.55, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.18).setFill()
            UIBezierPath(ovalIn: CGRect(x: 150, y: 150, width: 300, height: 300)).fill()
            UIColor.white.withAlphaComponent(0.35).setFill()
            UIBezierPath(ovalIn: CGRect(x: 255, y: 255, width: 90, height: 90)).fill()
        }
    }

    fileprivate func loadScreenshotDemo() {
        isDemo = true
        let name = "MacBook Pro"
        trusted = [PairedPeer(id: Self.demoHostID, name: name, key: Data(count: 32))]
        phase = .connected(hostID: Self.demoHostID)
        let track = NowPlaying(appName: "Spotify", bundleID: "com.spotify.client", title: "Golden Hour Drive",
                               artist: "Neon Coast", album: "Late Summer", isPlaying: true,
                               position: 97, duration: 243, canSeek: true, artworkID: "demo")
        hostState = HostState(hostName: name, volume: 0.62, isMuted: false, nowPlaying: track,
                              frontmostBundleID: "com.spotify.client", permissions: HostPermissions(canPostEvents: true),
                              features: [HostFeature.appActions])
        artwork = ("demo", Self.demoArtwork())
        apps = [
            AppInfo(bundleID: "com.google.Chrome", name: "Chrome", isRunning: true, canLaunch: true, icon: Self.demoChromeIcon()),
            AppInfo(bundleID: "com.apple.Safari", name: "Safari", isRunning: true, canLaunch: true, icon: Self.demoIcon("safari.fill", .systemBlue)),
            AppInfo(bundleID: "com.spotify.client", name: "Spotify", isRunning: true, canLaunch: true, icon: Self.demoIcon("music.note", .systemGreen)),
            AppInfo(bundleID: "com.apple.Notes", name: "Notes", isRunning: true, canLaunch: true, icon: Self.demoIcon("note.text", .systemYellow)),
            AppInfo(bundleID: "com.apple.Music", name: "Music", isRunning: false, canLaunch: true, icon: Self.demoIcon("music.quarternote.3", .systemPink)),
            AppInfo(bundleID: "com.apple.TV", name: "TV", isRunning: false, canLaunch: true, icon: Self.demoIcon("tv.fill", .darkGray)),
            AppInfo(bundleID: "com.apple.Keynote", name: "Keynote", isRunning: false, canLaunch: true, icon: Self.demoIcon("play.rectangle.fill", .systemIndigo)),
            AppInfo(bundleID: "us.zoom.xos", name: "Zoom", isRunning: false, canLaunch: true, icon: Self.demoIcon("video.fill", .systemTeal)),
        ]
    }

    /// A simple Chrome-style mark (three wedges around a blue centre) for the demo grid.
    private static func demoChromeIcon() -> Data? {
        let size = CGSize(width: 96, height: 96)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIColor(white: 0.96, alpha: 1).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 22).fill()
            let center = CGPoint(x: 48, y: 48), radius: CGFloat = 34
            let wedges: [(UIColor, CGFloat, CGFloat)] = [
                (UIColor(red: 0.86, green: 0.27, blue: 0.22, alpha: 1), -150, -30),
                (UIColor(red: 0.99, green: 0.80, blue: 0.18, alpha: 1), -30, 90),
                (UIColor(red: 0.12, green: 0.62, blue: 0.33, alpha: 1), 90, 210),
            ]
            for (color, start, end) in wedges {
                let path = UIBezierPath()
                path.move(to: center)
                path.addArc(withCenter: center, radius: radius, startAngle: start * .pi / 180, endAngle: end * .pi / 180, clockwise: true)
                path.close()
                color.setFill()
                path.fill()
            }
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 48 - 16, y: 48 - 16, width: 32, height: 32)).fill()
            UIColor(red: 0.10, green: 0.45, blue: 0.91, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 48 - 12.5, y: 48 - 12.5, width: 25, height: 25)).fill()
        }.pngData()
    }

    /// Sample long-press menus built by the same `AppActionMenu.build` the Mac uses. Made-up tabs, never real ones.
    fileprivate static func demoAppActions(for bundleID: String, apps: [AppInfo]) -> AppActions {
        let app = apps.first { $0.bundleID == bundleID }
        let name = app?.name ?? "App"
        var privateTitle: String?
        var tabs: [BrowserTab]?
        switch bundleID {
        case "com.google.Chrome":
            privateTitle = "New Incognito Window"
            tabs = [
                BrowserTab(windowID: 1_204_118, index: 1, title: "MacRemote on GitHub", url: "https://github.com/Eeman1113/MacRemote", isActive: true),
                BrowserTab(windowID: 1_204_118, index: 2, title: "Weather - 7 day forecast", url: "https://weather.com/forecast", isActive: false),
                BrowserTab(windowID: 1_204_118, index: 3, title: "Inbox", url: "https://mail.google.com/mail/u/0/", isActive: false),
                BrowserTab(windowID: 1_204_131, index: 1, title: "Lo-fi beats - YouTube", url: "https://www.youtube.com/watch", isActive: true),
                BrowserTab(windowID: 1_204_131, index: 2, title: "Easy weeknight pasta recipes", url: "https://www.bbcgoodfood.com/recipes", isActive: false),
            ]
        case "com.apple.Safari":
            privateTitle = "New Private Window"
            tabs = [
                BrowserTab(windowID: 4021, index: 1, title: "Swift.org - Documentation", url: "https://www.swift.org/documentation/", isActive: false),
                BrowserTab(windowID: 4021, index: 2, title: "Weekend trip ideas", url: "https://www.lonelyplanet.com/articles", isActive: true),
                BrowserTab(windowID: 4021, index: 3, title: "Apple Developer News", url: "https://developer.apple.com/news/", isActive: false),
                BrowserTab(windowID: 4021, index: 4, title: "Hacker News", url: "https://news.ycombinator.com/", isActive: false),
            ]
        default:
            break
        }
        return AppActionMenu.build(requestID: UUID(), bundleID: bundleID, appName: name, isRunning: app?.isRunning ?? true,
                                   canLaunch: app?.canLaunch ?? true, privateWindowTitle: privateTitle, tabs: tabs)
    }
}
#endif
