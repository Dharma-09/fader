import AudioToolbox
import CoreAudio
import Foundation

/// Asks Core Audio to say when something changes, so Fader doesn't have to poll:
/// apps starting or stopping sound, devices coming and going, the default output,
/// and the output's volume and mute. `onChange` runs on the main queue.
final class AudioListeners {
    var onChange: () -> Void = {}

    private struct Entry {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private var entries: [Entry] = []
    private var processes: Set<AudioObjectID> = []
    private var device = AudioObjectID.unknown

    deinit {
        for entry in entries { remove(entry) }
    }

    func watchSystem() {
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDevices,
                         kAudioHardwarePropertyDefaultOutputDevice] {
            add(.system, CA.address(selector))
        }
    }

    /// Follows whether each of these processes is playing; forgets processes that are gone.
    func watch(processes current: [AudioObjectID]) {
        let now = Set(current)
        let gone = processes.subtracting(now)
        if !gone.isEmpty {
            entries.removeAll { entry in
                guard gone.contains(entry.object) else { return false }
                remove(entry)
                return true
            }
        }
        for object in now.subtracting(processes) {
            add(object, CA.address(kAudioProcessPropertyIsRunningOutput))
            add(object, CA.address(kAudioProcessPropertyIsRunningInput))
        }
        processes = now
    }

    /// Follows the volume and mute of the current output device.
    func watch(device new: AudioObjectID) {
        guard new != device else { return }
        let old = device
        entries.removeAll { entry in
            guard entry.object == old, old != .unknown else { return false }
            remove(entry)
            return true
        }
        device = new
        guard new != .unknown else { return }
        add(new, CA.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput))
        add(new, CA.address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput))
    }

    private func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) {
        var addr = address
        guard AudioObjectHasProperty(object, &addr) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        if AudioObjectAddPropertyListenerBlock(object, &addr, DispatchQueue.main, block) == noErr {
            entries.append(Entry(object: object, address: address, block: block))
        }
    }

    private func remove(_ entry: Entry) {
        var addr = entry.address
        AudioObjectRemovePropertyListenerBlock(entry.object, &addr, DispatchQueue.main, entry.block)
    }
}
