import Foundation
import Testing
@testable import MacRemoteKit

@MainActor
final class RecordingEngines: MediaEngine, AudioEngine, InputEngine, ApplicationEngine, SystemEngine {
    var calls: [String] = []
    var failure: RemoteError?

    private func record(_ call: String) throws(RemoteError) {
        if let failure { throw failure }
        calls.append(call)
    }

    func playPause() throws(RemoteError) { try record("playPause") }
    func next() throws(RemoteError) { try record("next") }
    func previous() throws(RemoteError) { try record("previous") }
    func seek(to position: Double) throws(RemoteError) { try record("seek \(position)") }
    func setVolume(_ level: Double) throws(RemoteError) { try record("volume \(level)") }
    func stepVolume(by delta: Double) throws(RemoteError) { try record("step \(delta)") }
    func setMuted(_ muted: Bool) throws(RemoteError) { try record("muted \(muted)") }
    func toggleMute() throws(RemoteError) { try record("toggleMute") }
    func movePointer(dx: Double, dy: Double) throws(RemoteError) { try record("move \(dx) \(dy)") }
    func movePointer(toDisplay display: UInt32, x: Double, y: Double) throws(RemoteError) { try record("moveTo \(display) \(x) \(y)") }
    func mouseButton(_ button: MouseButton, _ action: ButtonAction) throws(RemoteError) { try record("\(button) \(action)") }
    func scroll(dx: Double, dy: Double) throws(RemoteError) { try record("scroll \(dx) \(dy)") }
    func key(code: UInt16, modifiers: KeyModifiers) throws(RemoteError) { try record("key \(code) \(modifiers.rawValue)") }
    func type(_ text: String) throws(RemoteError) { try record("type \(text)") }
    func launch(bundleID: String) throws(RemoteError) { try record("launch \(bundleID)") }
    func activate(bundleID: String) throws(RemoteError) { try record("activate \(bundleID)") }
    func lockScreen() throws(RemoteError) { try record("lock") }
    func sleep() throws(RemoteError) { try record("sleep") }
    func displaySleep() throws(RemoteError) { try record("displaySleep") }
    func brightness(up: Bool) throws(RemoteError) { try record("brightness \(up)") }
}

@MainActor
@Suite("Command router")
struct RouterTests {
    let engines = RecordingEngines()
    var router: CommandRouter { CommandRouter(media: engines, audio: engines, input: engines, apps: engines, system: engines) }

    @Test("Each command reaches exactly one engine call")
    func dispatch() {
        let router = router
        for command in ProtocolTests.allCommands {
            _ = router.handle(CommandEnvelope(command: command))
        }
        #expect(engines.calls.count == ProtocolTests.allCommands.count)
        #expect(engines.calls.first == "playPause")
        #expect(engines.calls.contains("launch com.spotify.client"))
        #expect(engines.calls.contains("right click"))
    }

    @Test("Invalid commands are rejected before reaching an engine")
    func validation() {
        let response = router.handle(CommandEnvelope(command: .setVolume(7)))
        #expect(response?.error?.code == .invalidCommand)
        #expect(engines.calls.isEmpty)
    }

    @Test("Engine errors are reported back")
    func engineError() {
        engines.failure = RemoteError(.permissionDenied, "Grant Accessibility")
        let response = router.handle(CommandEnvelope(command: .playPause))
        #expect(response?.error == RemoteError(.permissionDenied, "Grant Accessibility"))
    }

    @Test("A resent command is acknowledged but not executed twice")
    func dedupe() {
        let router = router
        let envelope = CommandEnvelope(command: .toggleMute)
        #expect(router.handle(envelope)?.succeeded == true)
        #expect(router.handle(envelope)?.succeeded == true)
        #expect(engines.calls == ["toggleMute"])
    }

    @Test("Fire-and-forget commands produce no response")
    func noResponse() {
        #expect(router.handle(CommandEnvelope(command: .movePointer(dx: 1, dy: 2))) == nil)
        #expect(engines.calls == ["move 1.0 2.0"])
    }

    @Test("The deduplicator forgets the oldest IDs beyond capacity")
    func capacity() {
        var dedupe = CommandDeduplicator(capacity: 2)
        let a = UUID(), b = UUID(), c = UUID()
        let results = [a, b, c, c, a].map { dedupe.isDuplicate($0) }
        // The repeated c is caught; a was evicted once c pushed the window past capacity.
        #expect(results == [false, false, false, true, false])
    }
}
