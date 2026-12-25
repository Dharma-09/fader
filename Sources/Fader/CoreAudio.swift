import AudioToolbox
import CoreAudio
import Foundation

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)
}

/// Small helpers around the Core Audio property API.
enum CA {
    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func has(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var addr = address(selector, scope: scope)
        return AudioObjectHasProperty(object, &addr)
    }

    static func isSettable(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var addr = address(selector, scope: scope)
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(object, &addr, &settable) == noErr && settable.boolValue
    }

    static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, default fallback: T) -> T {
        var addr = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        var result = fallback
        let err = withUnsafeMutablePointer(to: &result) { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0) }
        return err == noErr ? result : fallback
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ newValue: T) -> OSStatus {
        var addr = address(selector, scope: scope)
        var v = newValue
        return withUnsafePointer(to: &v) {
            AudioObjectSetPropertyData(object, &addr, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        }
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
        var addr = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var result: Unmanaged<CFString>?
        let err = withUnsafeMutablePointer(to: &result) { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0) }
        guard err == noErr, let result else { return nil }
        return result.takeRetainedValue() as String
    }

    static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var addr = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: .unknown, count: count)
        let err = ids.withUnsafeMutableBytes { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0.baseAddress!) }
        guard err == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}

// MARK: - Output devices

struct OutputDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: UInt32

    var symbol: String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeUSB: return "hifispeaker"
        default: return lower.contains("headphone") ? "headphones" : "laptopcomputer"
        }
    }
}

enum Audio {
    static func outputDevices() -> [OutputDevice] {
        CA.objects(.system, kAudioHardwarePropertyDevices).compactMap { id in
            guard !CA.objects(id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty,
                  let uid = CA.string(id, kAudioDevicePropertyDeviceUID),
                  let name = CA.string(id, kAudioObjectPropertyName),
                  !uid.hasPrefix(TapSession.uidPrefix)
            else { return nil }
            let transport: UInt32 = CA.value(id, kAudioDevicePropertyTransportType, default: 0)
            return OutputDevice(id: id, uid: uid, name: name, transport: transport)
        }
    }

    static var defaultOutput: AudioObjectID {
        get { CA.value(.system, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID.unknown) }
        set { CA.set(.system, kAudioHardwarePropertyDefaultOutputDevice, newValue) }
    }

    static func uid(of device: AudioObjectID) -> String? { CA.string(device, kAudioDevicePropertyDeviceUID) }

    // The volume the Mac's own volume keys change.
    static func volume(of device: AudioObjectID) -> Float? {
        guard CA.has(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput) else { return nil }
        return CA.value(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput, default: Float32(0))
    }

    static func canSetVolume(of device: AudioObjectID) -> Bool {
        CA.isSettable(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    }

    static func setVolume(_ value: Float, of device: AudioObjectID) {
        CA.set(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput, Float32(min(max(value, 0), 1)))
    }

    static func isMuted(_ device: AudioObjectID) -> Bool {
        let muted: UInt32 = CA.value(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, default: 0)
        return muted != 0
    }

    static func setMuted(_ muted: Bool, _ device: AudioObjectID) {
        CA.set(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, UInt32(muted ? 1 : 0))
    }
}

// MARK: - Apps that make sound

struct AudioProcess {
    let object: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isPlaying: Bool
    /// Uses the microphone right now.
    let isRecording: Bool
}

extension Audio {
    /// Every process Core Audio knows about, with whether it is playing right now.
    static func processes() -> [AudioProcess] {
        let me = getpid()
        return CA.objects(.system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
            let pid: pid_t = CA.value(object, kAudioProcessPropertyPID, default: -1)
            guard pid > 0, pid != me else { return nil }
            let bundleID = CA.string(object, kAudioProcessPropertyBundleID) ?? ""
            let running: UInt32 = CA.value(object, kAudioProcessPropertyIsRunningOutput, default: 0)
            let recording: UInt32 = CA.value(object, kAudioProcessPropertyIsRunningInput, default: 0)
            return AudioProcess(object: object, pid: pid, bundleID: bundleID, isPlaying: running != 0, isRecording: recording != 0)
        }
    }
}
