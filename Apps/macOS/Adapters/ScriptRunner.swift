import Foundation

/// Runs AppleScript off the main thread. `NSAppleScript` isn't thread-safe, so every script runs on one serial queue.
nonisolated final class ScriptRunner: @unchecked Sendable {
    static let shared = ScriptRunner()

    enum ScriptError: Error, LocalizedError {
        case compile(String)
        case execution(code: Int, message: String)

        var errorDescription: String? {
            switch self {
            case .compile(let message): "Script didn’t compile: \(message)"
            case .execution(let code, let message): "\(message) (\(code))"
            }
        }

        /// errAEEventNotPermitted: the user hasn't allowed MacRemote Host to control that app.
        var isPermissionDenied: Bool {
            if case .execution(-1743, _) = self { true } else { false }
        }

        /// The browser's "Allow JavaScript from Apple Events" setting is off (Chrome: View › Developer; Safari: Develop menu).
        var isBrowserJavaScriptDisabled: Bool {
            guard case .execution(_, let message) = self else { return false }
            return message.localizedCaseInsensitiveContains("JavaScript") &&
                (message.localizedCaseInsensitiveContains("turned off") || message.localizedCaseInsensitiveContains("Allow JavaScript"))
        }
    }

    private let queue = DispatchQueue(label: "com.eeman1113.macremote.applescript", qos: .userInitiated)
    private var compiled: [String: NSAppleScript] = [:]

    func run(_ source: String) async throws -> NSAppleEventDescriptor {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.runSync(source) })
            }
        }
    }

    private func runSync(_ source: String) throws -> NSAppleEventDescriptor {
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let created = NSAppleScript(source: source) else { throw ScriptError.compile("invalid source") }
            var error: NSDictionary?
            guard created.compileAndReturnError(&error) else {
                throw ScriptError.compile(error?[NSAppleScript.errorMessage] as? String ?? "unknown")
            }
            compiled[source] = created
            script = created
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            throw ScriptError.execution(code: error[NSAppleScript.errorNumber] as? Int ?? 0,
                                        message: error[NSAppleScript.errorMessage] as? String ?? "AppleScript error")
        }
        return result
    }
}
