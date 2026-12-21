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
    private(set) var lastError: String?
    /// The TCP port the listener is bound to, once it's ready.
    private(set) var listeningPort: UInt16?
    /// False when `ProtocolInfo.defaultPort` was taken and the listener fell back to an ephemeral port.
    private(set) var usingFixedPort = true
    /// This Mac's Tailscale IPv4 (100.64.0.0/10), if Tailscale is up.
    private(set) var tailscaleAddress: String?
    /// This Mac's MagicDNS name (no trailing dot), if the Tailscale CLI could tell us.
    private(set) var tailscaleDNSName: String?

    var allowPairing: Bool {
        didSet { UserDefaults.standard.set(allowPairing, forKey: "allowPairing") }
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
    @ObservationIgnored private lazy var router = CommandRouter(media: MacMediaEngine(monitor: nowPlaying), audio: audio, input: input,
                                            apps: apps, system: system)
    private var listener: NWListener?
    /// The port the current listener was asked for; nil means ephemeral.
    private var requestedPort: UInt16?
    private var retryTask: Task<Void, Never>?
    private var networkTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshingNetwork = false
    @ObservationIgnored private var lastPortReclaimAttempt = Date.distantPast
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    private var lastBroadcastState: HostState?
    private var stateTask: Task<Void, Never>?
    private var catalogDebounce: Task<Void, Never>?
    private static let log = Logger(subsystem: "com.eeman1113.macremote.host", category: "Host")
    private static let maxSessions = 4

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
        trustedDevices = trustStore.all()

        nowPlaying.onChange = { [weak self] in self?.broadcastState() }
        apps.onCatalogChange = { [weak self] in self?.scheduleCatalogBroadcast() }
    }

    func start() {
        startListener()
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNetworkInfo() }
        }
        pathMonitor.start(queue: .main)
        networkTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshNetworkInfo()
                self?.reclaimFixedPortIfFree()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        stateTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Listener

    /// Binds to `ProtocolInfo.defaultPort` so phones can connect by address (Tailscale, VPNs) where Bonjour
    /// doesn't reach. If that port is taken, falls back to an ephemeral port; Bonjour works either way.
    private func startListener(preferFixedPort: Bool = true) {
        retryTask?.cancel()
        retryTask = nil
        listener?.cancel()
        listener = nil
        listeningPort = nil
        listenerStatus = .starting
        let port = preferFixedPort ? ProtocolInfo.defaultPort : nil
        requestedPort = port
        do {
            let parameters = SecureConnection.parameters()
            let listener = if let port, let endpointPort = NWEndpoint.Port(rawValue: port) {
                try NWListener(using: parameters, on: endpointPort)
            } else {
                try NWListener(using: parameters)
            }
            let txt = NWTXTRecord([ProtocolInfo.txtHostIDKey: hostID.uuidString, ProtocolInfo.txtVersionKey: "\(ProtocolInfo.version)"])
            listener.service = NWListener.Service(name: hostName, type: ProtocolInfo.bonjourServiceType, txtRecord: txt)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    // Ignore late callbacks from a listener we've already replaced.
                    guard let self, let listener, listener === self.listener else { return }
                    self.listenerChanged(state, listener: listener)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            if port != nil {
                Self.log.error("Couldn't listen on port \(ProtocolInfo.defaultPort): \(error.localizedDescription, privacy: .public); using an ephemeral port")
                usingFixedPort = false
                startListener(preferFixedPort: false)
                return
            }
            listenerStatus = .failed(error.localizedDescription)
            retryListener()
        }
    }

    private func listenerChanged(_ state: NWListener.State, listener: NWListener) {
        switch state {
        case .ready:
            listenerStatus = .advertising
            listeningPort = listener.port?.rawValue
            usingFixedPort = requestedPort != nil
        case .failed(let error), .waiting(let error):
            Self.log.error("Listener: \(error.localizedDescription, privacy: .public)")
            if requestedPort != nil, case .posix(.EADDRINUSE) = error {
                // Another app holds our port. Fall back right away (no retry loop: the fallback never asks for it).
                usingFixedPort = false
                startListener(preferFixedPort: false)
                return
            }
            listenerStatus = .failed(error.localizedDescription)
            listeningPort = nil
            retryListener()
        default:
            break
        }
    }

    /// Schedules at most one rebuild; `.waiting` followed by `.failed` doesn't stack two.
    private func retryListener() {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            self.startListener()
        }
    }

    /// While on an ephemeral port, periodically check whether the fixed port came free and move back to it.
    /// Probing with a plain bind first avoids flapping the Bonjour advertisement while the port is still taken,
    /// and we only move while no phone is connected so nobody gets dropped.
    private func reclaimFixedPortIfFree() {
        guard !usingFixedPort, listenerStatus == .advertising, sessions.isEmpty,
              Date.now.timeIntervalSince(lastPortReclaimAttempt) >= 55 else { return }
        lastPortReclaimAttempt = .now
        guard NetworkInfo.isTCPPortFree(ProtocolInfo.defaultPort) else { return }
        Self.log.info("Port \(ProtocolInfo.defaultPort) is free again; moving the listener back to it")
        startListener()
    }

    // MARK: Network info

    /// Re-reads this Mac's Tailscale address (and MagicDNS name) off the main thread.
    func refreshNetworkInfo() {
        guard !isRefreshingNetwork else { return }
        isRefreshingNetwork = true
        Task { [weak self] in
            let info = await Task.detached(priority: .utility) { NetworkInfo.tailscale() }.value
            guard let self else { return }
            self.isRefreshingNetwork = false
            if self.tailscaleAddress != info.address { self.tailscaleAddress = info.address }
            if self.tailscaleDNSName != info.dnsName { self.tailscaleDNSName = info.dnsName }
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
            command: { [weak self] _, envelope in self?.handle(envelope) },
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

    // MARK: Commands and state

    private func handle(_ envelope: CommandEnvelope) -> CommandResponse? {
        let response = router.handle(envelope)
        if case .setVolume = envelope.command { broadcastState() }
        if case .stepVolume = envelope.command { broadcastState() }
        if case .setMuted = envelope.command { broadcastState() }
        if case .toggleMute = envelope.command { broadcastState() }
        return response
    }

    private func tick() {
        canPostEvents = EventPoster.hasAccess
        guard !connectedSessions.isEmpty else { return }
        broadcastState()
    }

    private func currentState() -> HostState {
        let audio = audio.snapshot
        return HostState(hostName: hostName, volume: audio.volume, isMuted: audio.isMuted, nowPlaying: nowPlaying.nowPlaying,
                         frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                         permissions: HostPermissions(canPostEvents: canPostEvents), playerHint: nowPlaying.hint)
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

/// Best-effort discovery of how to reach this Mac from outside the local network. Safe to call off the main actor.
nonisolated enum NetworkInfo {
    struct Tailscale: Sendable {
        var address: String?
        var dnsName: String?
    }

    static func tailscale() -> Tailscale {
        guard let address = tailscaleIPv4() else { return Tailscale() }
        return Tailscale(address: address, dnsName: magicDNSName())
    }

    /// First IPv4 address in Tailscale's CGNAT range, 100.64.0.0/10.
    static func tailscaleIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var found: String?
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let sockaddr = entry.ifa_addr, sockaddr.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let address = sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let octets = withUnsafeBytes(of: address.s_addr) { Array($0) } // Network byte order.
            guard octets[0] == 100, octets[1] & 0xC0 == 64 else { continue }
            found = octets.map(String.init).joined(separator: ".")
            if String(cString: entry.ifa_name).hasPrefix("utun") { break } // Prefer the Tailscale tunnel.
        }
        return found
    }

    /// Asks the Tailscale app's CLI for this device's MagicDNS name, giving up after a couple of seconds.
    static func magicDNSName() -> String? {
        let cli = URL(fileURLWithPath: "/Applications/Tailscale.app/Contents/MacOS/Tailscale")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { return nil }
        let process = Process()
        process.executableURL = cli
        process.arguments = ["status", "--json"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: timeout)
        let data = output.fileHandleForReading.readDataToEndOfFile() // Drains as it goes; ends when the CLI exits.
        timeout.cancel()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let me = json["Self"] as? [String: Any],
              var name = me["DNSName"] as? String else { return nil }
        while name.hasSuffix(".") { name.removeLast() }
        return name.isEmpty ? nil : name
    }

    /// Whether a TCP listener could bind `port` on all interfaces right now (dual-stack, like NWListener).
    static func isTCPPortFree(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var off: Int32 = 0
        setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        address.sin6_addr = in6addr_any
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
        }
        return result == 0
    }
}
