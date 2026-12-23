import Foundation

/// One encoded H.264 frame, as produced by `WindowVideoEncoder` and consumed by `WindowVideoDecoder`.
public struct WindowVideoFrame: Equatable, Sendable {
    public var streamID: UInt32
    public var sequence: UInt32
    /// Host monotonic clock, microseconds. Echoed back in acks to measure latency.
    public var captureTime: UInt64
    public var width: Int
    public var height: Int
    public var isKeyframe: Bool
    /// SPS and PPS NAL units (without start codes). Present on keyframes.
    public var parameterSets: [Data]
    /// AVCC sample data: NAL units each prefixed with a 4-byte big-endian length.
    public var avcc: Data

    public init(streamID: UInt32, sequence: UInt32, captureTime: UInt64, width: Int, height: Int, isKeyframe: Bool,
                parameterSets: [Data], avcc: Data) {
        self.streamID = streamID
        self.sequence = sequence
        self.captureTime = captureTime
        self.width = width
        self.height = height
        self.isKeyframe = isKeyframe
        self.parameterSets = parameterSets
        self.avcc = avcc
    }
}

/// Binary wire format for video, carried inside the encrypted session (never as JSON).
///
/// A decrypted session payload whose first byte is `marker` is a video fragment; JSON messages always start
/// with `{`. Frames larger than `maxFragmentPayload` are split so every sealed frame stays under
/// `ProtocolInfo.maxFrameSize`. All integers are big-endian.
///
/// ```
/// off size field
///  0   1   marker (0x01)
///  1   1   packet version (1)
///  2   1   flags: bit 0 = keyframe
///  3   1   reserved (0)
///  4   4   stream ID
///  8   4   sequence
/// 12   8   capture time (µs)
/// 20   2   width
/// 22   2   height
/// 24   2   fragment index
/// 26   2   fragment count
/// 28   4   total payload length
/// 32   …   fragment bytes
/// ```
/// The reassembled payload is: u8 parameter-set count, then each set as u16 length + bytes, then AVCC data.
public enum WindowVideoPacket {
    public static let marker: UInt8 = 0x01
    public static let version: UInt8 = 1
    public static let headerLength = 32
    /// Leaves room for the header and the cipher tag inside `ProtocolInfo.maxFrameSize`.
    public static let maxFragmentPayload = 256 * 1024
    /// Upper bound for one reassembled frame (a 4K keyframe at very high quality is a few MB).
    public static let maxFramePayload = 16 * 1024 * 1024

    public enum PacketError: Error, Equatable {
        case tooShort
        case badMarker
        case unsupportedVersion(UInt8)
        case badFragment
        case tooLarge
        case malformedPayload
    }

    /// Whether a decrypted session payload is a video fragment rather than a JSON message.
    public static func isVideo(_ payload: Data) -> Bool {
        payload.first == marker
    }

    // MARK: Encoding

    /// Serialises a frame into one or more fragments, each ready to be sealed and sent.
    public static func fragments(for frame: WindowVideoFrame, maxFragmentPayload: Int = maxFragmentPayload) throws -> [Data] {
        var payload = Data()
        guard frame.parameterSets.count <= 255 else { throw PacketError.malformedPayload }
        payload.append(UInt8(frame.parameterSets.count))
        for set in frame.parameterSets {
            guard set.count <= Int(UInt16.max) else { throw PacketError.malformedPayload }
            payload.appendBE(UInt16(set.count))
            payload.append(set)
        }
        payload.append(frame.avcc)
        guard payload.count <= maxFramePayload, frame.width <= Int(UInt16.max), frame.height <= Int(UInt16.max) else {
            throw PacketError.tooLarge
        }

        let count = max(1, (payload.count + maxFragmentPayload - 1) / maxFragmentPayload)
        guard count <= Int(UInt16.max) else { throw PacketError.tooLarge }
        var result: [Data] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let start = index * maxFragmentPayload
            let end = min(start + maxFragmentPayload, payload.count)
            var packet = Data(capacity: headerLength + end - start)
            packet.append(marker)
            packet.append(version)
            packet.append(frame.isKeyframe ? 1 : 0)
            packet.append(0)
            packet.appendBE(frame.streamID)
            packet.appendBE(frame.sequence)
            packet.appendBE(frame.captureTime)
            packet.appendBE(UInt16(frame.width))
            packet.appendBE(UInt16(frame.height))
            packet.appendBE(UInt16(index))
            packet.appendBE(UInt16(count))
            packet.appendBE(UInt32(payload.count))
            packet.append(payload[payload.startIndex + start..<payload.startIndex + end])
            result.append(packet)
        }
        return result
    }

    // MARK: Decoding

    struct Header: Equatable {
        var isKeyframe: Bool
        var streamID: UInt32
        var sequence: UInt32
        var captureTime: UInt64
        var width: Int
        var height: Int
        var fragmentIndex: Int
        var fragmentCount: Int
        var totalLength: Int
    }

    static func header(of packet: Data) throws -> Header {
        guard packet.count >= headerLength else { throw PacketError.tooShort }
        var reader = ByteReader(packet)
        guard try reader.u8() == marker else { throw PacketError.badMarker }
        let packetVersion = try reader.u8()
        guard packetVersion == version else { throw PacketError.unsupportedVersion(packetVersion) }
        let flags = try reader.u8()
        _ = try reader.u8()
        let header = Header(isKeyframe: flags & 1 != 0, streamID: try reader.u32(), sequence: try reader.u32(),
                            captureTime: try reader.u64(), width: Int(try reader.u16()), height: Int(try reader.u16()),
                            fragmentIndex: Int(try reader.u16()), fragmentCount: Int(try reader.u16()),
                            totalLength: Int(try reader.u32()))
        guard header.fragmentCount > 0, header.fragmentIndex < header.fragmentCount else { throw PacketError.badFragment }
        guard header.totalLength <= maxFramePayload else { throw PacketError.tooLarge }
        return header
    }

    static func decodePayload(_ payload: Data, header: Header) throws -> WindowVideoFrame {
        var reader = ByteReader(payload)
        let setCount = Int(try reader.u8())
        var sets: [Data] = []
        for _ in 0..<setCount {
            let length = Int(try reader.u16())
            sets.append(try reader.bytes(length))
        }
        let avcc = reader.remaining()
        guard Self.isValidAVCC(avcc) else { throw PacketError.malformedPayload }
        return WindowVideoFrame(streamID: header.streamID, sequence: header.sequence, captureTime: header.captureTime,
                                width: header.width, height: header.height, isKeyframe: header.isKeyframe,
                                parameterSets: sets, avcc: avcc)
    }

    /// Every NAL length must fit exactly inside the sample; a corrupt sample never reaches the decoder.
    static func isValidAVCC(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        var index = data.startIndex
        while index < data.endIndex {
            guard data.endIndex - index >= 4 else { return false }
            let length = data[index..<index + 4].reduce(0) { ($0 << 8) | Int($1) }
            index += 4
            guard length > 0, data.endIndex - index >= length else { return false }
            index += length
        }
        return true
    }
}

