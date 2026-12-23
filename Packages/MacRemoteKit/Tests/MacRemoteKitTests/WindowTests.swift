import CoreMedia
import CoreVideo
import Foundation
import Network
import Testing
@testable import MacRemoteKit

@Suite("Window protocol")
struct WindowProtocolTests {
    static let display = WindowDisplay(id: 1, name: "Built-in Retina Display", pointWidth: 1512, pointHeight: 982,
                                       pixelWidth: 3024, pixelHeight: 1964, isMain: true)

    @Test("Window messages round-trip through the wire format")
    func roundTrip() throws {
        let messages: [WireMessage] = [
            .window(.start(WindowStartRequest(displayID: 7, maxLongEdge: 4096, maxShortEdge: 2304))),
            .window(.stop),
            .window(.selectDisplay(2)),
            .window(.viewport(WindowViewport(zoom: 2.5, viewerLongEdgePixels: 2556))),
            .window(.requestKeyframe(streamID: 4)),
            .window(.ack(WindowFrameAck(streamID: 4, sequence: 99, captureTime: 123_456_789, decodeMilliseconds: 3.5))),
            .windowEvent(.displays([Self.display])),
            .windowEvent(.configured(WindowStreamInfo(streamID: 4, display: Self.display, width: 1920, height: 1246,
                                                      framesPerSecond: 30, bitrate: 6_000_000, mode: "overview"))),
            .windowEvent(.stats(WindowStreamStats(captureFPS: 29.5, encodeFPS: 29.4, bitrate: 6_000_000, estimatedBandwidth: 5_800_000,
                                                  latencyMilliseconds: 41, skippedFrames: 2, width: 1920, height: 1246, framesPerSecond: 30))),
            .windowEvent(.paused("Mac is asleep")),
            .windowEvent(.stopped(.requested)),
            .windowEvent(.stopped(.stoppedOnMac)),
            .windowEvent(.error(WindowError(.permissionDenied, "Allow Screen Recording"))),
        ]
        for message in messages {
            #expect(try WireCoding.decode(WireMessage.self, from: WireCoding.encode(message)) == message)
        }
    }

    @Test("Older host state without Window fields still decodes, and feature checks are safe")
    func compatibility() throws {
        let legacy = #"{"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        let state = try WireCoding.decode(HostState.self, from: Data(legacy.utf8))
        #expect(state.features == nil)
        #expect(state.permissions.canCaptureScreen == nil)
        #expect(!state.supports(HostFeature.window))
        let modern = HostState(hostName: "Mac", permissions: HostPermissions(canPostEvents: true, canCaptureScreen: false),
                               features: [HostFeature.window])
        #expect(try WireCoding.decode(HostState.self, from: WireCoding.encode(modern)).supports(HostFeature.window))
    }

    @Test("Unknown Window message types are rejected")
    func unknown() {
        #expect(throws: DecodingError.self) {
            try WireCoding.decode(WireMessage.self, from: Data(#"{"type":"window","body":{"type":"record"}}"#.utf8))
        }
    }
}

@Suite("Window video packets")
struct WindowPacketTests {
    static func frame(size: Int, keyframe: Bool = true, sequence: UInt32 = 5) -> WindowVideoFrame {
        // A well-formed AVCC sample: NAL units with 4-byte lengths.
        var avcc = Data()
        var remaining = size
        var nal: UInt8 = 0
        while remaining > 0 {
            let length = min(remaining, 50_000)
            avcc.appendBE(UInt32(length))
            avcc.append(Data(repeating: nal, count: length))
            remaining -= length
            nal &+= 1
        }
        return WindowVideoFrame(streamID: 3, sequence: sequence, captureTime: 987_654_321, width: 1920, height: 1080, isKeyframe: keyframe,
                                parameterSets: keyframe ? [Data([0x67, 1, 2, 3]), Data([0x68, 4, 5])] : [], avcc: avcc)
    }

    @Test("Small and large frames survive fragmentation and reassembly", arguments: [100, 255_000, 1_200_000])
    func roundTrip(size: Int) throws {
        let original = Self.frame(size: size)
        let packets = try WindowVideoPacket.fragments(for: original)
        #expect(packets.allSatisfy { $0.count <= WindowVideoPacket.headerLength + WindowVideoPacket.maxFragmentPayload })
        #expect(packets.allSatisfy(WindowVideoPacket.isVideo))
        var reassembler = WindowVideoReassembler()
        var output: [WindowVideoFrame] = []
        for packet in packets {
            if let frame = try reassembler.append(packet) { output.append(frame) }
        }
        #expect(output == [original])
    }

