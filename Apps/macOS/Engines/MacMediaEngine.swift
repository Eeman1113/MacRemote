import MacRemoteKit

/// Transport control. Media keys reach whatever app macOS considers "now playing" (Music, Spotify, browsers,
/// VLC, …); when Accessibility isn't granted we fall back to the Music/Spotify AppleScript adapters.
@MainActor
final class MacMediaEngine: MediaEngine {
    private let monitor: NowPlayingMonitor

    init(monitor: NowPlayingMonitor) {
        self.monitor = monitor
    }

    func playPause() throws(RemoteError) {
        try send(.play) { try await $0.playPause() }
    }

    func next() throws(RemoteError) {
        try send(.next) { try await $0.next() }
    }

    func previous() throws(RemoteError) {
        try send(.previous) { try await $0.previous() }
    }

    func seek(to position: Double) throws(RemoteError) {
        guard monitor.activeAdapter != nil, monitor.nowPlaying?.canSeek == true else {
            throw RemoteError(.unsupported, "Seeking works with Music and Spotify.")
        }
        if let duration = monitor.nowPlaying?.duration, position > duration {
            throw RemoteError(.invalidCommand, "Position is past the end of the track.")
        }
        try monitor.perform { try await $0.seek(to: position) }
    }

    private func send(_ key: EventPoster.SystemKey, fallback: @escaping @Sendable (ScriptablePlayerAdapter) async throws -> Void) throws(RemoteError) {
        if EventPoster.hasAccess {
            try EventPoster.postSystemKey(key)
            monitor.refreshSoon()
        } else {
            do {
                try monitor.perform(fallback)
            } catch {
                throw RemoteError(.permissionDenied,
                                  "Allow MacRemote Host in System Settings › Privacy & Security › Accessibility to control any player.")
            }
        }
    }
}
