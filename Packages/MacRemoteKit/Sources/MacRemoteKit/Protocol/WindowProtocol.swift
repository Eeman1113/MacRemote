import Foundation

// Window: a live, encrypted view of the Mac's screen.
//
// Control messages travel as ordinary JSON `WireMessage`s (`.window` phone → Mac, `.windowEvent` Mac → phone).
// Encoded video travels as binary `WindowVideoPacket`s inside the same encrypted session (see `SecureConnection`).
// A host advertises support with `HostFeature.window` in `HostState.features`; phones must not send any Window
// message (or `pointer.moveTo`) to a host that doesn't list it, because older hosts close the session on
// unknown messages.

/// Optional capabilities a host advertises in `HostState.features`.
public enum HostFeature {
    public static let window = "window"
}

/// Window protocol version, independent of the handshake version so it can evolve without breaking pairing.
public enum WindowProtocol {
    public static let version = 1
}

/// One display the Mac can stream.
public struct WindowDisplay: Codable, Equatable, Sendable, Identifiable, Hashable {
    /// `CGDirectDisplayID`.
    public var id: UInt32
    public var name: String
    /// Size in points (the coordinate space for pointer commands).
    public var pointWidth: Int
    public var pointHeight: Int
    /// Native size in pixels (the most detail the capture can deliver).
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var isMain: Bool

    public init(id: UInt32, name: String, pointWidth: Int, pointHeight: Int, pixelWidth: Int, pixelHeight: Int, isMain: Bool) {
        self.id = id
        self.name = name
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isMain = isMain
    }
}

/// What the phone can decode and how it wants the stream to start.
public struct WindowStartRequest: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    /// nil = the Mac's main display.
    public var displayID: UInt32?
    /// Largest frame the phone's decoder accepts (long and short edge, in pixels).
    public var maxLongEdge: Int
    public var maxShortEdge: Int

    public init(protocolVersion: Int = WindowProtocol.version, displayID: UInt32? = nil, maxLongEdge: Int, maxShortEdge: Int) {
        self.protocolVersion = protocolVersion
        self.displayID = displayID
        self.maxLongEdge = maxLongEdge
        self.maxShortEdge = maxShortEdge
    }
}

/// The phone's current view of the stream, used for zoom-aware quality.
public struct WindowViewport: Codable, Equatable, Sendable {
    /// 1 = whole display fits the phone's viewer; larger = zoomed in.
    public var zoom: Double
    /// Physical pixels the phone's viewer uses to show the whole display at zoom 1 (its long edge).
    public var viewerLongEdgePixels: Int

    public init(zoom: Double, viewerLongEdgePixels: Int) {
        self.zoom = zoom
        self.viewerLongEdgePixels = viewerLongEdgePixels
    }
}

/// Receipt for one decoded frame. Drives backpressure and bitrate adaptation on the Mac.
public struct WindowFrameAck: Codable, Equatable, Sendable {
    public var streamID: UInt32
    public var sequence: UInt32
    /// Echo of the packet's capture timestamp, so the Mac can measure end-to-end delay on its own clock.
    public var captureTime: UInt64
    /// Time the phone spent decoding, in milliseconds.
    public var decodeMilliseconds: Double

    public init(streamID: UInt32, sequence: UInt32, captureTime: UInt64, decodeMilliseconds: Double) {
        self.streamID = streamID
        self.sequence = sequence
        self.captureTime = captureTime
        self.decodeMilliseconds = decodeMilliseconds
    }
}

/// Phone → Mac Window control messages.
public enum WindowClientMessage: Equatable, Sendable {
    case start(WindowStartRequest)
    case stop
    case selectDisplay(UInt32)
    case viewport(WindowViewport)
    case requestKeyframe(streamID: UInt32)
    case ack(WindowFrameAck)
}

/// The encoding currently in use.
public struct WindowStreamInfo: Codable, Equatable, Sendable {
    /// Changes whenever the decoder must be reset (new display, new resolution, encoder restart).
    public var streamID: UInt32
    public var display: WindowDisplay
    public var width: Int
    public var height: Int
    public var framesPerSecond: Int
    public var bitrate: Int
    /// "overview" or "detail" (see `AdaptiveStreamController`).
    public var mode: String

    public init(streamID: UInt32, display: WindowDisplay, width: Int, height: Int, framesPerSecond: Int, bitrate: Int, mode: String) {
        self.streamID = streamID
        self.display = display
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
        self.bitrate = bitrate
        self.mode = mode
    }
}

