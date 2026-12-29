import Foundation

/// A command sent by the phone. `id` lets the host drop duplicates; `wantsResponse` is false for
/// high-frequency pointer traffic.
public struct CommandEnvelope: Codable, Equatable, Sendable {
    public var id: UUID
    public var command: RemoteCommand
    public var wantsResponse: Bool

    public init(id: UUID = UUID(), command: RemoteCommand, wantsResponse: Bool? = nil) {
        self.id = id
        self.command = command
        self.wantsResponse = wantsResponse ?? !command.isHighFrequency
    }
}

public struct CommandResponse: Codable, Equatable, Sendable {
    public var id: UUID
    public var error: RemoteError?
    public var succeeded: Bool { error == nil }

    public init(id: UUID, error: RemoteError? = nil) {
        self.id = id
        self.error = error
    }
}

/// Every message exchanged after the session is authenticated (always inside the encrypted channel).
public enum WireMessage: Equatable, Sendable {
    case command(CommandEnvelope)
    case response(CommandResponse)
    case state(HostState)
    case apps([AppInfo])
    case artwork(Artwork)
    case ping(UInt64)
    case pong(UInt64)
    /// Sent before an orderly close; `reason` is shown to the user.
    case goodbye(reason: String)
    /// Window control, phone → Mac. Only sent to hosts that list `HostFeature.window`.
    case window(WindowClientMessage)
    /// Window events, Mac → phone. Only sent after the phone started a stream.
    case windowEvent(WindowHostEvent)
    /// App actions, phone → Mac. Only sent to hosts that list `HostFeature.appActions`.
    case appActionsRequest(AppActionsRequest)
    /// App actions, Mac → phone. Only sent in reply to `appActionsRequest`.
    case appActions(AppActions)
}

extension WireMessage: Codable {
    private enum Key: String, CodingKey { case type, body }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .type) {
        case "command": self = .command(try c.decode(CommandEnvelope.self, forKey: .body))
        case "response": self = .response(try c.decode(CommandResponse.self, forKey: .body))
        case "state": self = .state(try c.decode(HostState.self, forKey: .body))
        case "apps": self = .apps(try c.decode([AppInfo].self, forKey: .body))
        case "artwork": self = .artwork(try c.decode(Artwork.self, forKey: .body))
        case "ping": self = .ping(try c.decode(UInt64.self, forKey: .body))
        case "pong": self = .pong(try c.decode(UInt64.self, forKey: .body))
        case "goodbye": self = .goodbye(reason: try c.decode(String.self, forKey: .body))
        case "window": self = .window(try c.decode(WindowClientMessage.self, forKey: .body))
        case "windowEvent": self = .windowEvent(try c.decode(WindowHostEvent.self, forKey: .body))
        case "appActionsRequest": self = .appActionsRequest(try c.decode(AppActionsRequest.self, forKey: .body))
        case "appActions": self = .appActions(try c.decode(AppActions.self, forKey: .body))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown message \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .command(let v): try c.encode("command", forKey: .type); try c.encode(v, forKey: .body)
        case .response(let v): try c.encode("response", forKey: .type); try c.encode(v, forKey: .body)
        case .state(let v): try c.encode("state", forKey: .type); try c.encode(v, forKey: .body)
        case .apps(let v): try c.encode("apps", forKey: .type); try c.encode(v, forKey: .body)
        case .artwork(let v): try c.encode("artwork", forKey: .type); try c.encode(v, forKey: .body)
        case .ping(let v): try c.encode("ping", forKey: .type); try c.encode(v, forKey: .body)
        case .pong(let v): try c.encode("pong", forKey: .type); try c.encode(v, forKey: .body)
        case .goodbye(let v): try c.encode("goodbye", forKey: .type); try c.encode(v, forKey: .body)
        case .window(let v): try c.encode("window", forKey: .type); try c.encode(v, forKey: .body)
        case .windowEvent(let v): try c.encode("windowEvent", forKey: .type); try c.encode(v, forKey: .body)
        case .appActionsRequest(let v): try c.encode("appActionsRequest", forKey: .type); try c.encode(v, forKey: .body)
        case .appActions(let v): try c.encode("appActions", forKey: .type); try c.encode(v, forKey: .body)
        }
    }
}
