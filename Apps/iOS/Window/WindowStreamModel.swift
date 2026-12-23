import CoreVideo
import MacRemoteKit
import os
import UIKit

/// Receives decoded frames. Implemented by the viewer's UIKit layer view.
@MainActor
protocol WindowFrameSink: AnyObject {
    func display(_ pixelBuffer: CVPixelBuffer)
}

/// Window on the phone: stream lifecycle, decoding and viewer state.
///
/// Owned by `RemoteClient`, so the viewer shares the one authenticated session with Trackpad, Keyboard and
/// Controls. Decoding runs on a background queue; only finished images touch the main thread.
@MainActor
@Observable
final class WindowStreamModel {
    enum Phase: Equatable {
        /// Viewer not open, or the user paused.
        case idle
        case starting
        case streaming
        /// The Mac paused the stream (asleep, display change); it resumes on its own.
        case paused(String)
        case failed(WindowError)
    }

    private(set) var phase = Phase.idle
    private(set) var displays: [WindowDisplay] = []
    private(set) var info: WindowStreamInfo?
    private(set) var hostStats: WindowStreamStats?
    private(set) var decodeFPS: Double = 0
    private(set) var droppedFrames = 0
    private(set) var hasFrame = false
    /// The user tapped pause (or the Mac stopped sharing); the last frame stays on screen.
    private(set) var isPausedByUser = false
    /// Sharing was stopped from the Mac's menu bar.
    private(set) var stoppedOnMac = false

    /// One second of real stream measurements, for the sparklines.
    struct StatsSample: Equatable {
        var captureFPS: Double
        var encodeFPS: Double
        var decodeFPS: Double
        /// Encoder target, bits per second.
        var bitrate: Double
        /// What the phone actually received and decoded (acked), bits per second.
        var delivered: Double
        var latencyMilliseconds: Double
    }

    /// The last `historyLength` seconds of measurements, oldest first (one sample per stats message from the Mac).
    private(set) var history: [StatsSample] = []
    static let historyLength = 30

    /// The display currently shown (or about to be).
    var currentDisplay: WindowDisplay? { info?.display }

    /// The viewer currently showing frames. Attaching shows the latest frame immediately, so a viewer that
    /// appears while the Mac screen is static isn't blank.
    @ObservationIgnored weak var sink: WindowFrameSink? {
        didSet { if let sink, sink !== oldValue, let lastImage { sink.display(lastImage) } }
    }
    @ObservationIgnored private var lastImage: CVPixelBuffer?
    @ObservationIgnored var send: ((WindowClientMessage) -> Void)?
    @ObservationIgnored var canSend: (() -> Bool)?

    /// Screens currently showing the stream (the Window tab, the Trackpad tab's preview).
    @ObservationIgnored private var visibleViewers: Set<String> = []
    private var isViewerVisible: Bool { !visibleViewers.isEmpty }
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    @ObservationIgnored private var selectedDisplayID: UInt32?
    @ObservationIgnored private var reassembler = WindowVideoReassembler()
    @ObservationIgnored private let decodeQueue = DispatchQueue(label: "com.eeman1113.macremote.window.decode", qos: .userInteractive)
    @ObservationIgnored private let decoder = WindowVideoDecoder()
    @ObservationIgnored private var decodedThisSecond = 0
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var lastViewport: WindowViewport?
    @ObservationIgnored private var viewportTask: Task<Void, Never>?
    @ObservationIgnored private var thermalObserver: NSObjectProtocol?
    private static let log = Logger(subsystem: "com.eeman1113.macremote", category: "Window")