/// Live numbers from the Mac's side of the stream (sent about once a second while streaming).
public struct WindowStreamStats: Codable, Equatable, Sendable {
    public var captureFPS: Double
    public var encodeFPS: Double
    public var bitrate: Int
    public var estimatedBandwidth: Int
    /// Capture → decoded on the phone, measured from acks.
    public var latencyMilliseconds: Double
    public var skippedFrames: Int
    public var width: Int
    public var height: Int
    public var framesPerSecond: Int

    public init(captureFPS: Double, encodeFPS: Double, bitrate: Int, estimatedBandwidth: Int, latencyMilliseconds: Double,
                skippedFrames: Int, width: Int, height: Int, framesPerSecond: Int) {
        self.captureFPS = captureFPS
        self.encodeFPS = encodeFPS
        self.bitrate = bitrate
        self.estimatedBandwidth = estimatedBandwidth
        self.latencyMilliseconds = latencyMilliseconds
        self.skippedFrames = skippedFrames
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
    }
}

public struct WindowError: Codable, Equatable, Sendable, Error {
    public enum Code: String, Codable, Sendable {
        /// Screen Recording isn't allowed for MacRemote Host.
        case permissionDenied
        case displayUnavailable
        case encoderFailed
        case captureFailed
        case unsupportedVersion
        case busy
    }

    public var code: Code
    public var message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }
}

/// Why a stream stopped.
public enum WindowStopReason: String, Codable, Sendable {
    case requested
    /// The Mac user pressed Stop in the menu bar. The phone shouldn't restart on its own.
    case stoppedOnMac
    case macAsleep
    case error
    case hostQuit
}

/// Mac → phone Window events.
public enum WindowHostEvent: Equatable, Sendable {
    case displays([WindowDisplay])
    /// Sent when streaming starts and whenever the encoding changes (display, resolution, frame rate).
    case configured(WindowStreamInfo)
    case stats(WindowStreamStats)
    /// Capture is paused (Mac asleep, display gone…) but will resume on its own.
    case paused(String)
    case stopped(WindowStopReason)
    case error(WindowError)
}

// MARK: - Coding

extension WindowClientMessage: Codable {
    private enum Key: String, CodingKey { case type, body }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .type) {
        case "start": self = .start(try c.decode(WindowStartRequest.self, forKey: .body))
        case "stop": self = .stop
        case "selectDisplay": self = .selectDisplay(try c.decode(UInt32.self, forKey: .body))
        case "viewport": self = .viewport(try c.decode(WindowViewport.self, forKey: .body))
        case "requestKeyframe": self = .requestKeyframe(streamID: try c.decode(UInt32.self, forKey: .body))
        case "ack": self = .ack(try c.decode(WindowFrameAck.self, forKey: .body))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown window message \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .start(let v): try c.encode("start", forKey: .type); try c.encode(v, forKey: .body)
        case .stop: try c.encode("stop", forKey: .type)
        case .selectDisplay(let v): try c.encode("selectDisplay", forKey: .type); try c.encode(v, forKey: .body)
        case .viewport(let v): try c.encode("viewport", forKey: .type); try c.encode(v, forKey: .body)
        case .requestKeyframe(let v): try c.encode("requestKeyframe", forKey: .type); try c.encode(v, forKey: .body)
        case .ack(let v): try c.encode("ack", forKey: .type); try c.encode(v, forKey: .body)
        }
    }
}

extension WindowHostEvent: Codable {
    private enum Key: String, CodingKey { case type, body }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .type) {
        case "displays": self = .displays(try c.decode([WindowDisplay].self, forKey: .body))
        case "configured": self = .configured(try c.decode(WindowStreamInfo.self, forKey: .body))
        case "stats": self = .stats(try c.decode(WindowStreamStats.self, forKey: .body))
        case "paused": self = .paused(try c.decode(String.self, forKey: .body))
        case "stopped": self = .stopped(try c.decode(WindowStopReason.self, forKey: .body))
        case "error": self = .error(try c.decode(WindowError.self, forKey: .body))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown window event \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .displays(let v): try c.encode("displays", forKey: .type); try c.encode(v, forKey: .body)
        case .configured(let v): try c.encode("configured", forKey: .type); try c.encode(v, forKey: .body)
        case .stats(let v): try c.encode("stats", forKey: .type); try c.encode(v, forKey: .body)
        case .paused(let v): try c.encode("paused", forKey: .type); try c.encode(v, forKey: .body)
        case .stopped(let v): try c.encode("stopped", forKey: .type); try c.encode(v, forKey: .body)
        case .error(let v): try c.encode("error", forKey: .type); try c.encode(v, forKey: .body)
        }
    }
}
