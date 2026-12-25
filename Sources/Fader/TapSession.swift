import AudioToolbox
import CoreAudio
import FaderCore
import Foundation
import os

/// Takes one app's sound away from the speakers, runs it through voice clean-up (if on),
/// Fader's volume and EQ, and plays the result on the output device.
///
/// A Core Audio process tap (macOS 14.2) captures the app and mutes its original
/// output. A private aggregate device pairs that tap with the real output device, and
/// its IO block does the processing.
final class TapSession {
    static let uidPrefix = "com.studionine.fader.tap."

    enum Failure: Error, CustomStringConvertible {
        case tap(OSStatus), aggregate(OSStatus), ioProc(OSStatus), start(OSStatus)
        var description: String {
            switch self {
            case let .tap(e): return "Could not tap the app (\(e))."
            case let .aggregate(e): return "Could not reach the output device (\(e))."
            case let .ioProc(e), let .start(e): return "Could not start audio (\(e))."
            }
        }
    }

    let bundleID: String
    let processObjects: [AudioObjectID]
    let outputUID: String
    /// Voice clean-up is set up with the tap; turning it on or off takes a new tap.
    let cleansVoice: Bool
    /// Clean-up was asked for but this Mac or this output can't do it, so the sound plays as it is.
    private(set) var cleanUpFailed = false

    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?
    private let mailbox = Mailbox()
    private var sampleRate: Double = 48_000
    private let queue = DispatchQueue(label: "com.studionine.fader.audio", qos: .userInteractive)

    init(bundleID: String, processObjects: [AudioObjectID], outputUID: String, mix: AppMix) throws {
        self.bundleID = bundleID
        self.processObjects = processObjects
        self.outputUID = outputUID
        cleansVoice = mix.cleanVoice
        do { try start(mix: mix) } catch { stop(); throw error }
    }

    deinit { stop() }

    /// New settings from the mixer; the audio thread picks them up on its next buffer.
    func update(_ mix: AppMix) {
        mailbox.post(.init(mix: mix, sampleRate: sampleRate))
    }

    private func start(mix: AppMix) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processObjects)
        description.uuid = UUID()
        description.name = "Fader: \(bundleID)"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped

        var tap = AudioObjectID.unknown
        var err = AudioHardwareCreateProcessTap(description, &tap)
        guard err == noErr else { throw Failure.tap(err) }
        tapID = tap

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Fader \(bundleID)",
            kAudioAggregateDeviceUIDKey: Self.uidPrefix + UUID().uuidString,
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
        var device = AudioObjectID.unknown
        err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard err == noErr else { throw Failure.aggregate(err) }
        aggregateID = device

        sampleRate = CA.value(device, kAudioDevicePropertyNominalSampleRate, default: Float64(48_000))
        let processor = StripProcessor(.init(mix: mix, sampleRate: sampleRate))
        let mailbox = self.mailbox
        let isolator = mix.cleanVoice ? VoiceIsolator(sampleRate: sampleRate) : nil
        cleanUpFailed = mix.cleanVoice && isolator == nil

        err = AudioDeviceCreateIOProcIDWithBlock(&procID, device, queue) { _, inInput, _, outOutput, _ in
            if let params = mailbox.take() { processor.apply(params) }
            let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInput))
            let output = UnsafeMutableAudioBufferListPointer(outOutput)

            var inData: UnsafePointer<Float>?
            var inChannels = 0
            var inFrames = 0
            if let first = input.first, let data = first.mData, first.mNumberChannels > 0 {
                inData = UnsafePointer(data.assumingMemoryBound(to: Float.self))
                inChannels = Int(first.mNumberChannels)
                inFrames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * inChannels)
                if let isolator, let raw = inData, let clean = isolator.clean(raw, channels: inChannels, frames: inFrames) {
                    inData = clean
                    inChannels = VoiceIsolator.channels
                }
            }

            for index in 0..<output.count {
                let buffer = output[index]
                guard let data = buffer.mData else { continue }
                let outChannels = Int(buffer.mNumberChannels)
                if index == 0, let inData, outChannels > 0 {
                    let outFrames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * outChannels)
                    let frames = min(inFrames, outFrames)
                    processor.process(input: inData, inChannels: inChannels,
                                      output: data.assumingMemoryBound(to: Float.self), outChannels: outChannels,
                                      frames: frames)
                    if frames < outFrames {
                        let used = frames * outChannels * MemoryLayout<Float>.size
                        memset(data + used, 0, Int(buffer.mDataByteSize) - used)
                    }
                } else {
                    memset(data, 0, Int(buffer.mDataByteSize))
                }
            }
        }
        guard err == noErr, let procID else { throw Failure.ioProc(err) }

        err = AudioDeviceStart(device, procID)
        guard err == noErr else { throw Failure.start(err) }
    }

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

/// Hands new settings from the main thread to the audio thread. The audio thread
/// only ever tries the lock, so it never waits.
private final class Mailbox {
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        return lock
    }()
    private var pending: StripProcessor.Parameters?

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    func post(_ params: StripProcessor.Parameters) {
        os_unfair_lock_lock(lock)
        pending = params
        os_unfair_lock_unlock(lock)
    }

    func take() -> StripProcessor.Parameters? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        defer { os_unfair_lock_unlock(lock) }
        let params = pending
        pending = nil
        return params
    }
}
