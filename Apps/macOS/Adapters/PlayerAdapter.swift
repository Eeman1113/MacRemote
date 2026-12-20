import AppKit
import Foundation

/// What a scriptable player reports about its current track.
nonisolated struct PlayerSnapshot: Equatable, Sendable {
    var trackID: String
    var title: String
    var artist: String?
    var album: String?
    var isPlaying: Bool
    var position: Double?
    var duration: Double?
    var artworkURL: URL?
}

/// Metadata, seeking and fallback transport control for one player app via its AppleScript dictionary.
///
/// Scripts are guarded with `if application id … is running` so polling never launches the app.
nonisolated struct ScriptablePlayerAdapter: Sendable {
    enum Kind: Sendable { case music, spotify }

    let kind: Kind
    let bundleID: String
    let appName: String

    static let music = ScriptablePlayerAdapter(kind: .music, bundleID: "com.apple.Music", appName: "Music")
    static let spotify = ScriptablePlayerAdapter(kind: .spotify, bundleID: "com.spotify.client", appName: "Spotify")

    /// Adapters for players installed on this Mac. A script referencing a missing app wouldn't compile.
    static func installed() -> [ScriptablePlayerAdapter] {
        [music, spotify].filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func guarded(_ body: String, otherwise: String = "return {\"none\"}") -> String {
        """
        if application id "\(bundleID)" is running then
            tell application id "\(bundleID)"
                \(body)
            end tell
        end if
        \(otherwise)
        """
    }

    func snapshot() async throws -> PlayerSnapshot? {
        let body = switch kind {
        case .music:
            """
            set s to player state as string
            if s is "stopped" then return {"stopped"}
            try
                set t to current track
                return {s, name of t, artist of t, album of t, (player position * 1000) as integer, (duration of t * 1000) as integer, persistent ID of t, ""}
            on error
                return {"stopped"}
            end try
            """
        case .spotify:
            """
            set s to player state as string
            if s is "stopped" then return {"stopped"}
            try
                set t to current track
                return {s, name of t, artist of t, album of t, (player position * 1000) as integer, duration of t, id of t, artwork url of t}
            on error
                return {"stopped"}
            end try
            """
        }
        let result = try await ScriptRunner.shared.run(guarded(body))
        guard result.numberOfItems >= 8, let state = result.atIndex(1)?.stringValue else { return nil }
        func text(_ i: Int) -> String? { result.atIndex(i)?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        func seconds(_ i: Int) -> Double? {
            guard let ms = result.atIndex(i)?.int32Value, ms > 0 else { return nil }
            return Double(ms) / 1000
        }
        return PlayerSnapshot(trackID: text(7) ?? text(2) ?? "unknown", title: text(2) ?? "Unknown Track", artist: text(3), album: text(4),
                              isPlaying: state == "playing", position: seconds(5) ?? 0, duration: seconds(6),
                              artworkURL: text(8).flatMap(URL.init(string:)))
    }

    /// Raw image bytes for the current track's artwork.
    func artworkData(for snapshot: PlayerSnapshot) async -> Data? {
        switch kind {
        case .music:
            let script = guarded("""
            try
                return raw data of artwork 1 of current track
            end try
            """, otherwise: "return missing value")
            let data = try? await ScriptRunner.shared.run(script).data
            return (data?.count ?? 0) > 16 ? data : nil
        case .spotify:
            guard let url = snapshot.artworkURL, url.scheme == "https" else { return nil }
            return try? await URLSession.shared.data(from: url).0
        }
    }

    func playPause() async throws { _ = try await ScriptRunner.shared.run(guarded("playpause", otherwise: "")) }
    func next() async throws { _ = try await ScriptRunner.shared.run(guarded("next track", otherwise: "")) }
    func previous() async throws { _ = try await ScriptRunner.shared.run(guarded("previous track", otherwise: "")) }

    func seek(to position: Double) async throws {
        // AppleScript source always uses "." as the decimal separator; String(format:) is locale-independent.
        _ = try await ScriptRunner.shared.run(guarded("set player position to \(String(format: "%.2f", position))", otherwise: ""))
    }
}
