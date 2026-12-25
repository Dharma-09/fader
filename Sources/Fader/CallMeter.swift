import AudioToolbox
import CoreAudio
import FaderCore
import Foundation

/// Listens to how loud a call is, to tell when someone speaks. The call itself keeps
/// playing untouched: the tap doesn't mute it, and this plays only silence.
final class CallMeter {
    let processObjects: [AudioObjectID]
    let outputUID: String

    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "com.studionine.fader.meter", qos: .userInitiated)

    /// `onChange` runs on the main queue.
    init?(processObjects: [AudioObjectID], outputUID: String, onChange: @escaping (Bool) -> Void) {
        self.processObjects = processObjects
        self.outputUID = outputUID

        let description = CATapDescription(stereoMixdownOfProcesses: processObjects)
        description.uuid = UUID()
        description.name = "Fader: call level"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else { return nil }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Fader call level",
            kAudioAggregateDeviceUIDKey: TapSession.uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID) == noErr else { stop(); return nil }
        let rate = CA.value(aggregateID, kAudioDevicePropertyNominalSampleRate, default: Float64(48_000))
        var gate = SpeechGate()

        let err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, inInput, _, outOutput, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(outOutput) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInput))
            guard let first = input.first, let data = first.mData, first.mNumberChannels > 0 else { return }
            let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let level = SpeechGate.rms(UnsafePointer(data.assumingMemoryBound(to: Float.self)), count: count)
            let seconds = Double(count / Int(first.mNumberChannels)) / max(rate, 1)
            if gate.feed(level: level, seconds: seconds) {
                let speaking = gate.isSpeaking
                DispatchQueue.main.async { onChange(speaking) }
            }
        }
        guard err == noErr, let procID, AudioDeviceStart(aggregateID, procID) == noErr else { stop(); return nil }
    }

    deinit { stop() }

    private func stop() {
        if aggregateID != .unknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != .unknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = .unknown
        tapID = .unknown
    }
}
