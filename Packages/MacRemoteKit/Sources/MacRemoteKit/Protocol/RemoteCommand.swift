import Foundation

public enum MouseButton: String, Codable, Sendable, CaseIterable {
    case left, right, middle
}

public enum ButtonAction: String, Codable, Sendable {
    /// Press and release. The host turns rapid repeated clicks into double/triple clicks.
    case click
    /// Press and hold (start of a drag).
    case down
    /// Release (end of a drag).
    case up
}

/// Modifier keys, encoded on the wire as a sorted array of names (e.g. `["command","shift"]`).
public struct KeyModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let shift = KeyModifiers(rawValue: 1 << 3)
    public static let function = KeyModifiers(rawValue: 1 << 4)

    static let named: [(String, KeyModifiers)] = [
        ("command", .command), ("control", .control), ("function", .function), ("option", .option), ("shift", .shift),
    ]

    public init(from decoder: Decoder) throws {
        let names = try decoder.singleValueContainer().decode([String].self)
        var value = KeyModifiers()
        for name in names {
            guard let match = Self.named.first(where: { $0.0 == name }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown modifier \(name)"))
            }
            value.insert(match.1)
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.named.filter { contains($0.1) }.map(\.0))
    }
}

/// Every action the iPhone can ask the Mac to perform. The host validates each one before routing.
///
/// Wire format: a flat JSON object with a stable `type` tag, e.g.
/// `{"type":"pointer.move","dx":4,"dy":-2}`.
public enum RemoteCommand: Equatable, Sendable {
    // Media
    case playPause
    case nextTrack
    case previousTrack
    case seek(position: Double)

    // Audio
    case setVolume(Double)
    case stepVolume(Double)
    case setMuted(Bool)
    case toggleMute

    // Pointer
    case movePointer(dx: Double, dy: Double)
    /// Absolute position on a display, normalised to 0…1 (used by Window's tap-to-click). Requires `HostFeature.window`.
    case movePointerTo(display: UInt32, x: Double, y: Double)
    case mouseButton(MouseButton, ButtonAction)
    case scroll(dx: Double, dy: Double)

    // Keyboard
    case key(code: UInt16, modifiers: KeyModifiers)
    case typeText(String)

    // Applications
    case launchApp(bundleID: String)
    case activateApp(bundleID: String)
    /// Runs one entry from the app's `AppActions` menu. Requires `HostFeature.appActions`.
    case appAction(bundleID: String, actionID: String)

    // System
    case lockScreen
    case sleep
    case displaySleep
    case brightness(up: Bool)

    /// Stable wire tag for this command.
    public var type: String {
        switch self {
        case .playPause: "media.playPause"
        case .nextTrack: "media.next"
        case .previousTrack: "media.previous"
        case .seek: "media.seek"
        case .setVolume: "audio.setVolume"
        case .stepVolume: "audio.stepVolume"
        case .setMuted: "audio.setMuted"
        case .toggleMute: "audio.toggleMute"
        case .movePointer: "pointer.move"
        case .movePointerTo: "pointer.moveTo"
        case .mouseButton: "pointer.button"
        case .scroll: "pointer.scroll"
        case .key: "keyboard.key"
        case .typeText: "keyboard.text"
        case .launchApp: "app.launch"
        case .activateApp: "app.activate"
        case .appAction: "app.action"
        case .lockScreen: "system.lock"
        case .sleep: "system.sleep"
        case .displaySleep: "system.displaySleep"
        case .brightness: "system.brightness"
        }
    }

    /// Commands the host runs with `CommandRouter.handleAsync(_:)` (they may wait on AppleScript).
    public var isAsynchronous: Bool {
        if case .appAction = self { true } else { false }
    }

    /// High-frequency commands are fire-and-forget and coalesced by the sender.
    public var isHighFrequency: Bool {
        switch self {
        case .movePointer, .scroll: true
        default: false
        }
    }
}

