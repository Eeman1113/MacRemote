import Foundation

/// What the host is currently playing, as reported by an app adapter.
public struct NowPlaying: Codable, Equatable, Sendable {
    public var appName: String
    public var bundleID: String
    public var title: String
    public var artist: String?
    public var album: String?
    public var isPlaying: Bool
    /// Seconds into the track at `sampledAt`.
    public var position: Double?
    /// Track length in seconds.
    public var duration: Double?
    public var canSeek: Bool
    /// Identifies the artwork sent separately in an `artwork` message; nil when there is none.
    public var artworkID: String?
    public var sampledAt: Date

    public init(appName: String, bundleID: String, title: String, artist: String? = nil, album: String? = nil,
                isPlaying: Bool, position: Double? = nil, duration: Double? = nil, canSeek: Bool = false,
                artworkID: String? = nil, sampledAt: Date = Date()) {
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.canSeek = canSeek
        self.artworkID = artworkID
        self.sampledAt = sampledAt
    }

    /// Playback position extrapolated to `date` while playing.
    public func estimatedPosition(at date: Date = Date()) -> Double? {
        guard let position else { return nil }
        let elapsed = isPlaying ? max(0, date.timeIntervalSince(sampledAt)) : 0
        let estimate = position + elapsed
        if let duration { return min(estimate, duration) }
        return estimate
    }

    /// Equality ignoring sampling time and small position drift, used to avoid redundant broadcasts.
    public func isEquivalent(to other: NowPlaying) -> Bool {
        var a = self, b = other
        a.sampledAt = .distantPast
        b.sampledAt = .distantPast
        let drift = abs((estimatedPosition() ?? 0) - (other.estimatedPosition() ?? 0))
        a.position = nil
        b.position = nil
        return a == b && drift < 1.5
    }
}

/// macOS permissions the host needs for each feature group.
public struct HostPermissions: Codable, Equatable, Sendable {
    /// Accessibility / "post events" access — required for media keys, pointer and keyboard.
    public var canPostEvents: Bool
    /// Screen Recording access — required for Window. Optional for older hosts.
    public var canCaptureScreen: Bool?

    public init(canPostEvents: Bool, canCaptureScreen: Bool? = nil) {
        self.canPostEvents = canPostEvents
        self.canCaptureScreen = canCaptureScreen
    }
}

/// Periodic snapshot the host pushes after authentication and whenever something changes.
public struct HostState: Codable, Equatable, Sendable {
    public var hostName: String
    public var volume: Double?
    public var isMuted: Bool?
    public var nowPlaying: NowPlaying?
    public var frontmostBundleID: String?
    public var permissions: HostPermissions
    /// Why a player the user may expect isn't showing (e.g. a browser setting). Optional for older hosts.
    public var playerHint: String?
    /// Optional capabilities (see `HostFeature`). nil on older hosts.
    public var features: [String]?

    public init(hostName: String, volume: Double? = nil, isMuted: Bool? = nil, nowPlaying: NowPlaying? = nil,
                frontmostBundleID: String? = nil, permissions: HostPermissions, playerHint: String? = nil,
                features: [String]? = nil) {
        self.playerHint = playerHint
        self.features = features
        self.hostName = hostName
        self.volume = volume
        self.isMuted = isMuted
        self.nowPlaying = nowPlaying
        self.frontmostBundleID = frontmostBundleID
        self.permissions = permissions
    }
}

extension HostState {
    public func supports(_ feature: String) -> Bool { features?.contains(feature) ?? false }
}

/// An app the iPhone may launch (allowlisted) or switch to (running).
public struct AppInfo: Codable, Equatable, Sendable, Identifiable, Hashable {
    public var bundleID: String
    public var name: String
    public var isRunning: Bool
    /// The host lets the phone launch this app (it is on the user's allowlist).
    public var canLaunch: Bool
    /// Small PNG icon.
    public var icon: Data?

    public var id: String { bundleID }

    public init(bundleID: String, name: String, isRunning: Bool, canLaunch: Bool, icon: Data? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.isRunning = isRunning
        self.canLaunch = canLaunch
        self.icon = icon
    }
}

public struct Artwork: Codable, Equatable, Sendable {
    public var id: String
    /// JPEG data, already downscaled by the host.
    public var jpeg: Data

    public init(id: String, jpeg: Data) {
        self.id = id
        self.jpeg = jpeg
    }
}