/// Reassembles fragments into frames. Keeps at most one partial frame, so memory stays bounded.
public struct WindowVideoReassembler: Sendable {
    private var current: (header: WindowVideoPacket.Header, buffer: Data, received: Int)?
    /// Frames abandoned because a newer frame started before they completed.
    public private(set) var abandonedFrames = 0

    public init() {}

    /// Feeds one fragment; returns the frame once all of its fragments have arrived.
    public mutating func append(_ packet: Data) throws -> WindowVideoFrame? {
        let header = try WindowVideoPacket.header(of: packet)
        let body = packet.dropFirst(WindowVideoPacket.headerLength)

        if header.fragmentCount == 1 {
            guard body.count == header.totalLength else { throw WindowVideoPacket.PacketError.badFragment }
            if current != nil { abandonedFrames += 1; current = nil }
            return try WindowVideoPacket.decodePayload(Data(body), header: header)
        }

        if let existing = current,
           existing.header.streamID != header.streamID || existing.header.sequence != header.sequence {
            abandonedFrames += 1
            current = nil
        }
        if current == nil {
            // A frame can only be joined from its first fragment.
            guard header.fragmentIndex == 0 else { return nil }
            current = (header, Data(capacity: header.totalLength), 0)
        }
        guard var state = current, header.fragmentIndex == state.received,
              header.fragmentCount == state.header.fragmentCount, header.totalLength == state.header.totalLength,
              state.buffer.count + body.count <= header.totalLength else {
            current = nil
            throw WindowVideoPacket.PacketError.badFragment
        }
        state.buffer.append(body)
        state.received += 1
        if state.received == state.header.fragmentCount {
            current = nil
            guard state.buffer.count == state.header.totalLength else { throw WindowVideoPacket.PacketError.badFragment }
            return try WindowVideoPacket.decodePayload(state.buffer, header: state.header)
        }
        current = state
        return nil
    }

    public mutating func reset() {
        current = nil
    }
}

// MARK: - Byte helpers

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

struct ByteReader {
    private let data: Data
    private var index: Data.Index

    init(_ data: Data) {
        self.data = data
        index = data.startIndex
    }

    private mutating func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard data.endIndex - index >= size else { throw WindowVideoPacket.PacketError.tooShort }
        let value = data[index..<index + size].reduce(T(0)) { ($0 << 8) | T($1) }
        index += size
        return value
    }

    mutating func u8() throws -> UInt8 { try read(UInt8.self) }
    mutating func u16() throws -> UInt16 { try read(UInt16.self) }
    mutating func u32() throws -> UInt32 { try read(UInt32.self) }
    mutating func u64() throws -> UInt64 { try read(UInt64.self) }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, data.endIndex - index >= count else { throw WindowVideoPacket.PacketError.tooShort }
        defer { index += count }
        return Data(data[index..<index + count])
    }

    func remaining() -> Data {
        Data(data[index...])
    }
}
