import Foundation

/// Constants shared by the iPhone controller and the Mac host.
public enum ProtocolInfo {
    /// Wire protocol version. Bump on any incompatible change to handshake or message schemas.
    public static let version = 1
    /// Bonjour service type advertised by the Mac host.
    public static let bonjourServiceType = "_macremote._tcp"
    /// TXT record key carrying the host's stable identifier.
    public static let txtHostIDKey = "id"
    /// TXT record key carrying the host's protocol version.
    public static let txtVersionKey = "v"
    /// Fixed TCP port the host listens on, so phones can reach it by address (e.g. over Tailscale)
    /// where Bonjour doesn't work. The host falls back to an ephemeral port if this one is taken.
    public static let defaultPort: UInt16 = 52555
    /// Hard upper bound for a single frame (artwork is the largest payload).
    public static let maxFrameSize = 1 << 20
    /// Upper bound for text sent in a single `keyboard.text` command.
    public static let maxTextLength = 1_000
}
