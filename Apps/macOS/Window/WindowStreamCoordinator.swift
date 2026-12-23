import AppKit
import CoreMedia
import MacRemoteKit
import os
import ScreenCaptureKit

/// Runs one phone's Window stream: capture → encode → encrypted session, with adaptive quality.
///
/// Owned by a `HostSession`. Nothing is captured until the phone sends `start`, and everything (capture,
/// encoder, timers) is released on `stop`, on disconnect and when the Mac sleeps.
@MainActor
final class WindowStreamCoordinator {
    enum State: Equatable {
        case idle
        case starting
        case streaming
        case paused(String)
    }

    private(set) var state = State.idle
    /// A phone asked for Window but Screen Recording isn't allowed (the menu shows how to fix it).
    private(set) var needsPermission = false
    /// Called whenever `state` changes, so the menu bar can show who is viewing the screen.
    var onStateChange: (() -> Void)?

    private let send: (WireMessage) -> Void
    private let sendBinary: (Data) -> Void
    private let socketBacklog: () -> Int

    private let capture = WindowCaptureManager()
    private var encoder: WindowVideoEncoder?
    private var controller: AdaptiveStreamController?
    private var display: WindowDisplay?
    private var request: WindowStartRequest?
    private var applied: AdaptiveStreamController.Target?
    private var streamID: UInt32 = 0
    private var lastReconfigure: TimeInterval = -.infinity
    private var forceKeyframe = true
    private var lastFrame: WindowCaptureManager.CapturedFrame?
    private var lastFrameAt: TimeInterval = 0
    /// Presentation time of the last frame handed to the encoder. Re-encodes (keyframe requests, refinement)
    /// reuse a captured frame, so each one is stamped just after this to keep timestamps strictly increasing.
    private var lastPresentationTime = CMTime.invalid
    private var refinements = 0
    private var tickTask: Task<Void, Never>?
    private var reconfiguring = false
    /// The phone's latest zoom, kept so it applies even if it arrives before the stream exists (#4).
    private var viewport: WindowViewport?
    /// Bumped by every start/stop, so a resize that was awaiting the capture can tell it's stale (#11).
    private var generation = 0
    /// Lifecycle operations (start, stop, switch, sleep, wake) run one at a time, in order.
    private var lifecycle: Task<Void, Never>?

    // Stats over the last second.
    private var capturedCount = 0
    private var encodedCount = 0

    private static let log = Logger(subsystem: "com.eeman1113.macremote.host", category: "WindowStream")

    init(send: @escaping (WireMessage) -> Void, sendBinary: @escaping (Data) -> Void, socketBacklog: @escaping () -> Int) {
        self.send = send
        self.sendBinary = sendBinary
        self.socketBacklog = socketBacklog
        capture.onStop = { [weak self] error in self?.captureStopped(error) }
    }

    var isActive: Bool { state != .idle }

