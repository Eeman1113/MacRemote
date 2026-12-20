import Foundation

/// Length-prefixed framing: a 4-byte big-endian length followed by that many payload bytes.
public enum FrameCodec {
    public enum FrameError: Error, Equatable {
        case frameTooLarge(Int)
    }

    public static func encode(_ payload: Data) throws -> Data {
        guard payload.count <= ProtocolInfo.maxFrameSize else { throw FrameError.frameTooLarge(payload.count) }
        var length = UInt32(payload.count).bigEndian
        return Data(bytes: &length, count: 4) + payload
    }
}

/// Incrementally reassembles frames from a byte stream.
public struct FrameDecoder: Sendable {
    private var buffer = Data()
    private let maxFrameSize: Int

    public init(maxFrameSize: Int = ProtocolInfo.maxFrameSize) {
        self.maxFrameSize = maxFrameSize
    }

    /// Appends received bytes and returns every complete frame now available.
    public mutating func append(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let start = buffer.startIndex
            let length = buffer[start..<start + 4].reduce(0) { ($0 << 8) | Int($1) }
            guard length <= maxFrameSize else { throw FrameCodec.FrameError.frameTooLarge(length) }
            guard buffer.count >= 4 + length else { break }
            frames.append(Data(buffer[start + 4..<start + 4 + length]))
            buffer = Data(buffer[(start + 4 + length)...])
        }
        return frames
    }
}
