import Foundation

/// The sound path for one app: EQ, then volume, then a soft limiter.
///
/// It is not thread-safe on its own. The app builds new `Parameters` on the main
/// thread and hands them to the audio thread, which calls `apply` and `process`.
public final class StripProcessor {
    public struct Parameters: Equatable {
        public var amplitude: Float
        public var filters: [BiquadCoefficients]

        public init(mix: AppMix, sampleRate: Double) {
            amplitude = mix.amplitude
            filters = mix.eq.coefficients(sampleRate: sampleRate).filter { !$0.isPassthrough }
        }
    }

    public static let maxChannels = 16

    private var params: Parameters
    private var ramp: GainRamp
    // states[channel][filter]
    private var states: [[BiquadState]]

    public init(_ params: Parameters) {
        self.params = params
        ramp = GainRamp(params.amplitude)
        states = Array(repeating: Array(repeating: BiquadState(), count: 3), count: Self.maxChannels)
    }

    /// Switch to new settings. The volume glides to the new value over the next buffer.
    public func apply(_ new: Parameters) {
        if new.filters.count != params.filters.count {
            for c in states.indices { for f in states[c].indices { states[c][f].reset() } }
        }
        params = new
    }

    /// Reads `frames` frames of interleaved audio with `inChannels` channels and writes
    /// them to `output` with `outChannels` channels. Extra output channels repeat the
    /// last input channel (mono to stereo); missing ones are dropped.
    public func process(
        input: UnsafePointer<Float>, inChannels: Int,
        output: UnsafeMutablePointer<Float>, outChannels: Int,
        frames: Int
    ) {
        guard frames > 0, inChannels > 0, outChannels > 0 else { return }
        let (start, delta) = ramp.step(to: params.amplitude, frames: frames)
        let filters = params.filters
        let channels = min(outChannels, Self.maxChannels)
        let silent = start == 0 && delta == 0

        for frame in 0..<frames {
            let gain = start + delta * Float(frame)
            for ch in 0..<outChannels {
                let o = frame * outChannels + ch
                if silent || ch >= channels { output[o] = 0; continue }
                var x = Double(input[frame * inChannels + min(ch, inChannels - 1)])
                for f in filters.indices { x = states[ch][f].process(x, filters[f]) }
                output[o] = Gain.softClip(Float(x) * gain)
            }
        }
    }
}
