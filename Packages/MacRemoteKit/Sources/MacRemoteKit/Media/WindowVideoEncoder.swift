import CoreMedia
import CoreVideo
import Foundation
import os
import VideoToolbox

/// Real-time H.264 encoding with VideoToolbox (hardware where available), tuned for low latency.
///
/// Thread-safe: `encode` may be called from the capture queue while `update` is called from elsewhere.
/// Encoded frames are delivered on a VideoToolbox thread through `onFrame`.
public final class WindowVideoEncoder: @unchecked Sendable {
    public struct Settings: Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var framesPerSecond: Int
        public var bitrate: Int

        public init(width: Int, height: Int, framesPerSecond: Int, bitrate: Int) {
            self.width = width
            self.height = height
            self.framesPerSecond = framesPerSecond
            self.bitrate = bitrate
        }
    }

    public enum EncoderError: Error, Equatable {
        case sessionCreationFailed(OSStatus)
        case invalidDimensions
    }

    public let streamID: UInt32
    public let width: Int
    public let height: Int
    /// Whether VideoToolbox picked a hardware encoder; nil when the encoder doesn't report it (the low-latency
    /// real-time encoder doesn't answer this query).
    public let isHardwareAccelerated: Bool?
    /// VideoToolbox's identifier for the chosen encoder, e.g. `com.apple.videotoolbox.videoencoder.h264.rtvc`.
    public let encoderID: String
    /// True when low-latency rate control is active (macOS 12+/iOS 15+ hardware).
    public let isLowLatency: Bool

    public var onFrame: (@Sendable (WindowVideoFrame) -> Void)?
    public var onError: (@Sendable (OSStatus) -> Void)?
    /// VideoToolbox dropped a frame without encoding it; the argument says whether it was a forced keyframe.
    public var onDroppedFrame: (@Sendable (Bool) -> Void)?

    private let session: VTCompressionSession
    private let lock = OSAllocatedUnfairLock(initialState: State())
    private static let log = Logger(subsystem: "MacRemoteKit", category: "WindowVideoEncoder")

    private struct State {
        var sequence: UInt32 = 0
        var invalidated = false
        var framesPerSecond = 30
    }

    public init(settings: Settings, streamID: UInt32) throws {
        // H.264 needs even dimensions; hardware encoders top out around 4096 px.
        guard settings.width >= 16, settings.height >= 16, settings.width % 2 == 0, settings.height % 2 == 0,
              settings.width <= 4096, settings.height <= 4096 else { throw EncoderError.invalidDimensions }
        self.streamID = streamID
        width = settings.width
        height = settings.height

        func create(lowLatency: Bool) -> (OSStatus, VTCompressionSession?) {
            var spec: [CFString: Any] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true]
            if lowLatency { spec[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true }
            let source: [CFString: Any] = [
                kCVPixelBufferWidthKey: settings.width,
                kCVPixelBufferHeightKey: settings.height,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ]
            var session: VTCompressionSession?
            let status = VTCompressionSessionCreate(allocator: nil, width: Int32(settings.width), height: Int32(settings.height),
                                                    codecType: kCMVideoCodecType_H264, encoderSpecification: spec as CFDictionary,
                                                    imageBufferAttributes: source as CFDictionary, compressedDataAllocator: nil,
                                                    outputCallback: nil, refcon: nil, compressionSessionOut: &session)
            return (status, session)
        }

        var lowLatency = true
        var (status, created) = create(lowLatency: true)
        if status != noErr || created == nil {
            lowLatency = false
            (status, created) = create(lowLatency: false)
        }
        guard status == noErr, let created else { throw EncoderError.sessionCreationFailed(status) }
        session = created
        isLowLatency = lowLatency

        // valueOut is a CFTypeRef out-parameter (+1 retained, taken over by ARC).
        var hardware: CFTypeRef?
        let hardwareStatus = withUnsafeMutablePointer(to: &hardware) {
            VTSessionCopyProperty(created, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                                  allocator: nil, valueOut: $0)
        }
        isHardwareAccelerated = hardwareStatus == noErr ? (hardware as? Bool) : nil
        var identifier: CFTypeRef?
        _ = withUnsafeMutablePointer(to: &identifier) {
            VTSessionCopyProperty(created, key: kVTCompressionPropertyKey_EncoderID, allocator: nil, valueOut: $0)
        }
        encoderID = identifier as? String ?? "unknown"

        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_ProfileLevel,
            lowLatency ? kVTProfileLevel_H264_ConstrainedHigh_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
        // Keyframes are produced on demand (new viewer, decoder recovery); a long interval keeps bandwidth low.
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 30 as CFNumber)
        set(kVTCompressionPropertyKey_MaxFrameDelayCount, 0 as CFNumber)
        update(framesPerSecond: settings.framesPerSecond, bitrate: settings.bitrate)
        VTCompressionSessionPrepareToEncodeFrames(created)
        Self.log.info("Encoder \(settings.width)x\(settings.height) \(self.encoderID, privacy: .public) hw=\(self.isHardwareAccelerated.map(String.init) ?? "unreported", privacy: .public) lowLatency=\(lowLatency)")
    }

    deinit {
        invalidate()
    }

    @discardableResult
    private func set(_ key: CFString, _ value: CFTypeRef) -> OSStatus {
        VTSessionSetProperty(session, key: key, value: value)
    }

    /// Changes bitrate and frame rate without restarting the encoder (no keyframe needed).
    public func update(framesPerSecond: Int, bitrate: Int) {
        lock.withLock { $0.framesPerSecond = max(1, framesPerSecond) }
        set(kVTCompressionPropertyKey_ExpectedFrameRate, framesPerSecond as CFNumber)
        set(kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber)
        // Cap bursts at 1.5× the average over one second so a scene change can't flood the network.
        let bytesPerSecond = Double(bitrate) * 1.5 / 8
        set(kVTCompressionPropertyKey_DataRateLimits, [bytesPerSecond, 1.0] as CFArray)
    }

    /// Encodes one captured frame. `captureTime` is the host clock in microseconds.
    public func encode(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, captureTime: UInt64, forceKeyframe: Bool) {
        let isInvalidated = lock.withLock { $0.invalidated }
        guard !isInvalidated else { return }
        let properties: CFDictionary? = forceKeyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let width = width, height = height, streamID = streamID
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer, presentationTimeStamp: presentationTime,
                                                     duration: .invalid, frameProperties: properties, infoFlagsOut: nil) {
            [weak self] status, infoFlags, sampleBuffer in
            guard let self else { return }
            guard status == noErr, let sampleBuffer else {
                if status != noErr {
                    self.onError?(status)
                } else if infoFlags.contains(.frameDropped) || sampleBuffer == nil {
                    self.onDroppedFrame?(forceKeyframe)
                }
                return
            }
            guard let frame = Self.frame(from: sampleBuffer, streamID: streamID, width: width, height: height,
                                         captureTime: captureTime, nextSequence: { self.lock.withLock { s in
                                             defer { s.sequence &+= 1 }
                                             return s.sequence
                                         } }) else { return }
            self.onFrame?(frame)
        }
        if status != noErr { onError?(status) }
    }

    /// Stops encoding and releases the session. Safe to call more than once.
    public func invalidate() {
        let wasValid = lock.withLock { state -> Bool in
            defer { state.invalidated = true }
            return !state.invalidated
        }
        guard wasValid else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
    }

    // MARK: Sample buffer → frame

    static func frame(from sampleBuffer: CMSampleBuffer, streamID: UInt32, width: Int, height: Int, captureTime: UInt64,
                      nextSequence: () -> UInt32) -> WindowVideoFrame? {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)

        var parameterSets: [Data] = []
        if isKeyframe, let format = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
            for index in 0..<count {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                                                                      parameterSetSizeOut: &size, parameterSetCountOut: nil,
                                                                      nalUnitHeaderLengthOut: nil) == noErr, let pointer {
                    parameterSets.append(Data(bytes: pointer, count: size))
                }
            }
        }

        let length = CMBlockBufferGetDataLength(block)
        guard length > 0 else { return nil }
        var avcc = Data(count: length)
        let copied = avcc.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        return WindowVideoFrame(streamID: streamID, sequence: nextSequence(), captureTime: captureTime, width: width, height: height,
                                isKeyframe: isKeyframe, parameterSets: parameterSets, avcc: avcc)
    }
}
