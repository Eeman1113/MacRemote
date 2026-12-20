import AppKit
import MacRemoteKit

/// Lock, sleep, display sleep and brightness. Only fixed actions — nothing here takes a command string from the phone.
@MainActor
final class MacSystemEngine: SystemEngine {
    func lockScreen() throws(RemoteError) {
        // ⌃⌘Q is the system-wide Lock Screen shortcut.
        try EventPoster.postKey(MacKeyCode.ansi["q"]!, modifiers: [.control, .command])
    }

    func sleep() throws(RemoteError) {
        Task {
            _ = try? await ScriptRunner.shared.run(#"tell application id "com.apple.systemevents" to sleep"#)
        }
    }

    func displaySleep() throws(RemoteError) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        do {
            try process.run()
        } catch {
            throw RemoteError(.failed, "Couldn’t put the display to sleep.")
        }
    }

    /// Best effort: posts the hardware brightness keys. Works on built-in displays on most Macs, not on most external monitors.
    func brightness(up: Bool) throws(RemoteError) {
        try EventPoster.postSystemKey(up ? .brightnessUp : .brightnessDown)
    }
}
