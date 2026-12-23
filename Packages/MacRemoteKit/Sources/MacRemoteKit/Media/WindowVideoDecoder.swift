import CoreMedia
import CoreVideo
import Foundation
import os
import VideoToolbox

/// Hardware H.264 decoding with VideoToolbox.
///
/// Feed frames in order with `decode(_:)` from one thread (the phone uses a dedicated serial queue).
/// Decoded images arrive through `onImage` on a VideoToolbox thread. When the stream can't be decoded
/// (lost frames, a bad sample, a decoder error), frames are dropped until the next keyframe and
/// `onNeedsKeyframe` asks the Mac for one.
public final class WindowVideoDecoder: @unchecked Sendable {
    public struct DecodedImage: @unchecked Sendable {
        public let pixelBuffer: CVPixelBuffer
        public let frame: WindowVideoFrame
        public let decodeMilliseconds: Double
    }

    public var onImage: (@Sendable (DecodedImage) -> Void)?
    public var onNeedsKeyframe: (@Sendable (UInt32) -> Void)?

    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var parameterSets: [Data] = []
    private var streamID: UInt32?
    private var lastSequence: UInt32?
    private var waitingForKeyframe = true
    private var lastKeyframeRequest = Date.distantPast
    private static let log = Logger(subsystem: "MacRemoteKit", category: "WindowVideoDecoder")

    public private(set) var decodedFrames = 0
    public private(set) var droppedFrames = 0

    public init() {}

    deinit {
        reset()
    }

    /// Tears down the decoder; the next frame must be a keyframe.
    public func reset() {
        if let session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        format = nil
        parameterSets = []
        lastSequence = nil
        waitingForKeyframe = true
    }

    public func decode(_ frame: WindowVideoFrame) {
        if frame.streamID != streamID {
            // New encoder on the Mac: start over from its first keyframe.
            reset()
            streamID = frame.streamID
        }
        if let lastSequence, frame.sequence != lastSequence &+ 1, !frame.isKeyframe {
            waitingForKeyframe = true
        }
        lastSequence = frame.sequence

        if frame.isKeyframe {
            guard !frame.parameterSets.isEmpty else { return needKeyframe(frame) }
            if frame.parameterSets != parameterSets || session == nil {
                guard configure(parameterSets: frame.parameterSets) else { return needKeyframe(frame) }
            }
            waitingForKeyframe = false
        } else if waitingForKeyframe || session == nil {
            return needKeyframe(frame)
        }

        guard let session, let format, let sample = Self.sampleBuffer(for: frame.avcc, format: format) else {
            return needKeyframe(frame)
        }
        let started = DispatchTime.now().uptimeNanoseconds
        var flags = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [._1xRealTimePlayback], infoFlagsOut: &flags) {
            [weak self] status, _, imageBuffer, _, _ in
            guard let self else { return }
            guard status == noErr, let imageBuffer else {
                Self.log.error("Decode callback failed: \(status)")
                self.onNeedsKeyframe?(frame.streamID)
                return
            }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            self.onImage?(DecodedImage(pixelBuffer: imageBuffer, frame: frame, decodeMilliseconds: elapsed))
        }
        if status == noErr {
            decodedFrames += 1
        } else {
            Self.log.error("Decode failed: \(status)")
            if status == kVTInvalidSessionErr { reset(); streamID = frame.streamID }
            needKeyframe(frame)
        }
    }

    private func needKeyframe(_ frame: WindowVideoFrame) {
        droppedFrames += 1
        waitingForKeyframe = true
        // Don't spam the Mac while a keyframe is already on its way.
        guard Date().timeIntervalSince(lastKeyframeRequest) > 0.5 else { return }
        lastKeyframeRequest = Date()
        onNeedsKeyframe?(frame.streamID)
    }

    private func configure(parameterSets sets: [Data]) -> Bool {
        if let session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
            self.session = nil
        }
        guard let newFormat = Self.formatDescription(parameterSets: sets) else { return false }
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var newSession: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: newFormat, decoderSpecification: nil,
                                                  imageBufferAttributes: attributes as CFDictionary, outputCallback: nil,
                                                  decompressionSessionOut: &newSession)
        guard status == noErr, let newSession else {
            Self.log.error("Couldn’t create decoder: \(status)")
            return false
        }
        VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = newSession
        format = newFormat
        parameterSets = sets
        return true
    }

    static func formatDescription(parameterSets sets: [Data]) -> CMVideoFormatDescription? {
        // An empty set would hand CoreMedia a missing pointer (and isn't valid H.264 anyway).
        guard !sets.isEmpty, sets.allSatisfy({ !$0.isEmpty }) else { return nil }
        // Keep the bytes alive while CoreMedia copies them.
        let buffers = sets.map { [UInt8]($0) }
        var format: CMVideoFormatDescription?
        let status: OSStatus = buffers.withUnsafePointers { pointers in
            CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: buffers.count,
                                                                parameterSetPointers: pointers, parameterSetSizes: buffers.map(\.count),
                                                                nalUnitHeaderLength: 4, formatDescriptionOut: &format)
        }
        return status == noErr ? format : nil
    }

    static func sampleBuffer(for avcc: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: avcc.count, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: avcc.count, flags: 0,
                                                 blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var sample: CMSampleBuffer?
        var size = avcc.count
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}

private extension Array where Element == [UInt8] {
    /// Calls `body` with stable pointers to each inner array's bytes.
    func withUnsafePointers<R>(_ body: ([UnsafePointer<UInt8>]) -> R) -> R {
        func recurse(_ index: Int, _ collected: [UnsafePointer<UInt8>]) -> R {
            guard index < count else { return body(collected) }
            // Callers pass only non-empty arrays (see `formatDescription`), so the base address exists.
            return self[index].withUnsafeBufferPointer { recurse(index + 1, collected + [$0.baseAddress!]) }
        }
        return recurse(0, [])
    }
}
