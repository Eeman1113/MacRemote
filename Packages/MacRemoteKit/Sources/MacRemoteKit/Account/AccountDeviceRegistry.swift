import Foundation

/// A MacRemote installation registered to the user's Apple Account.
public struct RegisteredDevice: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var displayName: String
    public var platform: String
    public var publicKey: Data
    public var protocolVersion: Int
    public var lastSeen: Date?
}

public enum AccountRegistryStatus: Equatable, Sendable {
    case available
    case unavailable(String)
}

/// Seam for same-Apple-Account discovery (see docs/ARCHITECTURE.md → “Same-account discovery”).
///
/// The planned implementation is a CloudKit private-database registry. It needs an iCloud container,
/// entitlements and a paid developer team, so the apps ship with `UnavailableAccountRegistry` and rely on
/// Bonjour discovery plus code-confirmed pairing. Live control traffic never goes through this registry.
public protocol AccountDeviceRegistry: Sendable {
    func status() async -> AccountRegistryStatus
    func registeredDevices() async throws -> [RegisteredDevice]
    func register(_ device: RegisteredDevice) async throws
    func unregister(id: UUID) async throws
}

public struct UnavailableAccountRegistry: AccountDeviceRegistry {
    public init() {}
    public func status() async -> AccountRegistryStatus {
        .unavailable("Same-account discovery isn’t configured in this build. Pair with the 6-digit code instead.")
    }
    public func registeredDevices() async throws -> [RegisteredDevice] { [] }
    public func register(_ device: RegisteredDevice) async throws {}
    public func unregister(id: UUID) async throws {}
}
