import AppKit
import MacRemoteKit
import Network
import os
import ServiceManagement

/// The Mac host: advertises over Bonjour, accepts paired phones, routes commands and publishes state.
@MainActor
@Observable
final class HostController {
    enum ListenerStatus: Equatable {
        case starting
        case advertising
        case failed(String)
    }

    // Observable state for the menu bar UI.
    private(set) var listenerStatus = ListenerStatus.starting
    private(set) var trustedDevices: [PairedPeer] = []
    private(set) var sessions: [HostSession] = []
    private(set) var pendingPairing: (session: HostSession, request: PairingApprovalRequest)?
    private(set) var canPostEvents = EventPoster.hasAccess
    private(set) var canCaptureScreen = ScreenCapturePermission.isGranted
    /// Sessions currently viewing the screen through Window (drives the menu bar indicator).
    private(set) var viewingSessions: [HostSession] = []
    /// A phone tried Window without Screen Recording permission.
    private(set) var windowNeedsPermission = false
    private(set) var lastError: String?

    var allowPairing: Bool {
        didSet { UserDefaults.standard.set(allowPairing, forKey: "allowPairing") }
    }

    /// How phones may reach this Mac. Automatic (default) also advertises on direct Wi-Fi so a phone that
    /// can't find the Mac on the shared network can fall back; the phone decides when to use it.
    var connectionMode: ConnectionMode {
        didSet {
            guard connectionMode != oldValue else { return }
            UserDefaults.standard.set(connectionMode.rawValue, forKey: ConnectionMode.defaultsKey)
            if connectionMode.hostAllowsDirect != oldValue.hostAllowsDirect { startListener() }
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                lastError = "Couldn’t change Open at Login: \(error.localizedDescription)"
            }
        }
    }

    var connectedSessions: [HostSession] { sessions.filter(\.isEstablished) }

    let hostID: UUID
    let hostName: String
    let apps = MacApplicationEngine()
    let nowPlaying = NowPlayingMonitor()

    private let trustStore = KeychainTrustStore(service: "com.eeman1113.macremote.host.trusted-iphones")
    private let audio = MacAudioEngine()
    private let input = MacInputEngine()
    private let system = MacSystemEngine()
    @ObservationIgnored private lazy var appActions = MacAppActionEngine(apps: apps)
    @ObservationIgnored private lazy var router = CommandRouter(media: MacMediaEngine(monitor: nowPlaying), audio: audio, input: input,
                                            apps: apps, system: system, appActions: appActions)
    private var listener: NWListener?
    private var lastBroadcastState: HostState?
    private var stateTask: Task<Void, Never>?
    private var catalogDebounce: Task<Void, Never>?
    private static let log = Logger(subsystem: "com.eeman1113.macremote.host", category: "Host")
    private static let maxSessions = 4
    @ObservationIgnored private var windowObservers: [NSObjectProtocol] = []

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: "hostID").flatMap(UUID.init(uuidString:)) {
            hostID = saved
        } else {
            hostID = UUID()
            defaults.set(hostID.uuidString, forKey: "hostID")
        }
        hostName = Host.current().localizedName ?? "Mac"
        allowPairing = defaults.object(forKey: "allowPairing") as? Bool ?? true
        connectionMode = ConnectionMode.stored(in: defaults)
        trustedDevices = trustStore.all()

        nowPlaying.onChange = { [weak self] in self?.broadcastState() }
        apps.onCatalogChange = { [weak self] in self?.scheduleCatalogBroadcast() }
    }

    func start() {
        observeSystemEvents()
        startListener()
        stateTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Listener

    private func startListener() {
        listener?.cancel()
        listenerStatus = .starting
        do {
            let listener = try NWListener(using: SecureConnection.parameters(peerToPeer: connectionMode.hostAllowsDirect))
            let txt = NWTXTRecord([ProtocolInfo.txtHostIDKey: hostID.uuidString, ProtocolInfo.txtVersionKey: "\(ProtocolInfo.version)"])
            listener.service = NWListener.Service(name: hostName, type: ProtocolInfo.bonjourServiceType, txtRecord: txt)
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            listenerStatus = .failed(error.localizedDescription)
            retryListener()
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            listenerStatus = .advertising
        case .failed(let error), .waiting(let error):
            Self.log.error("Listener: \(error.localizedDescription, privacy: .public)")
            listenerStatus = .failed(error.localizedDescription)
            retryListener()
        default:
            break
        }
    }

    private func retryListener() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.startListener()
        }
    }

    // MARK: Sessions

    private func accept(_ connection: NWConnection) {
        guard sessions.count < Self.maxSessions else {
            connection.cancel()
            return
        }
        let store = trustStore
        let handshake = ServerHandshake(hostID: hostID, hostName: hostName,
                                        pairingAllowed: { [weak self] in
                                            // One pairing prompt at a time keeps a noisy network from stacking dialogs.
                                            MainActor.assumeIsolated { (self?.allowPairing ?? false) && self?.pendingPairing == nil }
                                        },
                                        lookupPeer: { store.peer(id: $0) })
        let session = HostSession(connection: connection, handshake: handshake, hooks: HostSession.Hooks(
            requestApproval: { [weak self] session, request in self?.requestApproval(session, request) },
            paired: { [weak self] peer in self?.trust(peer) },
            established: { [weak self] session in self?.established(session) },
            command: { [weak self] session, envelope in self?.handle(envelope, from: session) },
            windowStateChanged: { [weak self] _ in self?.refreshViewers() },
            appActions: { [weak self] session, request in self?.sendAppActions(for: request, to: session) },
            closed: { [weak self] session in self?.closed(session) }
        ))
        sessions.append(session)
        session.start()
    }

    private func requestApproval(_ session: HostSession, _ request: PairingApprovalRequest) {
        pendingPairing = (session, request)
        PairingPromptPresenter.shared.present(request: request, hostName: hostName) { [weak self, weak session] approved in
            session?.decide(approved: approved)
            if self?.pendingPairing?.session === session { self?.pendingPairing = nil }
        }
    }

    private func trust(_ peer: PairedPeer) {
        do {
            try trustStore.save(peer)
        } catch {
            lastError = "Couldn’t save the pairing: \(error)"
        }
        trustedDevices = trustStore.all()
    }

    private func established(_ session: HostSession) {
        Self.log.info("Session established with \(session.peer?.name ?? "?", privacy: .public)")
        nowPlaying.start()
        sessions = sessions // Publish the change for observers.
        let state = currentState()
        session.send(.state(state))
        session.send(.apps(apps.catalog()))
        if let artwork = nowPlaying.artwork { session.send(.artwork(artwork)) }
    }

    private func closed(_ session: HostSession) {
        sessions.removeAll { $0 === session }
        refreshViewers()
        if pendingPairing?.session === session {
            pendingPairing = nil
            PairingPromptPresenter.shared.dismiss()
        }
        if connectedSessions.isEmpty { nowPlaying.stop() }
    }

    func revoke(_ peer: PairedPeer) {
        try? trustStore.remove(id: peer.id)
        trustedDevices = trustStore.all()
        for session in sessions where session.peer?.id == peer.id {
            session.send(.goodbye(reason: "This Mac no longer trusts this phone."))
            session.close()
        }
    }

    func disconnect(_ session: HostSession) {
        session.send(.goodbye(reason: "Disconnected from the Mac."))
        session.close()
    }

    func requestAccessibility() {
        EventPoster.requestAccess()
    }

    func requestScreenRecording() {
        ScreenCapturePermission.request()
    }

    // MARK: Window

    private func refreshViewers() {
        viewingSessions = sessions.filter { $0.window?.isActive == true }
        windowNeedsPermission = !canCaptureScreen && sessions.contains { $0.window?.needsPermission == true }
    }

    /// Stops every Window stream (menu bar "Stop Sharing Screen").
    func stopAllScreenSharing() {
        for session in sessions {
            session.window?.serially { await $0.stop(reason: .stoppedOnMac) }
        }
    }

    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        windowObservers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                for session in self?.sessions ?? [] { session.window?.serially { await $0.pauseForSleep() } }
            }
        })
        windowObservers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                for session in self?.sessions ?? [] { session.window?.serially { await $0.resumeAfterWake() } }
            }
        })
        windowObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                for session in self?.sessions ?? [] { session.window?.serially { await $0.displaysChanged() } }
            }
        })
        windowObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                for session in self?.sessions ?? [] {
                    // Only phones that used Window understand Window events (#10).
                    if session.window != nil { session.send(.windowEvent(.stopped(.hostQuit))) }
                    session.send(.goodbye(reason: "MacRemote Host quit."))
                }
            }
        })
    }

    // MARK: Commands and state

    private func handle(_ envelope: CommandEnvelope, from session: HostSession) -> CommandResponse? {
        if envelope.command.isAsynchronous {
            // App actions may wait on AppleScript: answer when done, without holding up other commands.
            Task { [weak self, weak session] in
                guard let self else { return }
                let response = await router.handleAsync(envelope)
                if let response { session?.send(.response(response)) }
                // Show the effect (frontmost app, a quit app) without waiting for the next tick.
                try? await Task.sleep(for: .milliseconds(400))
                broadcastState()
            }
            return nil
        }
        let response = router.handle(envelope)
        if case .setVolume = envelope.command { broadcastState() }
        if case .stepVolume = envelope.command { broadcastState() }
        if case .setMuted = envelope.command { broadcastState() }
        if case .toggleMute = envelope.command { broadcastState() }
        return response
    }

    // MARK: App actions

    private func sendAppActions(for request: AppActionsRequest, to session: HostSession) {
        Task { [weak self, weak session] in
            guard let self else { return }
            let menu = await appActions.actions(for: request)
            session?.send(.appActions(menu))
        }
    }

    private func tick() {
        canPostEvents = EventPoster.hasAccess
        canCaptureScreen = ScreenCapturePermission.isGranted
        if canCaptureScreen, windowNeedsPermission { windowNeedsPermission = false }
        guard !connectedSessions.isEmpty else { return }
        broadcastState()
    }

    private func currentState() -> HostState {
        let audio = audio.snapshot
        return HostState(hostName: hostName, volume: audio.volume, isMuted: audio.isMuted, nowPlaying: nowPlaying.nowPlaying,
                         frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                         permissions: HostPermissions(canPostEvents: canPostEvents, canCaptureScreen: canCaptureScreen),
                         playerHint: nowPlaying.hint, features: [HostFeature.window, HostFeature.appActions])
    }

    private var lastArtworkID: String?

    private func broadcastState() {
        let state = currentState()
        let targets = connectedSessions
        guard !targets.isEmpty else { return }
        if let artwork = nowPlaying.artwork, artwork.id != lastArtworkID {
            lastArtworkID = artwork.id
            for session in targets { session.send(.artwork(artwork)) }
        }
        if let last = lastBroadcastState, Self.isEquivalent(last, state) { return }
        lastBroadcastState = state
        for session in targets { session.send(.state(state)) }
    }

    private static func isEquivalent(_ a: HostState, _ b: HostState) -> Bool {
        var a = a, b = b
        let playing = switch (a.nowPlaying, b.nowPlaying) {
        case (nil, nil): true
        case (let x?, let y?): x.isEquivalent(to: y)
        default: false
        }
        a.nowPlaying = nil
        b.nowPlaying = nil
        return playing && a == b
    }

    private func scheduleCatalogBroadcast() {
        catalogDebounce?.cancel()
        catalogDebounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            let catalog = apps.catalog()
            for session in connectedSessions { session.send(.apps(catalog)) }
        }
    }
}
