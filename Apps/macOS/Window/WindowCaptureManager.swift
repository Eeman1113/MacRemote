import AppKit
import CoreGraphics
import CoreMedia
import MacRemoteKit
import os
import ScreenCaptureKit

/// Screen Recording permission (separate from Accessibility).
@MainActor
enum ScreenCapturePermission {
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompt the first time; afterwards opens System Settings › Screen & System Audio Recording.
    static func request() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Owns one ScreenCaptureKit stream of one display.
///
/// Frames arrive on a private queue and are forwarded through `onFrame`; the stream only produces a frame when
/// the screen changes, so a static screen costs almost nothing.
nonisolated final class WindowCaptureManager: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct CapturedFrame: @unchecked Sendable {
        let pixelBuffer: CVPixelBuffer
        let presentationTime: CMTime
    }

    enum CaptureError: Error {
        case permissionDenied
        case displayUnavailable
    }

    /// Called on the capture queue for every new frame. Lock-protected: it's set on main while the capture
    /// queue may be reading it (#12).
    var onFrame: (@Sendable (CapturedFrame) -> Void)? {
        get { frameHandler.withLock { $0 } }
        set { frameHandler.withLock { $0 = newValue } }
    }
    private let frameHandler = OSAllocatedUnfairLock<(@Sendable (CapturedFrame) -> Void)?>(initialState: nil)
    /// Called on the main queue when the stream stops by itself (permission revoked, display gone…).
    var onStop: (@MainActor (Error) -> Void)?

    private let queue = DispatchQueue(label: "com.eeman1113.macremote.window.capture", qos: .userInteractive)
    private var stream: SCStream?
    private var configuration = SCStreamConfiguration()
    private static let log = Logger(subsystem: "com.eeman1113.macremote.host", category: "WindowCapture")

    // MARK: Displays

    /// Displays the Mac can stream, main display first.
    static func displays() async throws -> [WindowDisplay] {
        let content = try await shareableContent()
        let raw = content.displays.map { (id: $0.displayID, width: $0.width, height: $0.height) }
        // NSScreen names are main-thread API.
        return await MainActor.run { raw.map(describe).sorted { $0.isMain && !$1.isMain } }
    }

    @MainActor
    static func describe(_ display: (id: UInt32, width: Int, height: Int)) -> WindowDisplay {
        let mode = CGDisplayCopyDisplayMode(display.id)
        let name = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id
        }?.localizedName ?? "Display \(display.id)"
        return WindowDisplay(id: display.id, name: name, pointWidth: display.width, pointHeight: display.height,
                             pixelWidth: mode?.pixelWidth ?? display.width * 2, pixelHeight: mode?.pixelHeight ?? display.height * 2,
                             isMain: CGDisplayIsMain(display.id) != 0)
    }

    private static func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            // ScreenCaptureKit reports a missing Screen Recording grant as an error here.
            if await !MainActor.run(body: { ScreenCapturePermission.isGranted }) { throw CaptureError.permissionDenied }
            throw error
        }
    }

    // MARK: Lifecycle

    /// Starts (or retargets) capture of `displayID` at the given output size and frame rate.
    func start(displayID: UInt32, width: Int, height: Int, framesPerSecond: Int) async throws {
        let content = try await Self.shareableContent()
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CaptureError.displayUnavailable }
        // Never show MacRemote Host's own windows (menu, pairing prompt) in the stream.
        let ownApps = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, framesPerSecond)))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.showsCursor = true
        // A shallow queue keeps latency low: we'd rather skip a frame than show an old one. The coordinator keeps
        // the latest frame (to re-encode a static screen) and the encoder holds one while it works, so leave
        // ScreenCaptureKit enough free surfaces that it never has to drop a new frame for want of one.
        configuration.queueDepth = 5
        configuration.capturesAudio = false
        self.configuration = configuration

        if let stream {
            do {
                try await stream.updateContentFilter(filter)
                try await stream.updateConfiguration(configuration)
                return
            } catch {
                // The running stream may have died (display unplugged, its stop not delivered yet): replace it
                // with a fresh one rather than failing the switch.
                Self.log.error("Retargeting capture failed, restarting it: \(error.localizedDescription, privacy: .public)")
                self.stream = nil
                try? await stream.stopCapture()
            }
        }
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        Self.log.info("Capture started on display \(displayID) at \(width)x\(height)@\(framesPerSecond)")
    }

    /// Changes output size and/or frame rate on the running stream, without restarting it.
    func update(width: Int, height: Int, framesPerSecond: Int) async throws {
        guard let stream else { return }
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, framesPerSecond)))
        try await stream.updateConfiguration(configuration)
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        do {
            try await stream.stopCapture()
        } catch {
            Self.log.error("stopCapture: \(error.localizedDescription, privacy: .public)")
        }
        Self.log.info("Capture stopped")
    }

    var isRunning: Bool { stream != nil }

    // MARK: SCStreamOutput / SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: rawStatus) == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(CapturedFrame(pixelBuffer: pixelBuffer, presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Self.log.error("Capture stopped with error: \(error.localizedDescription, privacy: .public)")
        let stopped = ObjectIdentifier(stream)
        let message = error as NSError
        DispatchQueue.main.async { [weak self] in
            guard let self, let current = self.stream, ObjectIdentifier(current) == stopped else { return }
            self.stream = nil
            MainActor.assumeIsolated { self.onStop?(message) }
        }
    }
}