    /// Monotonic host clock (time since boot) in seconds / microseconds. Read directly (no subtraction that
    /// could underflow) and echoed back by the phone in acks to measure latency.
    private static var now: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    private static var nowMicros: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000 }

    // MARK: Phone messages

    func handle(_ message: WindowClientMessage) {
        switch message {
        case .start(let request):
            guard request.protocolVersion == WindowProtocol.version else {
                send(.windowEvent(.error(WindowError(.unsupportedVersion, "Update MacRemote on your phone and Mac to use Window."))))
                return
            }
            // Each start carries its own request, so stop → start in quick succession can't lose it (#9).
            serially { await $0.start(request: request, displayID: request.displayID) }
        case .stop:
            serially { await $0.stop(reason: .requested) }
        case .selectDisplay(let id):
            serially { coordinator in
                guard var request = coordinator.request else { return }
                request.displayID = id
                await coordinator.start(request: request, displayID: id)
            }
        case .viewport(let viewport):
            guard viewport.zoom.isFinite, viewport.zoom > 0 else { return }
            self.viewport = viewport
            controller?.setViewport(zoom: viewport.zoom, viewerLongEdgePixels: viewport.viewerLongEdgePixels)
            serially { await $0.applyTargetIfNeeded() }
        case .requestKeyframe(let id):
            guard id == streamID else { return }
            // The phone discarded everything before the keyframe; those frames will never be acked (#3).
            controller?.resetInFlight()
            forceKeyframe = true
            // A static screen produces no new frames, so re-encode the last one as a keyframe now.
            reencodeLastFrame()
        case .ack(let ack):
            guard ack.streamID == streamID, ack.captureTime <= Self.nowMicros else { return }
            let latency = Double(Self.nowMicros - ack.captureTime) / 1000
            controller?.recordAck(sequence: ack.sequence, latencyMilliseconds: latency, now: Self.now)
        }
    }

    // MARK: Lifecycle

    /// Queues a lifecycle operation behind any that are still running.
    ///
    /// The task holds the coordinator strongly until the operation finishes: a stop queued as the session
    /// closes must still run, or capture would outlive the phone that asked for it.
    func serially(_ operation: @escaping @MainActor (WindowStreamCoordinator) async -> Void) {
        let previous = lifecycle
        lifecycle = Task {
            await previous?.value
            await operation(self)
        }
    }

    private func start(request: WindowStartRequest, displayID requested: UInt32?) async {
        self.request = request
        generation += 1
        guard ScreenCapturePermission.isGranted else {
            // The menu bar card and Settings explain how to allow it; don't open System Settings on every retry (#8).
            await stop(reason: .error, notify: false)
            fail(WindowError(.permissionDenied, "Allow MacRemote Host in System Settings › Privacy & Security › Screen & System Audio Recording, then try again."))
            return
        }
        setState(.starting)
        do {
            let displays = try await WindowCaptureManager.displays()
            send(.windowEvent(.displays(displays)))
            guard let chosen = displays.first(where: { $0.id == requested }) ?? displays.first(where: \.isMain) ?? displays.first else {
                await stop(reason: .error, notify: false)
                return fail(WindowError(.displayUnavailable, "No display is available to show."))
            }
            display = chosen
            let limits = AdaptiveStreamController.Limits(displayPixelWidth: chosen.pixelWidth, displayPixelHeight: chosen.pixelHeight,
                                                         maxLongEdge: request.maxLongEdge, maxShortEdge: request.maxShortEdge)
            if controller == nil {
                controller = AdaptiveStreamController(limits: limits, now: Self.now)
            } else {
                controller?.update(limits: limits)
            }
            if let viewport { controller?.setViewport(zoom: viewport.zoom, viewerLongEdgePixels: viewport.viewerLongEdgePixels) }
            let target = controller!.target()
            try makeEncoder(for: target)
            lastFrame = nil
            capture.onFrame = { [weak self] frame in
                DispatchQueue.main.async { self?.captured(frame) }
            }
            try await capture.start(displayID: chosen.id, width: target.width, height: target.height, framesPerSecond: target.framesPerSecond)
            applied = target
            lastReconfigure = Self.now
            needsPermission = false
            setState(.streaming)
            announce(target)
            startTicking()
            // A static screen may have delivered its only frame while we were still starting (#6): send it now.
            forceKeyframe = true
            reencodeLastFrame()
        } catch {
            // Never leave a half-started (or previous) capture running behind an "idle" state (#2).
            await stop(reason: .error, notify: false)
            switch error {
            case WindowCaptureManager.CaptureError.permissionDenied:
                fail(WindowError(.permissionDenied, "Allow MacRemote Host in System Settings › Privacy & Security › Screen & System Audio Recording, then try again."))
            case WindowCaptureManager.CaptureError.displayUnavailable:
                fail(WindowError(.displayUnavailable, "That display is no longer connected."))
            default:
                Self.log.error("Start failed: \(error.localizedDescription, privacy: .public)")
                fail(WindowError(.captureFailed, "Couldn’t start screen capture: \(error.localizedDescription)"))
            }
        }
    }

    /// Stops capture and encoding and releases everything. Safe to call repeatedly.
    func stop(reason: WindowStopReason, notify: Bool = true) async {
        guard state != .idle || capture.isRunning || encoder != nil else { return }
        generation += 1
        tickTask?.cancel()
        tickTask = nil
        capture.onFrame = nil
        await capture.stop()
        encoder?.invalidate()
        encoder = nil
        lastFrame = nil
        applied = nil
        controller?.resetInFlight()
        if reason != .macAsleep && reason != .error { request = nil }
        setState(reason == .macAsleep ? .paused("Mac is asleep") : .idle)
        if notify { send(.windowEvent(reason == .macAsleep ? .paused("Your Mac is asleep.") : .stopped(reason))) }
    }

    /// Mac went to sleep: stop capturing but remember the request so the stream resumes on wake.
    func pauseForSleep() async {
        guard isActive else { return }
        await stop(reason: .macAsleep)
    }

    func resumeAfterWake() async {
        guard case .paused = state, let request else { return }
        await start(request: request, displayID: display?.id)
    }

    /// Displays were added, removed or changed resolution.
    func displaysChanged() async {
        guard state == .streaming || state == .starting else { return }
        guard let displays = try? await WindowCaptureManager.displays() else { return }
        send(.windowEvent(.displays(displays)))
        guard let current = display, let request else { return }
        if let updated = displays.first(where: { $0.id == current.id }) {
            if updated != current { await start(request: request, displayID: updated.id) }
        } else {
            // The streamed display is gone; fall back to the main display without dropping the session.
            send(.windowEvent(.paused("\(current.name) was disconnected. Switching displays…")))
            await start(request: request, displayID: nil)
        }
    }

    private func captureStopped(_ error: Error) {
        guard isActive else { return }
        let permissionLost = !ScreenCapturePermission.isGranted
        let nsError = error as NSError
        // macOS's own screen sharing indicator (menu bar / Control Center) lets the Mac user stop the capture.
        let stoppedByUser = nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.userStopped.rawValue
        let failedGeneration = generation
        serially { coordinator in
            // A start or stop ran since (e.g. a display change already restarted capture): this failure is old news.
            guard coordinator.generation == failedGeneration, coordinator.isActive else { return }
            if stoppedByUser {
                // Same as Stop in our menu: the phone shows "Stopped on your Mac" and doesn't restart by itself.
                await coordinator.stop(reason: .stoppedOnMac)
                return
            }
            if !permissionLost, let request = coordinator.request, let current = coordinator.display,
               let displays = try? await WindowCaptureManager.displays(), !displays.isEmpty,
               !displays.contains(where: { $0.id == current.id }) {
                // The streamed display was unplugged: carry on with another one instead of failing.
                coordinator.send(.windowEvent(.paused("\(current.name) was disconnected. Switching displays…")))
                await coordinator.start(request: request, displayID: nil)
                return
            }
            await coordinator.stop(reason: .error, notify: false)
            if permissionLost {
                coordinator.fail(WindowError(.permissionDenied, "Screen Recording permission was turned off on the Mac."))
            } else {
                coordinator.fail(WindowError(.captureFailed, "Screen capture stopped: \(error.localizedDescription)"))
            }
        }
    }

    private func fail(_ error: WindowError) {
        if error.code == .permissionDenied {
            needsPermission = true
            onStateChange?()
        }
        send(.windowEvent(.error(error)))
        if state != .idle { setState(.idle) }
    }

    private func setState(_ new: State) {
        guard new != state else { return }
        state = new
        onStateChange?()
    }

    // MARK: Encoding

    private func makeEncoder(for target: AdaptiveStreamController.Target) throws {
        encoder?.invalidate()
        streamID &+= 1
        let encoder = try WindowVideoEncoder(settings: .init(width: target.width, height: target.height,
                                                             framesPerSecond: target.framesPerSecond, bitrate: target.bitrate),
                                             streamID: streamID)
        let id = streamID
        encoder.onFrame = { [weak self] frame in
            DispatchQueue.main.async { self?.encoded(frame) }
        }
        encoder.onError = { [weak self] status in
            DispatchQueue.main.async { self?.encoderFailed(status, streamID: id) }
        }
        encoder.onDroppedFrame = { [weak self] wasKeyframe in
            // A dropped keyframe must be retried, or a fresh decoder never gets a picture (#15).
            DispatchQueue.main.async { if wasKeyframe, self?.streamID == id { self?.forceKeyframe = true } }
        }
        self.encoder = encoder
        lastPresentationTime = .invalid
        controller?.resetInFlight()
        forceKeyframe = true
        Self.log.info("Stream \(self.streamID): \(target.width)x\(target.height)@\(target.framesPerSecond) \(target.bitrate / 1000) kb/s \(encoder.encoderID, privacy: .public)")
    }

    private func captured(_ frame: WindowCaptureManager.CapturedFrame) {
        // Keep frames that arrive while starting: on a static screen that may be the only one (#6).
        guard state == .streaming || state == .starting, let encoder, var controller else { return }
        lastFrame = frame
        lastFrameAt = Self.now
        refinements = 0
        guard state == .streaming else { return }
        capturedCount += 1
        // Frames still being reconfigured to the old size are skipped.
        guard CVPixelBufferGetWidth(frame.pixelBuffer) == encoder.width, CVPixelBufferGetHeight(frame.pixelBuffer) == encoder.height else { return }
        guard controller.canSendFrame(socketBacklog: socketBacklog()) || forceKeyframe else {
            controller.recordSkipped()
            self.controller = controller
            // The next frame that does go out must not depend on the skipped one… which it doesn't (we skip
            // before encoding), so no keyframe is needed here.
            return
        }
        encode(frame, with: encoder)
    }

    private func encode(_ frame: WindowCaptureManager.CapturedFrame, with encoder: WindowVideoEncoder) {
        let keyframe = forceKeyframe
        forceKeyframe = false
        // Two keyframe requests on a static screen used to re-encode the same frame with the same timestamp;
        // the encoder needs strictly increasing times, so nudge any repeat 1 ms past the previous frame.
        var time = frame.presentationTime
        if lastPresentationTime.isValid, !time.isValid || CMTimeCompare(time, lastPresentationTime) <= 0 {
            time = CMTimeAdd(lastPresentationTime, CMTime(value: 1, timescale: 1000))
        }
        lastPresentationTime = time
        encoder.encode(frame.pixelBuffer, presentationTime: time, captureTime: Self.nowMicros, forceKeyframe: keyframe)
    }

    private func reencodeLastFrame() {
        guard state == .streaming, let encoder, let frame = lastFrame,
              CVPixelBufferGetWidth(frame.pixelBuffer) == encoder.width,
              CVPixelBufferGetHeight(frame.pixelBuffer) == encoder.height else { return }
        // `encode` stamps it just after the previous frame.
        encode(frame, with: encoder)
    }

    private func encoded(_ frame: WindowVideoFrame) {
        guard state == .streaming, frame.streamID == streamID else { return }
        do {
            let packets = try WindowVideoPacket.fragments(for: frame)
            for packet in packets { sendBinary(packet) }
            encodedCount += 1
            controller?.recordSent(sequence: frame.sequence, bytes: packets.reduce(0) { $0 + $1.count }, now: Self.now)
        } catch {
            Self.log.error("Packetising failed: \(String(describing: error), privacy: .public)")
            forceKeyframe = true
        }
    }

    private func encoderFailed(_ status: OSStatus, streamID failedID: UInt32) {
        // Errors reported late by an encoder we've already replaced are not about the current one (#15).
        guard state == .streaming, failedID == streamID else { return }
        // Restart through the lifecycle queue: rebuilding it here could land in the middle of a resize that is
        // awaiting the capture, leaving an encoder of the old size that every new frame would skip.
        serially { coordinator in
            guard coordinator.state == .streaming, failedID == coordinator.streamID, let applied = coordinator.applied else { return }
            Self.log.error("Encoder error \(status); restarting encoder")
            do {
                try coordinator.makeEncoder(for: applied)
                coordinator.announce(applied)
                coordinator.reencodeLastFrame()
            } catch {
                await coordinator.stop(reason: .error, notify: false)
                coordinator.fail(WindowError(.encoderFailed, "The video encoder stopped working (\(status))."))
            }
        }
    }

    // MARK: Adaptation

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // End the loop once the coordinator is gone instead of waking forever (#1).
                guard let self else { return }
                await self.tick()
            }
        }
    }

    private func tick() async {
        guard state == .streaming, controller != nil else { return }
        controller!.evaluate(now: Self.now)
        // Resizes go through the lifecycle queue so they can't interleave with start/stop (#11).
        serially { await $0.applyTargetIfNeeded() }
        refineIfIdle()
        sendStats()
    }

    /// After the screen stops changing, re-encode the last frame a couple of times. Each pass adds detail, so text
    /// that was soft during a scroll becomes crisp once it settles.
    private func refineIfIdle() {
        guard Self.now - lastFrameAt > 0.4, refinements < 2, controller?.canSendFrame(socketBacklog: socketBacklog()) == true else { return }
        refinements += 1
        reencodeLastFrame()
    }

    fileprivate func applyTargetIfNeeded() async {
        guard state == .streaming, !reconfiguring, let controller, let applied, let encoder else { return }
        let target = controller.target()
        guard target != applied else { return }

        if target.width != applied.width || target.height != applied.height {
            // Resizing restarts the encoder (new stream ID + keyframe), so rate-limit it.
            guard Self.now - lastReconfigure >= 1.5 else { return }
            reconfiguring = true
            defer { reconfiguring = false }
            let started = generation
            do {
                try makeEncoder(for: target)
                try await capture.update(width: target.width, height: target.height, framesPerSecond: target.framesPerSecond)
                // A start or stop happened while we waited; its configuration wins.
                guard started == generation else { return }
                self.applied = target
                lastReconfigure = Self.now
                announce(target)
            } catch {
                Self.log.error("Reconfigure failed: \(error.localizedDescription, privacy: .public)")
            }
        } else {
            encoder.update(framesPerSecond: target.framesPerSecond, bitrate: target.bitrate)
            if target.framesPerSecond != applied.framesPerSecond {
                try? await capture.update(width: target.width, height: target.height, framesPerSecond: target.framesPerSecond)
            }
            let modeChanged = target.mode != applied.mode
            self.applied = target
            if modeChanged || target.framesPerSecond != applied.framesPerSecond { announce(target) }
        }
    }

    private func announce(_ target: AdaptiveStreamController.Target) {
        guard let display else { return }
        send(.windowEvent(.configured(WindowStreamInfo(streamID: streamID, display: display, width: target.width, height: target.height,
                                                       framesPerSecond: target.framesPerSecond, bitrate: target.bitrate,
                                                       mode: target.mode.rawValue))))
    }

    private func sendStats() {
        guard let controller, let applied else { return }
        send(.windowEvent(.stats(WindowStreamStats(captureFPS: Double(capturedCount), encodeFPS: Double(encodedCount),
                                                   bitrate: applied.bitrate, estimatedBandwidth: controller.estimatedBandwidth,
                                                   latencyMilliseconds: controller.lastLatencyMilliseconds,
                                                   skippedFrames: controller.totalSkippedFrames, width: applied.width,
                                                   height: applied.height, framesPerSecond: applied.framesPerSecond))))
        capturedCount = 0
        encodedCount = 0
    }
}
