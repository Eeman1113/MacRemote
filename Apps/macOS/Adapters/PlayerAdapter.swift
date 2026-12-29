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
    enum Kind: Sendable { case music, spotify, safari, chrome }

    let kind: Kind
    let bundleID: String
    let appName: String

    static let music = ScriptablePlayerAdapter(kind: .music, bundleID: "com.apple.Music", appName: "Music")
    static let spotify = ScriptablePlayerAdapter(kind: .spotify, bundleID: "com.spotify.client", appName: "Spotify")
    static let safari = ScriptablePlayerAdapter(kind: .safari, bundleID: "com.apple.Safari", appName: "Safari")
    static let chrome = ScriptablePlayerAdapter(kind: .chrome, bundleID: "com.google.Chrome", appName: "Chrome")

    /// Adapters for players installed on this Mac. A script referencing a missing app wouldn't compile.
    static func installed() -> [ScriptablePlayerAdapter] {
        [music, spotify, safari, chrome].filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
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
        if isBrowser {
            return try await browserSnapshot()
        }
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
        case .safari, .chrome:
            "return {\"none\"}"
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
            return await Self.download(url)
        case .safari, .chrome:
            // `artworkURL(_:videoID:)` already limited this to YouTube's image hosts.
            guard let url = snapshot.artworkURL, url.scheme == "https" else { return nil }
            return await Self.download(url)
        }
    }

    private static let imageSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    /// Image bytes, or nil unless the server answered 200 with an image.
    private static func download(_ url: URL) async -> Data? {
        guard let (data, response) = try? await imageSession.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              (http.mimeType ?? "").hasPrefix("image/"), data.count > 16 else { return nil }
        return data
    }

    func playPause() async throws {
        if isBrowser {
            _ = try await runInYouTubeTab("const v = document.querySelector('video'); if (v) { v.paused ? v.play() : v.pause(); }")
        } else {
            _ = try await ScriptRunner.shared.run(guarded("playpause", otherwise: ""))
        }
    }

    func next() async throws {
        if isBrowser {
            _ = try await runInYouTubeTab("document.querySelector('.ytp-next-button, .next-button')?.click();")
        } else {
            _ = try await ScriptRunner.shared.run(guarded("next track", otherwise: ""))
        }
    }

    func previous() async throws {
        if isBrowser {
            // Like a media player: restart the video unless it just started, then go back.
            _ = try await runInYouTubeTab("""
            const v = document.querySelector('video');
            if (v && v.currentTime > 3) { v.currentTime = 0; } else { history.back(); }
            """)
        } else {
            _ = try await ScriptRunner.shared.run(guarded("previous track", otherwise: ""))
        }
    }

    func seek(to position: Double) async throws {
        // AppleScript and JavaScript both use "." as the decimal separator; String(format:) is locale-independent.
        let value = String(format: "%.2f", position)
        if isBrowser {
            _ = try await runInYouTubeTab("const v = document.querySelector('video'); if (v) v.currentTime = \(value);")
        } else {
            _ = try await ScriptRunner.shared.run(guarded("set player position to \(value)", otherwise: ""))
        }
    }

    // MARK: Browsers (YouTube and YouTube Music)

    private var isBrowser: Bool { kind == .safari || kind == .chrome }

    /// Reads one YouTube tab. Prefers the Media Session metadata YouTube publishes for the lock screen.
    private static let readTabJavaScript = """
    (() => {
      const video = document.querySelector('video');
      if (!video) return '';
      const meta = navigator.mediaSession && navigator.mediaSession.metadata;
      const art = meta && meta.artwork && meta.artwork.length ? meta.artwork[meta.artwork.length - 1].src : null;
      const id = new URLSearchParams(location.search).get('v') || location.pathname.split('/').filter(Boolean).pop() || '';
      const title = (meta && meta.title) || document.querySelector('meta[name=title]')?.content || document.title.replace(/ - YouTube( Music)?$/, '');
      const artist = (meta && meta.artist) || document.querySelector('#owner #channel-name a')?.textContent?.trim() || null;
      return JSON.stringify({
        id, title, artist, art,
        music: location.hostname === 'music.youtube.com',
        isPlaying: !video.paused && !video.ended,
        position: Number.isFinite(video.currentTime) ? video.currentTime : 0,
        duration: Number.isFinite(video.duration) && video.duration > 0 ? video.duration : null
      });
    })()
    """

    /// Whether a tab URL is a YouTube player page.
    private static let youTubeCondition =
        #"(u starts with "https://www.youtube.com/watch" or u starts with "https://www.youtube.com/shorts/" or u starts with "https://m.youtube.com/watch" or u starts with "https://music.youtube.com/")"#

    private func browserSnapshot() async throws -> PlayerSnapshot? {
        // Read every YouTube tab, so a video in a background tab or window still shows up.
        let script = forEachYouTubeTab("set end of out to (\(javascript(Self.readTabJavaScript, in: "t")))")
        let result = try await ScriptRunner.shared.run(script)
        var tabs: [[String: Any]] = []
        if result.numberOfItems > 0 {
            for index in 1...result.numberOfItems {
                guard let json = result.atIndex(index)?.stringValue?.data(using: .utf8),
                      let fields = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                      let title = fields["title"] as? String, !title.isEmpty else { continue }
                tabs.append(fields)
            }
        }
        // The playing tab wins; otherwise the first one (front window first).
        guard let fields = tabs.first(where: { $0["isPlaying"] as? Bool == true }) ?? tabs.first else { return nil }

        let title = fields["title"] as! String
        let videoID = (fields["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? title
        return PlayerSnapshot(trackID: videoID, title: title, artist: fields["artist"] as? String,
                              album: (fields["music"] as? Bool == true) ? "YouTube Music" : "YouTube",
                              isPlaying: fields["isPlaying"] as? Bool ?? false,
                              position: (fields["position"] as? NSNumber)?.doubleValue,
                              duration: (fields["duration"] as? NSNumber)?.doubleValue,
                              artworkURL: Self.artworkURL(fields["art"] as? String, videoID: videoID))
    }

    /// Only fetch artwork from YouTube's own image hosts.
    private static func artworkURL(_ string: String?, videoID: String) -> URL? {
        if let string, let url = URL(string: string), url.scheme == "https", let host = url.host,
           ["ytimg.com", "googleusercontent.com", "ggpht.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return url
        }
        guard !videoID.isEmpty, videoID.count <= 64,
              videoID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
    }

    /// Runs `action` in the YouTube tab that is playing, or the first YouTube tab if none is.
    private func runInYouTubeTab(_ action: String) async throws -> NSAppleEventDescriptor {
        let isPlaying = "(() => { const v = document.querySelector('video'); return v && !v.paused ? '1' : '0'; })()"
        let body = """
        set target to missing value
        set found to false
        repeat with w in windows
            if found then exit repeat
            repeat with t in tabs of w
                set u to URL of t
                if \(Self.youTubeCondition) then
                    if target is missing value then set target to t
                    if (\(javascript(isPlaying, in: "t"))) is "1" then
                        set target to t
                        set found to true
                        exit repeat
                    end if
                end if
            end repeat
        end repeat
        if target is not missing value then \(javascript("(() => { \(action) })()", in: "target"))
        return ""
        """
        return try await ScriptRunner.shared.run(guarded(body, otherwise: "return \"\""))
    }

    private func forEachYouTubeTab(_ statement: String) -> String {
        guarded("""
        set out to {}
        repeat with w in windows
            repeat with t in tabs of w
                set u to URL of t
                if \(Self.youTubeCondition) then
                    \(statement)
                end if
            end repeat
        end repeat
        return out
        """, otherwise: "return {}")
    }

    /// The browser-specific AppleScript expression that evaluates `source` in `tab`.
    private func javascript(_ source: String, in tab: String) -> String {
        let literal = "\"" + source
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ") + "\""
        return kind == .safari ? "do JavaScript \(literal) in \(tab)" : "execute \(tab) javascript \(literal)"
    }
}