extension RemoteCommand: Codable {
    private enum Key: String, CodingKey {
        case type, position, level, delta, muted, dx, dy, button, action, code, modifiers, text, bundleID, up, display, x, y, actionID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "media.playPause": self = .playPause
        case "media.next": self = .nextTrack
        case "media.previous": self = .previousTrack
        case "media.seek": self = .seek(position: try c.decode(Double.self, forKey: .position))
        case "audio.setVolume": self = .setVolume(try c.decode(Double.self, forKey: .level))
        case "audio.stepVolume": self = .stepVolume(try c.decode(Double.self, forKey: .delta))
        case "audio.setMuted": self = .setMuted(try c.decode(Bool.self, forKey: .muted))
        case "audio.toggleMute": self = .toggleMute
        case "pointer.moveTo":
            self = .movePointerTo(display: try c.decode(UInt32.self, forKey: .display),
                                  x: try c.decode(Double.self, forKey: .x), y: try c.decode(Double.self, forKey: .y))
        case "pointer.move": self = .movePointer(dx: try c.decode(Double.self, forKey: .dx), dy: try c.decode(Double.self, forKey: .dy))
        case "pointer.button":
            self = .mouseButton(try c.decode(MouseButton.self, forKey: .button), try c.decode(ButtonAction.self, forKey: .action))
        case "pointer.scroll": self = .scroll(dx: try c.decode(Double.self, forKey: .dx), dy: try c.decode(Double.self, forKey: .dy))
        case "keyboard.key":
            self = .key(code: try c.decode(UInt16.self, forKey: .code),
                        modifiers: try c.decodeIfPresent(KeyModifiers.self, forKey: .modifiers) ?? [])
        case "keyboard.text": self = .typeText(try c.decode(String.self, forKey: .text))
        case "app.launch": self = .launchApp(bundleID: try c.decode(String.self, forKey: .bundleID))
        case "app.activate": self = .activateApp(bundleID: try c.decode(String.self, forKey: .bundleID))
        case "app.action":
            self = .appAction(bundleID: try c.decode(String.self, forKey: .bundleID), actionID: try c.decode(String.self, forKey: .actionID))
        case "system.lock": self = .lockScreen
        case "system.sleep": self = .sleep
        case "system.displaySleep": self = .displaySleep
        case "system.brightness": self = .brightness(up: try c.decode(Bool.self, forKey: .up))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown command \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(type, forKey: .type)
        switch self {
        case .playPause, .nextTrack, .previousTrack, .toggleMute, .lockScreen, .sleep, .displaySleep:
            break
        case .seek(let position): try c.encode(position, forKey: .position)
        case .setVolume(let level): try c.encode(level, forKey: .level)
        case .stepVolume(let delta): try c.encode(delta, forKey: .delta)
        case .setMuted(let muted): try c.encode(muted, forKey: .muted)
        case .movePointerTo(let display, let x, let y):
            try c.encode(display, forKey: .display)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
        case .movePointer(let dx, let dy), .scroll(let dx, let dy):
            try c.encode(dx, forKey: .dx)
            try c.encode(dy, forKey: .dy)
        case .mouseButton(let button, let action):
            try c.encode(button, forKey: .button)
            try c.encode(action, forKey: .action)
        case .key(let code, let modifiers):
            try c.encode(code, forKey: .code)
            try c.encode(modifiers, forKey: .modifiers)
        case .typeText(let text): try c.encode(text, forKey: .text)
        case .launchApp(let bundleID), .activateApp(let bundleID): try c.encode(bundleID, forKey: .bundleID)
        case .appAction(let bundleID, let actionID):
            try c.encode(bundleID, forKey: .bundleID)
            try c.encode(actionID, forKey: .actionID)
        case .brightness(let up): try c.encode(up, forKey: .up)
        }
    }
}

// MARK: - Validation

extension RemoteCommand {
    /// Largest pointer/scroll delta accepted in a single message (points).
    public static let maxPointerDelta = 4_000.0
    /// Largest seek position accepted (24 hours, in seconds).
    public static let maxSeekPosition = 86_400.0

    /// Checks payload ranges. The host calls this on every command before it touches the system.
    public func validate() throws(RemoteError) {
        func finite(_ values: Double...) throws(RemoteError) {
            guard values.allSatisfy(\.isFinite) else { throw RemoteError(.invalidCommand, "Non-finite value in \(type)") }
        }
        switch self {
        case .seek(let position):
            try finite(position)
            guard (0...Self.maxSeekPosition).contains(position) else { throw RemoteError(.invalidCommand, "Seek position out of range") }
        case .setVolume(let level):
            try finite(level)
            guard (0...1).contains(level) else { throw RemoteError(.invalidCommand, "Volume must be between 0 and 1") }
        case .stepVolume(let delta):
            try finite(delta)
            guard (-1...1).contains(delta) else { throw RemoteError(.invalidCommand, "Volume step must be between -1 and 1") }
        case .movePointerTo(_, let x, let y):
            try finite(x, y)
            guard (0...1).contains(x), (0...1).contains(y) else { throw RemoteError(.invalidCommand, "Pointer position out of range") }
        case .movePointer(let dx, let dy), .scroll(let dx, let dy):
            try finite(dx, dy)
            guard abs(dx) <= Self.maxPointerDelta, abs(dy) <= Self.maxPointerDelta else {
                throw RemoteError(.invalidCommand, "Pointer delta out of range")
            }
        case .key(let code, _):
            guard MacKeyCode.isAllowed(code) else { throw RemoteError(.invalidCommand, "Key code \(code) is not allowed") }
        case .typeText(let text):
            guard !text.isEmpty, text.count <= ProtocolInfo.maxTextLength else {
                throw RemoteError(.invalidCommand, "Text must be 1–\(ProtocolInfo.maxTextLength) characters")
            }
            guard !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t" }) else {
                throw RemoteError(.invalidCommand, "Text contains control characters")
            }
        case .launchApp(let bundleID), .activateApp(let bundleID):
            guard Self.isPlausibleBundleID(bundleID) else { throw RemoteError(.invalidCommand, "Invalid bundle identifier") }
        case .appAction(let bundleID, let actionID):
            guard Self.isPlausibleBundleID(bundleID) else { throw RemoteError(.invalidCommand, "Invalid bundle identifier") }
            guard AppActionKind(id: actionID) != nil else { throw RemoteError(.invalidCommand, "Unknown app action") }
        default:
            break
        }
    }

    static func isPlausibleBundleID(_ id: String) -> Bool {
        guard (3...255).contains(id.count), id.contains(".") else { return false }
        return id.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_" }
            && id.allSatisfy(\.isASCII)
    }
}
