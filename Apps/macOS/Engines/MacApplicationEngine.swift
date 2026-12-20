import AppKit
import MacRemoteKit

/// Launching and switching apps. The phone can only launch apps on the user's allowlist; it can switch to any
/// regular app that is already running (the same thing ⌘-Tab does).
@MainActor
@Observable
final class MacApplicationEngine: ApplicationEngine {
    /// Bundle IDs the phone may launch. Persisted in UserDefaults.
    private(set) var allowlist: [String]
    var onCatalogChange: (() -> Void)?

    private static let defaultsKey = "launchAllowlist"
    static let suggested = [
        "com.apple.Music", "com.spotify.client", "org.videolan.vlc", "com.apple.TV", "com.apple.podcasts",
        "com.apple.QuickTimePlayerX", "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser",
        "org.mozilla.firefox", "com.apple.Photos", "com.apple.finder", "com.apple.FaceTime",
    ]

    private var iconCache: [String: Data] = [:]
    private var observers: [NSObjectProtocol] = []

    init() {
        if let saved = UserDefaults.standard.stringArray(forKey: Self.defaultsKey) {
            allowlist = saved
        } else {
            allowlist = Self.suggested.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onCatalogChange?() }
            })
        }
    }

    // MARK: Allowlist

    func allow(_ bundleID: String) {
        guard !allowlist.contains(bundleID) else { return }
        allowlist.append(bundleID)
        persist()
    }

    func disallow(_ bundleID: String) {
        allowlist.removeAll { $0 == bundleID }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(allowlist, forKey: Self.defaultsKey)
        onCatalogChange?()
    }

    // MARK: ApplicationEngine

    func launch(bundleID: String) throws(RemoteError) {
        guard allowlist.contains(bundleID) else {
            throw RemoteError(.notAllowed, "This app isn’t on the Mac’s launch list. Add it in MacRemote Host › Settings.")
        }
        try open(bundleID)
    }

    func activate(bundleID: String) throws(RemoteError) {
        guard allowlist.contains(bundleID) || Self.runningRegularApps().contains(where: { $0.bundleIdentifier == bundleID }) else {
            throw RemoteError(.notAllowed, "That app isn’t running.")
        }
        try open(bundleID)
    }

    private func open(_ bundleID: String) throws(RemoteError) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw RemoteError(.failed, "The app isn’t installed.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: Catalog

    /// Allowlisted apps plus running regular apps, with icons.
    func catalog() -> [AppInfo] {
        let running = Self.runningRegularApps()
        let runningIDs = Set(running.compactMap(\.bundleIdentifier))
        var apps: [AppInfo] = allowlist.compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return AppInfo(bundleID: id, name: Self.displayName(at: url), isRunning: runningIDs.contains(id), canLaunch: true, icon: icon(for: id, at: url))
        }
        let listed = Set(apps.map(\.bundleID))
        for app in running {
            guard let id = app.bundleIdentifier, !listed.contains(id), let url = app.bundleURL else { continue }
            apps.append(AppInfo(bundleID: id, name: app.localizedName ?? Self.displayName(at: url), isRunning: true, canLaunch: false,
                                icon: icon(for: id, at: url)))
        }
        return apps
    }

    static func runningRegularApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }
    }

    static func displayName(at url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func icon(for bundleID: String, at url: URL) -> Data? {
        if let cached = iconCache[bundleID] { return cached }
        let data = ImageResizer.png(from: NSWorkspace.shared.icon(forFile: url.path), maxPixels: 96)
        iconCache[bundleID] = data
        return data
    }
}
