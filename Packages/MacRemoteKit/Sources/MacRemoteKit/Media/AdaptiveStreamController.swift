import Foundation

/// Decides resolution, frame rate and bitrate for a Window stream, and gates frames for backpressure.
///
/// Pure logic with an injected clock, so it's unit-tested without a network. The host feeds it what happened
/// (frames sent, acks from the phone, frames skipped, the phone's zoom) and calls `evaluate` about once a second.
///
/// - **Network adaptation (AIMD):** a bitrate *ceiling* drops by 25% when delay rises or frames back up, and climbs
///   by 15% after two calm seconds in a row. Resolution steps down a ladder only after sustained congestion
///   and back up only after sustained calm, with a cool-down, so quality doesn't oscillate.
/// - **Zoom-aware readability:** when the phone is zoomed in (`detail` mode) the stream switches to the display's
///   native pixels at a lower frame rate and more bits per pixel, so small text is actually present in the
///   source rather than upscaled. The overview only needs about as many pixels as the phone's viewer has.
/// - **Backpressure:** `canSendFrame` caps frames and bytes in flight (sent but not yet decoded on the phone), so a
///   slow network makes the Mac skip capture frames instead of queueing stale ones.
public struct AdaptiveStreamController: Sendable {
    public enum Mode: String, Sendable {
        /// Whole screen visible: efficient, smooth.
        case overview
        /// Zoomed in: maximum spatial detail for reading text.
        case detail
    }

