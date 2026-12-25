import AudioToolbox
import Foundation

/// Voice clean-up: macOS's own sound isolation, which keeps speech and drops what is behind it
/// (fans, keyboards, traffic). Everything stays on the Mac.
///
/// Made on the main thread, then used only by the audio thread. It adds a short delay.
final class VoiceIsolator {
    private var unit: AudioUnit?
    static let channels = 2
    private let channels = VoiceIsolator.channels
    private let maxFrames: Int
    private let output: UnsafeMutablePointer<Float>      // one channel after the other
    private let result: UnsafeMutablePointer<Float>      // interleaved
    private let list: UnsafeMutableAudioBufferListPointer
    private var time = AudioTimeStamp()

    /// What the unit reads from while it renders.
    private var source: UnsafePointer<Float>?
    private var sourceChannels = 0

    /// Nil when this Mac doesn't have the audio unit or it doesn't take this sample rate.
    init?(sampleRate: Double, maxFrames: Int = 8192) {
        self.maxFrames = maxFrames
        output = .allocate(capacity: maxFrames * 2)
        output.initialize(repeating: 0, count: maxFrames * 2)
        result = .allocate(capacity: maxFrames * 2)
        result.initialize(repeating: 0, count: maxFrames * 2)
        list = AudioBufferList.allocate(maximumBuffers: 2)
        time.mFlags = .sampleTimeValid

        var kind = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &kind),
              AudioComponentInstanceNew(component, &unit) == noErr, let unit else { return nil }

        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        let formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var most = UInt32(maxFrames)
        var callback = AURenderCallbackStruct(inputProc: { ref, _, _, _, frames, data in
            guard let data else { return noErr }
            Unmanaged<VoiceIsolator>.fromOpaque(ref).takeUnretainedValue().feed(data, frames: Int(frames))
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())

        guard AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, formatSize) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, formatSize) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &most, 4) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                   UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
              AudioUnitInitialize(unit) == noErr
        else { return nil }
        AudioUnitSetParameter(unit, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, 100, 0)
        AudioUnitSetParameter(unit, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0,
                              AudioUnitParameterValue(kAUSoundIsolationSoundType_Voice), 0)
    }

    deinit {
        if let unit {
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        output.deallocate()
        result.deallocate()
        free(list.unsafeMutablePointer)
    }

    /// How late the sound comes out, in seconds.
    var delay: Double {
        guard let unit else { return 0 }
        var seconds = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &seconds, &size)
        return seconds
    }

    /// The cleaned sound as interleaved stereo, or nil when it couldn't be cleaned and the
    /// original should play. Valid until the next call.
    func clean(_ input: UnsafePointer<Float>, channels inChannels: Int, frames: Int) -> UnsafePointer<Float>? {
        guard let unit, frames > 0, frames <= maxFrames, inChannels > 0 else { return nil }
        source = input
        sourceChannels = inChannels
        defer { source = nil }
        for c in 0..<channels {
            list[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: output + c * maxFrames)
        }
        var flags = AudioUnitRenderActionFlags()
        let status = AudioUnitRender(unit, &flags, &time, 0, UInt32(frames), list.unsafeMutablePointer)
        time.mSampleTime += Double(frames)
        guard status == noErr else { return nil }
        for c in 0..<channels {
            // The unit may hand back a buffer of its own.
            guard let data = list[c].mData?.assumingMemoryBound(to: Float.self) else { return nil }
            for i in 0..<frames { result[i * channels + c] = data[i] }
        }
        return UnsafePointer(result)
    }

    private func feed(_ data: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let buffers = UnsafeMutableAudioBufferListPointer(data)
        for c in 0..<buffers.count {
            guard let out = buffers[c].mData?.assumingMemoryBound(to: Float.self) else { continue }
            guard let source else { memset(out, 0, frames * 4); continue }
            let from = min(c, sourceChannels - 1)
            for i in 0..<frames { out[i] = source[i * sourceChannels + from] }
        }
    }
}
