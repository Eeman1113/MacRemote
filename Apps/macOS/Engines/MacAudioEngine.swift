import AudioToolbox
import CoreAudio
import MacRemoteKit

/// System output volume and mute through CoreAudio (public API, no permissions needed).
@MainActor
final class MacAudioEngine: AudioEngine {
    struct Snapshot: Equatable {
        var volume: Double?
        var isMuted: Bool?
    }

    var snapshot: Snapshot {
        guard let device = Self.defaultOutputDevice() else { return Snapshot() }
        return Snapshot(volume: Self.volume(of: device).map(Double.init), isMuted: Self.isMuted(device))
    }

    func setVolume(_ level: Double) throws(RemoteError) {
        let device = try Self.requireDevice()
        guard Self.setVolume(Float32(level), on: device) else {
            throw RemoteError(.unsupported, "The current output device doesn’t allow volume changes.")
        }
        // Raising the volume from the phone should be audible, like the hardware keys.
        if level > 0, Self.isMuted(device) == true { _ = Self.setMuted(false, on: device) }
    }

    func stepVolume(by delta: Double) throws(RemoteError) {
        let device = try Self.requireDevice()
        let current = Double(Self.volume(of: device) ?? 0)
        try setVolume(min(1, max(0, current + delta)))
    }

    func setMuted(_ muted: Bool) throws(RemoteError) {
        let device = try Self.requireDevice()
        guard Self.setMuted(muted, on: device) else {
            throw RemoteError(.unsupported, "The current output device can’t be muted.")
        }
    }

    func toggleMute() throws(RemoteError) {
        let device = try Self.requireDevice()
        try setMuted(!(Self.isMuted(device) ?? false))
    }

    // MARK: CoreAudio

    private static func requireDevice() throws(RemoteError) -> AudioObjectID {
        guard let device = defaultOutputDevice() else { throw RemoteError(.unsupported, "No audio output device.") }
        return device
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func get<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of device: AudioObjectID, initial: T) -> T? {
        var address = address(selector)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func set<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of device: AudioObjectID, to value: T) -> Bool {
        var address = address(selector)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        var value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private static func volume(of device: AudioObjectID) -> Float32? {
        get(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, of: device, initial: Float32(0))
    }

    private static func setVolume(_ volume: Float32, on device: AudioObjectID) -> Bool {
        set(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, of: device, to: volume)
    }

    private static func isMuted(_ device: AudioObjectID) -> Bool? {
        get(kAudioDevicePropertyMute, of: device, initial: UInt32(0)).map { $0 != 0 }
    }

    private static func setMuted(_ muted: Bool, on device: AudioObjectID) -> Bool {
        set(kAudioDevicePropertyMute, of: device, to: UInt32(muted ? 1 : 0))
    }
}
