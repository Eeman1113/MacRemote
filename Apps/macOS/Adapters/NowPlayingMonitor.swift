import AppKit
import MacRemoteKit
import os

/// Polls the scriptable player adapters and picks the one to show on the phone.
@MainActor
@Observable
final class NowPlayingMonitor {
    private(set) var nowPlaying: NowPlaying?
    private(set) var artwork: Artwork?
    /// Players the user declined Automation access for (shown in the menu so they can fix it).
    private(set) var deniedPlayers: Set<String> = []
    /// Browsers that block AppleScript from reading pages, so YouTube can't be shown.
    private(set) var javaScriptBlockedBrowsers: Set<String> = []

    /// A hint for the phone explaining why a running player isn't showing.
    var hint: String? {
        if let browser = javaScriptBlockedBrowsers.sorted().first {
            let menu = browser == "Safari" ? "Develop › Developer Settings" : "View › Developer"
            return "To show YouTube from \(browser), turn on \(menu) › Allow JavaScript from Apple Events on your Mac."
        }
        if let player = deniedPlayers.sorted().first {
            return "Allow MacRemote Host to control \(player) in System Settings › Privacy & Security › Automation."
        }
        return nil
    }

    var onChange: (() -> Void)?

    private let adapters = ScriptablePlayerAdapter.installed()
    private var lastPlaying: [String: Date] = [:]
    private var snapshots: [String: PlayerSnapshot] = [:]
    private var activeBundleID: String?
    /// Track whose artwork lookup is finished (found, or definitely none), so it isn't re-fetched every poll.
    private var artworkAttemptID: String?
    /// Failed or cancelled downloads for the current track; retried a few times before giving up.
    private var artworkFailures: (id: String, count: Int, last: Date)?
    private static let artworkRetries = 4
    private var pollTask: Task<Void, Never>?
    private var isPolling = false
    private static let log = Logger(subsystem: "com.eeman1113.macremote.host", category: "NowPlaying")

    /// The adapter for whatever is shown as now playing, if any.
    var activeAdapter: ScriptablePlayerAdapter? {
        adapters.first { $0.bundleID == activeBundleID && $0.isRunning }
    }

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        // Stopping can cancel an artwork download mid-flight; look it up again on the next start.
        if artwork?.id != artworkAttemptID { artworkAttemptID = nil }
        artworkFailures = nil
    }

    /// Re-poll soon after a command so the phone sees the result quickly.
    func refreshSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            await self?.poll()
        }
    }

    func perform(_ action: @escaping @Sendable (ScriptablePlayerAdapter) async throws -> Void) throws(RemoteError) {
        guard let adapter = activeAdapter ?? adapters.first(where: \.isRunning) else {
            throw RemoteError(.unsupported, "No supported player is open.")
        }
        Task { [weak self] in
            do {
                try await action(adapter)
            } catch {
                Self.log.error("\(adapter.appName, privacy: .public) command failed: \(error.localizedDescription, privacy: .public)")
                if (error as? ScriptRunner.ScriptError)?.isPermissionDenied == true { self?.deniedPlayers.insert(adapter.appName) }
            }
            self?.refreshSoon()
        }
    }

    private func poll() async {
        guard !isPolling else { return }
        isPolling = true
        defer { isPolling = false }

        for adapter in adapters {
            guard adapter.isRunning else {
                snapshots[adapter.bundleID] = nil
                continue
            }
            do {
                snapshots[adapter.bundleID] = try await adapter.snapshot()
                deniedPlayers.remove(adapter.appName)
                javaScriptBlockedBrowsers.remove(adapter.appName)
                if snapshots[adapter.bundleID]?.isPlaying == true { lastPlaying[adapter.bundleID] = Date() }
            } catch {
                snapshots[adapter.bundleID] = nil
                let scriptError = error as? ScriptRunner.ScriptError
                if scriptError?.isPermissionDenied == true { deniedPlayers.insert(adapter.appName) }
                if scriptError?.isBrowserJavaScriptDisabled == true { javaScriptBlockedBrowsers.insert(adapter.appName) }
            }
        }

        // Prefer a playing player; otherwise the one that played most recently.
        let candidates = adapters.filter { snapshots[$0.bundleID] != nil }
        let chosen = candidates.first { snapshots[$0.bundleID]?.isPlaying == true }
            ?? candidates.max { (lastPlaying[$0.bundleID] ?? .distantPast) < (lastPlaying[$1.bundleID] ?? .distantPast) }
        activeBundleID = chosen?.bundleID

        guard let chosen, let snapshot = snapshots[chosen.bundleID] else {
            update(nowPlaying: nil)
            return
        }
        let artworkID = "\(chosen.bundleID):\(snapshot.trackID)"
        let next = NowPlaying(appName: chosen.appName, bundleID: chosen.bundleID, title: snapshot.title, artist: snapshot.artist,
                              album: snapshot.album, isPlaying: snapshot.isPlaying, position: snapshot.position,
                              duration: snapshot.duration, canSeek: snapshot.duration != nil,
                              artworkID: artwork?.id == artworkID ? artworkID : nil)
        update(nowPlaying: next)

        if artworkAttemptID != artworkID, shouldTryArtwork(artworkID) {
            if artwork?.id != artworkID { artwork = nil }
            if let data = await chosen.artworkData(for: snapshot), let jpeg = ImageResizer.jpeg(from: data, maxPixels: 600) {
                artwork = Artwork(id: artworkID, jpeg: jpeg)
                artworkAttemptID = artworkID
                artworkFailures = nil
            } else if Task.isCancelled {
                // Cancelled (the phone disconnected): not a real failure, try again next time.
                return
            } else {
                // A network hiccup or a track with no artwork: retry a few times, then stop asking.
                let count = (artworkFailures?.id == artworkID ? artworkFailures!.count : 0) + 1
                artworkFailures = (artworkID, count, Date())
                if count >= Self.artworkRetries { artworkAttemptID = artworkID }
                Self.log.info("No artwork yet for \(chosen.appName, privacy: .public) (try \(count))")
            }
            if var current = nowPlaying, current.bundleID == chosen.bundleID {
                current.artworkID = artwork?.id
                nowPlaying = current
                onChange?()
            }
        }
    }

    /// Retries a failed artwork download after a short pause instead of on every one-second poll.
    private func shouldTryArtwork(_ id: String) -> Bool {
        guard let failures = artworkFailures, failures.id == id else { return true }
        return Date().timeIntervalSince(failures.last) >= Double(failures.count) * 2
    }

    private func update(nowPlaying next: NowPlaying?) {
        let changed: Bool = switch (nowPlaying, next) {
        case (nil, nil): false
        case (let a?, let b?): !a.isEquivalent(to: b)
        default: true
        }
        nowPlaying = next
        if changed { onChange?() }
    }
}

enum ImageResizer {
    /// Downscales image data and re-encodes it as JPEG for the wire.
    static func jpeg(from data: Data, maxPixels: CGFloat, quality: CGFloat = 0.8) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        return encode(image, maxPixels: maxPixels) { $0.representation(using: .jpeg, properties: [.compressionFactor: quality]) }
    }

    static func png(from image: NSImage, maxPixels: CGFloat) -> Data? {
        encode(image, maxPixels: maxPixels) { $0.representation(using: .png, properties: [:]) }
    }

    private static func encode(_ image: NSImage, maxPixels: CGFloat, _ represent: (NSBitmapImageRep) -> Data?) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxPixels / max(size.width, size.height))
        let pixels = NSSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = pixels
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return represent(rep)
    }
}
