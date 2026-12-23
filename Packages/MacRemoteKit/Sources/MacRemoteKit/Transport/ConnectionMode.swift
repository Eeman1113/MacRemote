import Foundation

/// How the phone and Mac find and reach each other.
///
/// "Direct" is AWDL (Apple Wireless Direct Link): device-to-device Wi-Fi with no router, the same link AirDrop,
/// Sidecar and Universal Control use. Using it constantly keeps that link busy and makes AirDrop fail, so
/// Automatic only falls back to it when the Mac can't be found on the shared network.
public enum ConnectionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Shared Wi-Fi first; direct Wi-Fi only if the Mac isn't found on the network.
    case automatic
    /// Never use direct Wi-Fi. Keeps AirDrop completely free.
    case wifiOnly
    /// Always allow direct Wi-Fi (works without any shared network).
    case direct

    public static let defaultsKey = "connectionMode"
    /// How long Automatic waits for the Mac on the shared network before trying direct Wi-Fi.
    public static let fallbackDelay: Duration = .seconds(4)

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "Automatic"
        case .wifiOnly: "Wi-Fi Only"
        case .direct: "Direct Wi-Fi"
        }
    }

    public var detail: String {
        switch self {
        case .automatic: "Uses your Wi-Fi network, and connects directly only when the other device isn’t on it. AirDrop keeps working at home."
        case .wifiOnly: "Both devices must be on the same Wi-Fi network. Best for AirDrop."
        case .direct: "Always allows a direct Wi-Fi link, even with no network. Can make AirDrop unreliable."
        }
    }

    /// Stored choice; Automatic when nothing has been chosen.
    public static func stored(in defaults: UserDefaults = .standard) -> ConnectionMode {
        defaults.string(forKey: defaultsKey).flatMap(ConnectionMode.init(rawValue:)) ?? .automatic
    }

    /// Whether the Mac should also advertise and accept on direct Wi-Fi (so Automatic phones can fall back).
    public var hostAllowsDirect: Bool { self != .wifiOnly }
}