    @Test("Fragments always fit in one sealed session frame")
    func fitsSessionFrame() {
        #expect(WindowVideoPacket.headerLength + WindowVideoPacket.maxFragmentPayload + 16 < ProtocolInfo.maxFrameSize)
    }

    @Test("JSON messages are never mistaken for video")
    func discrimination() throws {
        let json = try WireCoding.encode(WireMessage.ping(1))
        #expect(!WindowVideoPacket.isVideo(json))
    }

    @Test("A newer frame abandons an incomplete one instead of buffering both")
    func abandon() throws {
        let first = try WindowVideoPacket.fragments(for: Self.frame(size: 600_000, sequence: 1), maxFragmentPayload: 256 * 1024)
        let second = try WindowVideoPacket.fragments(for: Self.frame(size: 100, sequence: 2))
        var reassembler = WindowVideoReassembler()
        #expect(try reassembler.append(first[0]) == nil)
        let frame = try reassembler.append(second[0])
        #expect(frame?.sequence == 2)
        #expect(reassembler.abandonedFrames == 1)
        // The rest of the abandoned frame is ignored (it can't be joined mid-way).
        #expect(try reassembler.append(first[1]) == nil)
    }

    @Test("Malformed packets are rejected")
    func malformed() throws {
        var reassembler = WindowVideoReassembler()
        #expect(throws: WindowVideoPacket.PacketError.tooShort) { try reassembler.append(Data([0x01, 1, 0])) }
        var packet = try WindowVideoPacket.fragments(for: Self.frame(size: 100))[0]
        packet[1] = 9
        #expect(throws: WindowVideoPacket.PacketError.unsupportedVersion(9)) { try reassembler.append(packet) }

        // A NAL length that runs past the end of the sample must never reach the decoder.
        var bad = Self.frame(size: 100)
        bad.avcc = Data([0, 0, 0, 200, 1, 2, 3])
        let badPacket = try WindowVideoPacket.fragments(for: bad)[0]
        #expect(throws: WindowVideoPacket.PacketError.malformedPayload) { try reassembler.append(badPacket) }

        // Oversized total length is refused before allocating.
        var huge = try WindowVideoPacket.fragments(for: Self.frame(size: 100))[0]
        huge.replaceSubrange(28..<32, with: [0x7F, 0xFF, 0xFF, 0xFF])
        #expect(throws: WindowVideoPacket.PacketError.tooLarge) { try reassembler.append(huge) }
    }
}

@Suite("Adaptive streaming")
struct AdaptiveStreamTests {
    static let retina = AdaptiveStreamController.Limits(displayPixelWidth: 3024, displayPixelHeight: 1964,
                                                        maxLongEdge: 4096, maxShortEdge: 2304)

    /// Simulates `seconds` of streaming at `fps` with the given per-frame latency and skip pattern.
    static func run(_ controller: inout AdaptiveStreamController, from start: Double, seconds: Int, latency: Double,
                    skipEvery: Int? = nil, ackedFraction: Double = 1) -> Double {
        var now = start
        var sequence: UInt32 = UInt32(start * 100)
        for _ in 0..<seconds {
            for frame in 0..<30 {
                now += 1.0 / 30
                if let skipEvery, frame % skipEvery == 0 {
                    controller.recordSkipped()
                    continue
                }
                sequence &+= 1
                controller.recordSent(sequence: sequence, bytes: 20_000, now: now)
                if Double(frame) / 30 < ackedFraction {
                    controller.recordAck(sequence: sequence, latencyMilliseconds: latency, now: now)
                }
            }
            controller.evaluate(now: now)
        }
        return now
    }

    @Test("Overview stays near the phone's resolution; zooming in switches to native pixels")
    func zoomAware() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        controller.setViewport(zoom: 1, viewerLongEdgePixels: 1179)
        let overview = controller.target()
        #expect(overview.mode == .overview)
        #expect(overview.width < 3024 && overview.width >= 1280)
        #expect(overview.framesPerSecond == 30)