    public struct Target: Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var framesPerSecond: Int
        public var bitrate: Int
        public var mode: Mode
    }

    public struct Limits: Equatable, Sendable {
        /// Native pixel size of the captured display.
        public var displayPixelWidth: Int
        public var displayPixelHeight: Int
        /// Largest frame the phone's decoder accepts.
        public var maxLongEdge: Int
        public var maxShortEdge: Int

        public init(displayPixelWidth: Int, displayPixelHeight: Int, maxLongEdge: Int, maxShortEdge: Int) {
            self.displayPixelWidth = displayPixelWidth
            self.displayPixelHeight = displayPixelHeight
            self.maxLongEdge = maxLongEdge
            self.maxShortEdge = maxShortEdge
        }
    }

    // Tunables.
    public static let minBitrate = 400_000
    public static let maxBitrate = 40_000_000
    static let resolutionLadder: [Double] = [1.0, 0.8, 0.64, 0.5, 0.4]
    static let detailZoom = 1.6
    static let detailExitZoom = 1.4
    static let overviewSteps: [Double] = [1280, 1600, 1920]
    static let maxFramesInFlight = 4
    /// Hardware H.264 encoders handle up to 4096 px on the long edge.
    static let encoderMaxLongEdge = 4096

    public private(set) var limits: Limits
    public private(set) var mode = Mode.overview
    private var viewerLongEdge = 1200
    private(set) var ladderIndex = 0
    private(set) var ceiling: Int
    private var calmIntervals = 0
    private var congestedIntervals = 0
    private var lastResolutionChange: TimeInterval = -.infinity
    private var lastEvaluation: TimeInterval?

    // Window measurements (reset each evaluation).
    private var inFlight: [UInt32: (bytes: Int, sentAt: TimeInterval)] = [:]
    private var windowAckedBytes = 0
    private var windowLatencies: [Double] = []
    private var windowSentFrames = 0
    private var windowSkippedFrames = 0
    private var recentMinimumLatency: [(time: TimeInterval, value: Double)] = []

    public private(set) var lastLatencyMilliseconds: Double = 0
    public private(set) var estimatedBandwidth = 0
    public private(set) var totalSkippedFrames = 0

    public init(limits: Limits, now: TimeInterval) {
        self.limits = limits
        ceiling = 8_000_000
        lastEvaluation = now
    }

    // MARK: Inputs

    /// Replaces the display/decoder limits (display switched or resolution changed). Resets resolution adaptation.
    public mutating func update(limits: Limits) {
        self.limits = limits
        ladderIndex = 0
        inFlight.removeAll()
    }

    public mutating func setViewport(zoom: Double, viewerLongEdgePixels: Int) {
        viewerLongEdge = max(320, min(viewerLongEdgePixels, 8192))
        // Hysteresis: enter detail at 1.6×, leave it below 1.4×, so a pinch held near the threshold doesn't flip
        // the resolution (and restart the encoder) back and forth.
        mode = mode == .detail ? (zoom >= Self.detailExitZoom ? .detail : .overview) : (zoom >= Self.detailZoom ? .detail : .overview)
    }

    /// Backpressure gate: should the next captured frame be encoded and sent?
    /// `socketBacklog` is the number of bytes the local network stack hasn't sent yet.
    public func canSendFrame(socketBacklog: Int) -> Bool {
        let inFlightBytes = inFlight.values.reduce(0) { $0 + $1.bytes }
        // Allow about half a second of data at the current rate (at least 512 KB, so a keyframe always fits).
        let byteWindow = max(512 * 1024, ceiling / 16)
        return inFlight.count < Self.maxFramesInFlight && inFlightBytes < byteWindow && socketBacklog < byteWindow
    }

    public mutating func recordSent(sequence: UInt32, bytes: Int, now: TimeInterval) {
        inFlight[sequence] = (bytes, now)
        windowSentFrames += 1
    }

    public mutating func recordSkipped() {
        windowSkippedFrames += 1
        totalSkippedFrames += 1
    }

    /// The phone decoded `sequence`; `latencyMilliseconds` is capture → decoded, measured on the Mac's clock.
    public mutating func recordAck(sequence: UInt32, latencyMilliseconds: Double, now: TimeInterval) {
        if let sent = inFlight.removeValue(forKey: sequence) { windowAckedBytes += sent.bytes }
        // Anything older than this frame that's still unacked will never be acked (dropped on the phone).
        for (key, value) in inFlight where now - value.sentAt > 2 { inFlight[key] = nil }
        guard latencyMilliseconds.isFinite, latencyMilliseconds >= 0 else { return }
        windowLatencies.append(latencyMilliseconds)
        lastLatencyMilliseconds = latencyMilliseconds
    }

    /// Forget in-flight frames (new encoder, display switch); they belong to an old stream.
    public mutating func resetInFlight() {
        inFlight.removeAll()
    }

    // MARK: Decisions

    /// The configuration the stream should use right now.
    public func target() -> Target {
        let (width, height) = dimensions(ladderIndex: ladderIndex)
        let fps = framesPerSecond(width: width, height: height)
        let desired = desiredBitrate(width: width, height: height, fps: fps)
        return Target(width: width, height: height, framesPerSecond: fps, bitrate: min(desired, ceiling), mode: mode)
    }

    /// Updates the network estimate. Call about once a second. Returns the new target.
    @discardableResult
    public mutating func evaluate(now: TimeInterval) -> Target {
        let elapsed = max(0.25, now - (lastEvaluation ?? now - 1))
        lastEvaluation = now
        // Frames the phone never acked (dropped while waiting for a keyframe) must not block sending forever.
        inFlight = inFlight.filter { now - $0.value.sentAt <= 1.5 }
        defer {
            windowAckedBytes = 0
            windowLatencies.removeAll(keepingCapacity: true)
            windowSentFrames = 0
            windowSkippedFrames = 0
        }

        let goodput = Int(Double(windowAckedBytes * 8) / elapsed)
        estimatedBandwidth = goodput
        let median = windowLatencies.sorted().dropFirst(windowLatencies.count / 2).first

        if let median {
            recentMinimumLatency.append((now, median))
            recentMinimumLatency.removeAll { now - $0.time > 10 }
        }
        let baseline = recentMinimumLatency.map(\.value).min() ?? median ?? 0
        let captured = windowSentFrames + windowSkippedFrames
        let skipRatio = captured == 0 ? 0 : Double(windowSkippedFrames) / Double(captured)
        let delayed = median.map { $0 > baseline + 150 && $0 > 200 } ?? false
        let congested = delayed || skipRatio > 0.25

        if congested {
            congestedIntervals += 1
            calmIntervals = 0
            let reference = goodput > 0 ? min(ceiling, goodput) : ceiling
            ceiling = max(Self.minBitrate, Int(Double(reference) * 0.75))
        } else if windowSentFrames > 0 || captured == 0 {
            calmIntervals += 1
            congestedIntervals = 0
            if calmIntervals >= 2 {
                ceiling = min(Self.maxBitrate, Int(Double(ceiling) * 1.15) + 100_000)
            }
        }

        // Resolution: only after sustained pressure or calm, and never more often than every 5 s.
        if now - lastResolutionChange >= 5 {
            let current = target()
            let (w, h) = dimensions(ladderIndex: ladderIndex)
            let wanted = desiredBitrate(width: w, height: h, fps: current.framesPerSecond)
            if congestedIntervals >= 3, ceiling < wanted * 6 / 10, ladderIndex < Self.resolutionLadder.count - 1 {
                ladderIndex += 1
                lastResolutionChange = now
                congestedIntervals = 0
            } else if calmIntervals >= 6, ladderIndex > 0 {
                let (uw, uh) = dimensions(ladderIndex: ladderIndex - 1)
                let upWanted = desiredBitrate(width: uw, height: uh, fps: framesPerSecond(width: uw, height: uh))
                if ceiling >= upWanted * 9 / 10 {
                    ladderIndex -= 1
                    lastResolutionChange = now
                    calmIntervals = 0
                }
            }
        }
        return target()
    }

    /// Mode switches (zoom) take effect immediately but respect a short cool-down, so pinching doesn't thrash.
    public mutating func canChangeResolution(now: TimeInterval) -> Bool {
        guard now - lastResolutionChange >= 1.5 else { return false }
        lastResolutionChange = now
        return true
    }

    // MARK: Sizing

    func dimensions(ladderIndex: Int) -> (Int, Int) {
        let displayLong = max(limits.displayPixelWidth, limits.displayPixelHeight)
        let displayShort = min(limits.displayPixelWidth, limits.displayPixelHeight)
        guard displayLong > 0, displayShort > 0 else { return (1280, 720) }

        // Overview: about as many pixels as the phone shows (with headroom), snapped to fixed steps so small
        // viewer-size changes (chrome showing/hiding, rotation within a step) don't restart the encoder.
        // Detail: the display's native pixels, so the source really contains the small text.
        let modeLong: Double = switch mode {
        case .overview:
            min(Double(displayLong), Self.overviewSteps.first { $0 >= Double(viewerLongEdge) * 1.25 } ?? Self.overviewSteps.last!)
        case .detail: Double(displayLong)
        }
        var scale = modeLong / Double(displayLong) * Self.resolutionLadder[ladderIndex]
        // Respect the phone's decoder and the hardware encoder.
        scale = min(scale, Double(min(limits.maxLongEdge, Self.encoderMaxLongEdge)) / Double(displayLong))
        scale = min(scale, Double(limits.maxShortEdge) / Double(displayShort))
        scale = min(scale, 1)

        func even(_ value: Double) -> Int { max(16, Int(value) & ~1) }
        return (even(Double(limits.displayPixelWidth) * scale), even(Double(limits.displayPixelHeight) * scale))
    }

    func framesPerSecond(width: Int, height: Int) -> Int {
        // Detail mode trades motion for sharpness; low ceilings trade motion for a usable image.
        let base = mode == .detail ? 20 : 30
        if ceiling < 800_000 { return min(base, 10) }
        if ceiling < 2_000_000 { return min(base, 15) }
        return base
    }

    func desiredBitrate(width: Int, height: Int, fps: Int) -> Int {
        // Screen content compresses well; detail mode spends more bits per pixel for crisp text.
        let bitsPerPixel = mode == .detail ? 0.12 : 0.07
        let raw = Double(width * height * fps) * bitsPerPixel
        return min(Self.maxBitrate, max(Self.minBitrate, Int(raw)))
    }
}
