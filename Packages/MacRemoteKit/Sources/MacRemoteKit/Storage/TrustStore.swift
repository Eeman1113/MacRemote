import Foundation
import Security

/// Persists paired peers. The Keychain implementation is used in the apps; the in-memory one in tests.
public protocol TrustStore: AnyObject {
    func all() -> [PairedPeer]
    func peer(id: UUID) -> PairedPeer?
    func save(_ peer: PairedPeer) throws
    func remove(id: UUID) throws
}

public final class InMemoryTrustStore: TrustStore {
    private var peers: [UUID: PairedPeer] = [:]
    public init(_ peers: [PairedPeer] = []) {
        for peer in peers { self.peers[peer.id] = peer }
    }
    public func all() -> [PairedPeer] { peers.values.sorted { $0.pairedAt < $1.pairedAt } }
    public func peer(id: UUID) -> PairedPeer? { peers[id] }
    public func save(_ peer: PairedPeer) throws { peers[peer.id] = peer }
    public func remove(id: UUID) throws { peers[id] = nil }
}

/// Stores each peer as a generic-password item (account = peer UUID) that never leaves this device.
public final class KeychainTrustStore: TrustStore {
    public struct KeychainError: Error, CustomStringConvertible {
        public let status: OSStatus
        public var description: String {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
        }
    }

    private let service: String
    private var useDataProtectionKeychain = true

    /// - Parameter service: e.g. `com.eeman1113.macremote.trusted-macs`.
    public init(service: String) {
        self.service = service
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        #if os(macOS)
        // The data-protection keychain needs a signed app with a keychain entitlement; unsigned local
        // builds fall back to the login keychain.
        if useDataProtectionKeychain { query[kSecUseDataProtectionKeychain as String] = true }
        #endif
        return query
    }

    /// Runs `body`, retrying once against the login keychain if the data-protection keychain is unavailable.
    private func withFallback<T>(_ body: () -> (OSStatus, T)) -> (OSStatus, T) {
        let result = body()
        #if os(macOS)
        if result.0 == errSecMissingEntitlement, useDataProtectionKeychain {
            useDataProtectionKeychain = false
            return body()
        }
        #endif
        return result
    }

    public func all() -> [PairedPeer] {
        // The macOS file keychain rejects returning data for multiple items (errSecParam),
        // so list the accounts first and then read each item.
        let (status, items): (OSStatus, [[String: Any]]) = withFallback {
            var query = baseQuery()
            query[kSecMatchLimit as String] = kSecMatchLimitAll
            query[kSecReturnAttributes as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? [[String: Any]] ?? [])
        }
        guard status == errSecSuccess else { return [] }
        return items
            .compactMap { ($0[kSecAttrAccount as String] as? String).flatMap(UUID.init(uuidString:)).flatMap(peer(id:)) }
            .sorted { $0.pairedAt < $1.pairedAt }
    }

    public func peer(id: UUID) -> PairedPeer? {
        let (status, data): (OSStatus, Data?) = withFallback {
            var query = baseQuery()
            query[kSecAttrAccount as String] = id.uuidString
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        }
        guard status == errSecSuccess, let data else { return nil }
        return try? WireCoding.decode(PairedPeer.self, from: data)
    }

    public func save(_ peer: PairedPeer) throws {
        let data = try WireCoding.encode(peer)
        let (status, _): (OSStatus, Void) = withFallback {
            var query = baseQuery()
            query[kSecAttrAccount as String] = peer.id.uuidString
            SecItemDelete(query as CFDictionary)
            query[kSecValueData as String] = data
            query[kSecAttrLabel as String] = "MacRemote: \(peer.name)"
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            query[kSecAttrSynchronizable as String] = false
            return (SecItemAdd(query as CFDictionary, nil), ())
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func remove(id: UUID) throws {
        let (status, _): (OSStatus, Void) = withFallback {
            var query = baseQuery()
            query[kSecAttrAccount as String] = id.uuidString
            return (SecItemDelete(query as CFDictionary), ())
        }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