    init() {
        decoder.onImage = { [weak self] image in
            DispatchQueue.main.async { self?.decoded(image) }
        }
        decoder.onNeedsKeyframe = { [weak self] streamID in
            DispatchQueue.main.async { self?.send?(.requestKeyframe(streamID: streamID)) }
        }
        thermalObserver = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.thermalStateChanged() }
        }
    }

    // MARK: Viewer lifecycle

    /// A screen showing the stream became visible or hidden. Streams while any is visible, with a short grace
    /// period so a quick tab switch doesn't restart the stream.
    func setViewerVisible(_ visible: Bool, viewer: String) {
        if visible { visibleViewers.insert(viewer) } else { visibleViewers.remove(viewer) }
        stopTask?.cancel()
        if isViewerVisible {
            if !isPausedByUser { startIfPossible() }
        } else {
            stopTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self, !self.isViewerVisible else { return }
                self.stopStreaming()
            }
        }
    }

    func togglePause() {
        stoppedOnMac = false
        isPausedByUser.toggle()
        if isPausedByUser { stopStreaming() } else { startIfPossible() }
    }

    func select(_ display: WindowDisplay) {
        selectedDisplayID = display.id
        switch phase {
        case .streaming, .starting, .paused:
            send?(.selectDisplay(display.id))
            phase = .starting
        case .idle, .failed:
            // Nothing is running on the Mac; start fresh on the chosen display.
            phase = .idle
            startIfPossible()
        }
    }

    func retry() {
        if case .failed = phase { phase = .idle }
        startIfPossible()
    }

    /// The session (re)authenticated: resume if the viewer is open.
    func connectionEstablished() {
        if isViewerVisible, !isPausedByUser { startIfPossible() }
    }

    /// Connected to a different Mac than last time: forget everything about the previous Mac's screen, so its
    /// last frame, displays and stats never show while talking to another one.
    func hostChanged() {
        stopTask?.cancel()
        statsTask?.cancel()
        resetDecoding()
        phase = .idle
        displays = []
        info = nil
        hostStats = nil
        history.removeAll()
        lastImage = nil
        hasFrame = false
        decodeFPS = 0
        droppedFrames = 0
        selectedDisplayID = nil
        isPausedByUser = false
        stoppedOnMac = false
    }

    /// The session dropped. Keep the last frame visible; the client reconnects on its own.
    func connectionLost() {
        if phase != .idle, !isFailed { phase = .idle }
        resetDecoding()
        statsTask?.cancel()
    }

    private var isFailed: Bool {
        if case .failed = phase { true } else { false }
    }

    private func startIfPossible() {
        guard canSend?() == true else { return }
        switch phase {
        case .starting, .streaming: return
        default: break
        }
        resetDecoding()
        phase = .starting
        history.removeAll()
        #if DEBUG
        // Screenshot hook (Debug only): launch with `-WindowDisplay <CGDirectDisplayID>` to stream that display.
        if selectedDisplayID == nil, let id = UInt32(exactly: UserDefaults.standard.integer(forKey: "WindowDisplay")), id > 0 {
            selectedDisplayID = id
        }
        #endif
        let limits = Self.decoderLimits()
        send?(.start(WindowStartRequest(displayID: selectedDisplayID, maxLongEdge: limits.long, maxShortEdge: limits.short)))
        if let lastViewport { send?(.viewport(lastViewport)) }
        startStats()
    }

    private func stopStreaming() {
        if canSend?() == true, phase != .idle { send?(.stop) }
        phase = .idle
        statsTask?.cancel()
        resetDecoding()
    }

    private func resetDecoding() {
        reassembler.reset()
        decodeQueue.async { [decoder] in decoder.reset() }
    }

    /// iPhones decode 4K H.264 in hardware; under thermal pressure ask for less.
    private static func decoderLimits() -> (long: Int, short: Int) {
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: (1920, 1080)
        default: (4096, 2304)
        }
    }

    private func thermalStateChanged() {
        guard phase == .streaming else { return }
        Self.log.info("Thermal state \(ProcessInfo.processInfo.thermalState.rawValue); renegotiating stream limits")
        let limits = Self.decoderLimits()
        send?(.start(WindowStartRequest(displayID: currentDisplay?.id, maxLongEdge: limits.long, maxShortEdge: limits.short)))
    }

    // MARK: Viewport (zoom-aware quality)

    /// Called as the user zooms. Sent at most every 300 ms.
    func updateViewport(zoom: Double, viewerLongEdgePixels: Int) {
        let viewport = WindowViewport(zoom: (zoom * 100).rounded() / 100, viewerLongEdgePixels: viewerLongEdgePixels)
        guard viewport != lastViewport else { return }
        lastViewport = viewport
        viewportTask?.cancel()
        viewportTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.phase == .streaming || self.phase == .starting else { return }
            self.send?(.viewport(viewport))
        }
    }

    // MARK: Incoming

    func handle(_ event: WindowHostEvent) {
        switch event {
        case .displays(let displays):
            self.displays = displays
        case .configured(let info):
            self.info = info
            if phase != .idle { phase = .streaming }
        case .stats(let stats):
            hostStats = stats
            history.append(StatsSample(captureFPS: stats.captureFPS, encodeFPS: stats.encodeFPS, decodeFPS: decodeFPS,
                                       bitrate: Double(stats.bitrate), delivered: Double(stats.estimatedBandwidth),
                                       latencyMilliseconds: stats.latencyMilliseconds))
            if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
        case .paused(let reason):
            if phase != .idle { phase = .paused(reason) }
        case .stopped(.hostQuit):
            phase = .paused("MacRemote Host quit on the Mac.")
        case .stopped(.stoppedOnMac):
            // The Mac user stopped it: stay stopped until someone resumes on the phone.
            isPausedByUser = true
            stoppedOnMac = true
            phase = .idle
        case .stopped(.requested) where phase == .starting:
            // The echo of an earlier stop arriving after a new start; the new stream is on its way.
            break
        case .stopped:
            phase = .idle
        case .error(let error):
            Self.log.error("Window error: \(error.message, privacy: .public)")
            phase = .failed(error)
        }
    }

    /// One encrypted binary payload from the session.
    func receive(packet: Data) {
        guard phase == .streaming || phase == .starting else { return }
        do {
            guard let frame = try reassembler.append(packet) else { return }
            decodeQueue.async { [decoder] in decoder.decode(frame) }
        } catch {
            Self.log.error("Bad video packet: \(String(describing: error), privacy: .public)")
            reassembler.reset()
            if let id = info?.streamID { send?(.requestKeyframe(streamID: id)) }
        }
    }

    private func decoded(_ image: WindowVideoDecoder.DecodedImage) {
        guard phase == .streaming || phase == .starting else { return }
        // Every decoded frame is acknowledged: it drives backpressure and bitrate on the Mac.
        send?(.ack(WindowFrameAck(streamID: image.frame.streamID, sequence: image.frame.sequence,
                                  captureTime: image.frame.captureTime, decodeMilliseconds: image.decodeMilliseconds)))
        lastImage = image.pixelBuffer
        sink?.display(image.pixelBuffer)
        decodedThisSecond += 1
        if !hasFrame { hasFrame = true }
    }

    private func startStats() {
        statsTask?.cancel()
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.decodeFPS = Double(self.decodedThisSecond)
                self.decodedThisSecond = 0
                let abandoned = self.reassembler.abandonedFrames
                // The decoder's counters belong to the decode queue.
                self.decodeQueue.async { [decoder = self.decoder] in
                    let dropped = decoder.droppedFrames + abandoned
                    DispatchQueue.main.async { if self.droppedFrames != dropped { self.droppedFrames = dropped } }
                }
            }
        }
    }

    // MARK: Presentation helpers

    /// "HD 30 fps"-style summary for the quality badge.
    /// "Sharp 30 fps"-style summary for the quality badge, judged against what the phone is showing rather
    /// than fixed tiers (re-evaluated with every stats update):
    /// - Native: the stream carries the display's full resolution.
    /// - Sharp: at least as many pixels as the phone's viewer is putting on screen right now.
    /// - Reduced: the network has pushed it below what the viewer could show.
    var qualityLabel: String? {
        guard let info, phase == .streaming else { return nil }
        let tier = Self.qualityTier(streamLongEdge: max(info.width, info.height),
                                    displayLongEdge: max(info.display.pixelWidth, info.display.pixelHeight),
                                    viewport: lastViewport)
        return "\(tier) \(info.framesPerSecond) fps"
    }

    static func qualityTier(streamLongEdge: Int, displayLongEdge: Int, viewport: WindowViewport?) -> String {
        if streamLongEdge >= displayLongEdge { return "Native" }
        // Pixels the viewer needs across the display's long edge at the current zoom (never more than the display has).
        let needed = Double(viewport?.viewerLongEdgePixels ?? 1200) * max(1, viewport?.zoom ?? 1)
        return Double(streamLongEdge) >= min(needed, Double(displayLongEdge)) * 0.95 ? "Sharp" : "Reduced"
    }

    enum QualityLevel { case good, fair, poor }

    var qualityLevel: QualityLevel {
        guard let stats = hostStats else { return .fair }
        if stats.latencyMilliseconds > 400 || decodeFPS < Double(stats.framesPerSecond) * 0.4 && stats.captureFPS > 5 { return .poor }
        if stats.latencyMilliseconds > 150 { return .fair }
        return .good
    }
}
