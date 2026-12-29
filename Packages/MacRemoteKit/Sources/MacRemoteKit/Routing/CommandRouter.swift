import Foundation

// Engine interfaces implemented by the Mac host. Keeping them here lets the router be tested with mocks.

@MainActor public protocol MediaEngine: AnyObject {
    func playPause() throws(RemoteError)
    func next() throws(RemoteError)
    func previous() throws(RemoteError)
    func seek(to position: Double) throws(RemoteError)
}

@MainActor public protocol AudioEngine: AnyObject {
    func setVolume(_ level: Double) throws(RemoteError)
    func stepVolume(by delta: Double) throws(RemoteError)
    func setMuted(_ muted: Bool) throws(RemoteError)
    func toggleMute() throws(RemoteError)
}

@MainActor public protocol InputEngine: AnyObject {
    func movePointer(dx: Double, dy: Double) throws(RemoteError)
    func movePointer(toDisplay display: UInt32, x: Double, y: Double) throws(RemoteError)
    func mouseButton(_ button: MouseButton, _ action: ButtonAction) throws(RemoteError)
    func scroll(dx: Double, dy: Double) throws(RemoteError)
    func key(code: UInt16, modifiers: KeyModifiers) throws(RemoteError)
    func type(_ text: String) throws(RemoteError)
}

@MainActor public protocol ApplicationEngine: AnyObject {
    func launch(bundleID: String) throws(RemoteError)
    func activate(bundleID: String) throws(RemoteError)
}

/// Per-app menus (browser tabs, New Window, Quit…). Async because reading tabs runs AppleScript.
@MainActor public protocol AppActionEngine: AnyObject {
    /// The menu for one app. Never throws: problems become a shorter menu with a `hint`.
    func actions(for request: AppActionsRequest) async -> AppActions
    /// Runs one parsed action. Implementations must check the app (and look tabs up) again.
    func perform(_ action: AppActionKind, bundleID: String) async throws(RemoteError)
}

@MainActor public protocol SystemEngine: AnyObject {
    func lockScreen() throws(RemoteError)
    func sleep() throws(RemoteError)
    func displaySleep() throws(RemoteError)
    func brightness(up: Bool) throws(RemoteError)
}

/// Validates, de-duplicates and dispatches commands to the right engine.
@MainActor
public final class CommandRouter {
    private let media: MediaEngine
    private let audio: AudioEngine
    private let input: InputEngine
    private let apps: ApplicationEngine
    private let system: SystemEngine
    private let appActions: AppActionEngine?
    private var deduplicator = CommandDeduplicator()

    public init(media: MediaEngine, audio: AudioEngine, input: InputEngine, apps: ApplicationEngine, system: SystemEngine,
                appActions: AppActionEngine? = nil) {
        self.appActions = appActions
        self.media = media
        self.audio = audio
        self.input = input
        self.apps = apps
        self.system = system
    }

    /// Executes the command and returns the response to send, or nil if no response was requested.
    public func handle(_ envelope: CommandEnvelope) -> CommandResponse? {
        let error: RemoteError?
        if deduplicator.isDuplicate(envelope.id) {
            // Already executed (e.g. resent after a reconnect). Never run a command twice.
            error = nil
        } else {
            do {
                try envelope.command.validate()
                try dispatch(envelope.command)
                error = nil
            } catch let caught {
                error = caught
            }
        }
        return envelope.wantsResponse ? CommandResponse(id: envelope.id, error: error) : nil
    }

    /// Like `handle(_:)`, for commands that finish asynchronously (`RemoteCommand.isAsynchronous`).
    public func handleAsync(_ envelope: CommandEnvelope) async -> CommandResponse? {
        let error: RemoteError?
        if deduplicator.isDuplicate(envelope.id) {
            error = nil
        } else {
            do {
                try envelope.command.validate()
                try await dispatchAsync(envelope.command)
                error = nil
            } catch let caught {
                error = caught
            }
        }
        return envelope.wantsResponse ? CommandResponse(id: envelope.id, error: error) : nil
    }

    private func dispatchAsync(_ command: RemoteCommand) async throws(RemoteError) {
        switch command {
        case .appAction(let bundleID, let actionID):
            guard let appActions else { throw RemoteError(.unsupported, "This Mac doesn’t support app actions.") }
            guard let kind = AppActionKind(id: actionID) else { throw RemoteError(.invalidCommand, "Unknown app action") }
            try await appActions.perform(kind, bundleID: bundleID)
        default:
            try dispatch(command)
        }
    }

    private func dispatch(_ command: RemoteCommand) throws(RemoteError) {
        switch command {
        case .playPause: try media.playPause()
        case .nextTrack: try media.next()
        case .previousTrack: try media.previous()
        case .seek(let position): try media.seek(to: position)
        case .setVolume(let level): try audio.setVolume(level)
        case .stepVolume(let delta): try audio.stepVolume(by: delta)
        case .setMuted(let muted): try audio.setMuted(muted)
        case .toggleMute: try audio.toggleMute()
        case .movePointer(let dx, let dy): try input.movePointer(dx: dx, dy: dy)
        case .movePointerTo(let display, let x, let y): try input.movePointer(toDisplay: display, x: x, y: y)
        case .mouseButton(let button, let action): try input.mouseButton(button, action)
        case .scroll(let dx, let dy): try input.scroll(dx: dx, dy: dy)
        case .key(let code, let modifiers): try input.key(code: code, modifiers: modifiers)
        case .typeText(let text): try input.type(text)
        case .launchApp(let bundleID): try apps.launch(bundleID: bundleID)
        case .activateApp(let bundleID): try apps.activate(bundleID: bundleID)
        case .appAction:
            // Only reachable through `handle(_:)`; hosts send asynchronous commands to `handleAsync(_:)`.
            throw RemoteError(.unsupported, "App actions run asynchronously.")
        case .lockScreen: try system.lockScreen()
        case .sleep: try system.sleep()
        case .displaySleep: try system.displaySleep()
        case .brightness(let up): try system.brightness(up: up)
        }
    }
}

/// Remembers recently executed command IDs so a resent command is never executed twice.
public struct CommandDeduplicator: Sendable {
    private var seen: Set<UUID> = []
    private var order: [UUID] = []
    private let capacity: Int

    public init(capacity: Int = 512) {
        self.capacity = capacity
    }

    /// Records `id` and returns true if it was already recorded.
    public mutating func isDuplicate(_ id: UUID) -> Bool {
        guard seen.insert(id).inserted else { return true }
        order.append(id)
        if order.count > capacity {
            seen.remove(order.removeFirst())
        }
        return false
    }
}