        controller.setViewport(zoom: 3, viewerLongEdgePixels: 1179)
        let detail = controller.target()
        #expect(detail.mode == .detail)
        #expect(detail.width == 3024 && detail.height == 1964, "Detail mode streams the display's real pixels")
        #expect(detail.framesPerSecond < overview.framesPerSecond, "Detail trades motion for sharpness")
    }

    @Test("Small viewer-size changes don't change the overview resolution")
    func overviewSteps() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        var widths: Set<Int> = []
        for viewer in stride(from: 1150, through: 1270, by: 10) {
            controller.setViewport(zoom: 1, viewerLongEdgePixels: viewer)
            widths.insert(controller.target().width)
        }
        #expect(widths.count == 1)
    }

    @Test("Decoder and encoder limits are respected and dimensions stay even")
    func limits() {
        var controller = AdaptiveStreamController(
            limits: .init(displayPixelWidth: 5120, displayPixelHeight: 2880, maxLongEdge: 1920, maxShortEdge: 1080), now: 0)
        controller.setViewport(zoom: 4, viewerLongEdgePixels: 2000)
        let target = controller.target()
        #expect(target.width <= 1920 && target.height <= 1080)
        #expect(target.width % 2 == 0 && target.height % 2 == 0)
    }

    @Test("Nonsense decoder limits from a phone still give a size the encoder accepts", arguments: [(0, 0), (-50, 10), (1, 1), (Int.max, Int.max)])
    func hostileLimits(long: Int, short: Int) throws {
        var controller = AdaptiveStreamController(
            limits: .init(displayPixelWidth: 2880, displayPixelHeight: 1800, maxLongEdge: long, maxShortEdge: short), now: 0)
        for zoom in [1.0, 4.0] {
            controller.setViewport(zoom: zoom, viewerLongEdgePixels: 1179)
            let target = controller.target()
            #expect(target.width >= 16 && target.height >= 16 && target.width <= 4096 && target.height <= 4096)
            #expect(target.width % 2 == 0 && target.height % 2 == 0)
            #expect(target.bitrate >= AdaptiveStreamController.minBitrate && target.framesPerSecond > 0)
        }
    }

    @Test("Congestion cuts bitrate quickly; calm restores it gradually")
    func aimd() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        var now = Self.run(&controller, from: 0, seconds: 4, latency: 40)
        let healthy = controller.target().bitrate

        now = Self.run(&controller, from: now, seconds: 3, latency: 600)
        let congested = controller.target().bitrate
        #expect(congested <= healthy * 7 / 10, "Three congested seconds cut the bitrate by at least 30%")

        let afterOneCalmSecond = { () -> Int in
            var copy = controller
            _ = Self.run(&copy, from: now, seconds: 1, latency: 40)
            return copy.target().bitrate
        }()
        #expect(afterOneCalmSecond <= congested * 12 / 10, "One calm second must not snap back (hysteresis)")

        now = Self.run(&controller, from: now, seconds: 20, latency: 40)
        #expect(controller.target().bitrate == healthy, "Sustained calm recovers fully")
    }

    @Test("Frames that are never acked stop blocking after a short time")
    func staleInFlight() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        for sequence in 0..<UInt32(AdaptiveStreamController.maxFramesInFlight) {
            controller.recordSent(sequence: sequence, bytes: 10_000, now: 0)
        }
        #expect(!controller.canSendFrame(socketBacklog: 0))
        controller.evaluate(now: 2)
        #expect(controller.canSendFrame(socketBacklog: 0), "Lost acks (e.g. frames dropped awaiting a keyframe) can't freeze the stream")
    }

    @Test("Zoom near the detail threshold doesn't flip modes")
    func zoomHysteresis() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        controller.setViewport(zoom: 1.65, viewerLongEdgePixels: 1179)
        #expect(controller.mode == .detail)
        controller.setViewport(zoom: 1.5, viewerLongEdgePixels: 1179)
        #expect(controller.mode == .detail, "Still above the exit threshold")
        controller.setViewport(zoom: 1.3, viewerLongEdgePixels: 1179)
        #expect(controller.mode == .overview)
        controller.setViewport(zoom: 1.55, viewerLongEdgePixels: 1179)
        #expect(controller.mode == .overview, "Below the entry threshold")
    }

    @Test("Backpressure caps frames in flight")
    func backpressure() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        for sequence in 0..<UInt32(AdaptiveStreamController.maxFramesInFlight) {
            #expect(controller.canSendFrame(socketBacklog: 0))
            controller.recordSent(sequence: sequence, bytes: 10_000, now: 0)
        }
        #expect(!controller.canSendFrame(socketBacklog: 0), "No more frames until the phone acks")
        controller.recordAck(sequence: 0, latencyMilliseconds: 30, now: 0.1)
        #expect(controller.canSendFrame(socketBacklog: 0))
        #expect(!controller.canSendFrame(socketBacklog: 50_000_000), "A full socket also stops sending")
    }

    @Test("Sustained congestion lowers resolution; calm restores it, without oscillating")
    func resolutionLadder() {
        var controller = AdaptiveStreamController(limits: Self.retina, now: 0)
        controller.setViewport(zoom: 3, viewerLongEdgePixels: 1179)
        let full = controller.target().width
        var now = Self.run(&controller, from: 0, seconds: 12, latency: 900, skipEvery: 2, ackedFraction: 0.2)
        let reduced = controller.target().width
        #expect(reduced < full)

        // Alternating good/bad seconds must not bounce the resolution around.
        var widths: Set<Int> = []
        for i in 0..<10 {
            now = Self.run(&controller, from: now, seconds: 1, latency: i.isMultiple(of: 2) ? 40 : 900)
            widths.insert(controller.target().width)
        }
        #expect(widths.count <= 2)

        now = Self.run(&controller, from: now, seconds: 60, latency: 30)
        #expect(controller.target().width > reduced)
    }
}

