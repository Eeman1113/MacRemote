import Foundation

/// A typed, user-presentable error that crosses the wire in command responses.
public struct RemoteError: Error, Codable, Equatable, Sendable {
    public enum Code: String, Codable, Sendable {
        /// The payload failed validation.
        case invalidCommand
        /// A macOS permission (Accessibility, Automation) is missing.
        case permissionDenied
        /// The host cannot perform this on this Mac (e.g. no adapter for the active player).
        case unsupported
        /// Blocked by host policy (e.g. app not on the launch allowlist).
        case notAllowed
        /// The operation was attempted and failed.
        case failed
    }

    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }
}

extension RemoteError: LocalizedError {
    public var errorDescription: String? { message }
}