@Suite("Window video codec", .serialized)
struct WindowCodecTests {
    /// Draws a test pattern with readable fine detail (1-pixel lines) into a 4:2:0 buffer.
    static func pixelBuffer(width: Int, height: Int, phase: Int) -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes as CFDictionary, &created)
        let buffer = created!
        CVPixelBufferLockBaseAddress(buffer, [])
        let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            for x in 0..<width {
                luma[y * lumaStride + x] = ((x + phase) / 2 + y / 8) % 2 == 0 ? 235 : 16
            }
        }
        let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for y in 0..<height / 2 { memset(chroma + y * chromaStride, 128, width) }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    final class Collector: @unchecked Sendable {
        let lock = NSLock()
        var frames: [WindowVideoFrame] = []
        var images: [WindowVideoDecoder.DecodedImage] = []
        var keyframeRequests = 0
        func add(_ frame: WindowVideoFrame) { lock.withLock { frames.append(frame) } }
        func add(_ image: WindowVideoDecoder.DecodedImage) { lock.withLock { images.append(image) } }
        func requestKeyframe() { lock.withLock { keyframeRequests += 1 } }
    }

    @Test("Hardware encode → packets → reassemble → decode round trip")
    func roundTrip() async throws {
        let width = 1280, height = 720
        let encoder = try WindowVideoEncoder(settings: .init(width: width, height: height, framesPerSecond: 30, bitrate: 4_000_000), streamID: 9)
        let collector = Collector()
        encoder.onFrame = { collector.add($0) }
        for index in 0..<20 {
            encoder.encode(Self.pixelBuffer(width: width, height: height, phase: index),
                           presentationTime: CMTime(value: CMTimeValue(index), timescale: 30),
                           captureTime: UInt64(index), forceKeyframe: index == 0)
        }
        encoder.invalidate()
        try await Task.sleep(for: .milliseconds(200))
        let frames = collector.lock.withLock { collector.frames }
        #expect(frames.count == 20)
        #expect(frames.first?.isKeyframe == true)
        #expect(frames.first?.parameterSets.count == 2, "SPS and PPS travel with keyframes")
        #expect(frames.dropFirst().allSatisfy { !$0.isKeyframe }, "No extra keyframes for a steady stream")
        #expect(frames.map(\.sequence) == Array(0..<20))

        let decoder = WindowVideoDecoder()
        decoder.onImage = { collector.add($0) }
        decoder.onNeedsKeyframe = { _ in collector.requestKeyframe() }
        var reassembler = WindowVideoReassembler()
        for frame in frames {
            for packet in try WindowVideoPacket.fragments(for: frame) {
                if let rebuilt = try reassembler.append(packet) { decoder.decode(rebuilt) }
            }
        }
        decoder.reset()
        let images = collector.lock.withLock { collector.images }
        #expect(images.count == 20)
        #expect(images.allSatisfy { CVPixelBufferGetWidth($0.pixelBuffer) == width && CVPixelBufferGetHeight($0.pixelBuffer) == height })
        #expect(collector.lock.withLock { collector.keyframeRequests } == 0)
    }

    @Test("Decoder drops frames after a gap and asks for a keyframe, then recovers")
    func recovery() async throws {
        let encoder = try WindowVideoEncoder(settings: .init(width: 640, height: 360, framesPerSecond: 30, bitrate: 1_000_000), streamID: 1)
        let collector = Collector()
        encoder.onFrame = { collector.add($0) }
        for index in 0..<12 {
            encoder.encode(Self.pixelBuffer(width: 640, height: 360, phase: index), presentationTime: CMTime(value: CMTimeValue(index), timescale: 30),
                           captureTime: 0, forceKeyframe: index == 0 || index == 8)
        }
        encoder.invalidate()
        try await Task.sleep(for: .milliseconds(200))
        let frames = collector.lock.withLock { collector.frames }
        #expect(frames.count == 12)
        #expect(frames[8].isKeyframe)

        let decoder = WindowVideoDecoder()
        decoder.onImage = { collector.add($0) }
        decoder.onNeedsKeyframe = { _ in collector.requestKeyframe() }
        // Lose frame 3: frames 4–7 can't be decoded; the keyframe at 8 recovers.
        for frame in frames where frame.sequence != 3 { decoder.decode(frame) }
        decoder.reset()
        let decoded = collector.lock.withLock { collector.images.map(\.frame.sequence) }
        #expect(decoded == [0, 1, 2, 8, 9, 10, 11])
        #expect(collector.lock.withLock { collector.keyframeRequests } >= 1)
    }

    @Test("A decoder that joins mid-stream waits for a keyframe")
    func joinMidStream() async throws {
        let encoder = try WindowVideoEncoder(settings: .init(width: 640, height: 360, framesPerSecond: 30, bitrate: 1_000_000), streamID: 1)
        let collector = Collector()
        encoder.onFrame = { collector.add($0) }
        for index in 0..<4 {
            encoder.encode(Self.pixelBuffer(width: 640, height: 360, phase: index), presentationTime: CMTime(value: CMTimeValue(index), timescale: 30),
                           captureTime: 0, forceKeyframe: index == 0)
        }
        encoder.invalidate()
        try await Task.sleep(for: .milliseconds(200))
        let decoder = WindowVideoDecoder()
        decoder.onImage = { collector.add($0) }
        decoder.onNeedsKeyframe = { _ in collector.requestKeyframe() }
        for frame in collector.lock.withLock({ collector.frames }).dropFirst() { decoder.decode(frame) }
        decoder.reset()
        #expect(collector.lock.withLock { collector.images.isEmpty })
        #expect(collector.lock.withLock { collector.keyframeRequests } == 1, "Asked once, not once per frame")
    }

    @Test("A keyframe with an empty parameter set is refused without crashing, and asks for a new keyframe")
    func emptyParameterSet() {
        #expect(WindowVideoDecoder.formatDescription(parameterSets: [Data()]) == nil)
        #expect(WindowVideoDecoder.formatDescription(parameterSets: [Data([0x67, 0x42]), Data()]) == nil)
        let collector = Collector()
        let decoder = WindowVideoDecoder()
        decoder.onImage = { collector.add($0) }
        decoder.onNeedsKeyframe = { _ in collector.requestKeyframe() }
        decoder.decode(WindowVideoFrame(streamID: 3, sequence: 0, captureTime: 0, width: 640, height: 360, isKeyframe: true,
                                        parameterSets: [Data(), Data()], avcc: Data([0, 0, 0, 1, 0x65])))
        decoder.reset()
        #expect(collector.lock.withLock { collector.images.isEmpty })
        #expect(collector.lock.withLock { collector.keyframeRequests } == 1)
    }

    @Test("Encoder rejects dimensions H.264 can't encode")
    func invalidDimensions() {
        #expect(throws: WindowVideoEncoder.EncoderError.invalidDimensions) {
            try WindowVideoEncoder(settings: .init(width: 1279, height: 720, framesPerSecond: 30, bitrate: 1_000_000), streamID: 1)
        }
    }
}
