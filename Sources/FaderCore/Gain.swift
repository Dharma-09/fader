import Foundation

/// How a volume slider position turns into a gain.
///
/// Volume is 0...2, shown as 0–200%. The curve is squared so the slider feels even
/// to the ear: 50% is about -12 dB, 100% leaves the sound untouched, 200% is +12 dB.
public enum Gain {
    public static let maxVolume: Double = 2

    /// Linear amplitude for a slider volume.
    public static func amplitude(volume: Double) -> Double {
        let v = min(max(volume, 0), maxVolume)
        return v * v
    }

    /// Decibels for a slider volume, or nil for silence.
    public static func decibels(volume: Double) -> Double? {
        let a = amplitude(volume: volume)
        return a > 0 ? 20 * log10(a) : nil
    }

    /// "85%", the way the mixer shows a volume.
    public static func percentText(volume: Double) -> String {
        "\(Int((min(max(volume, 0), maxVolume) * 100).rounded()))%"
    }

    /// Soft limiter: leaves the signal alone below `threshold` and bends anything louder
    /// smoothly towards `ceiling`, so a boosted app does not crackle when it clips.
    @inline(__always)
    public static func softClip(_ x: Float, threshold: Float = 0.9, ceiling: Float = 0.99) -> Float {
        let m = abs(x)
        if m <= threshold { return x }
        let room = ceiling - threshold
        let bent = threshold + room * Float(tanh(Double((m - threshold) / room)))
        return x < 0 ? -bent : bent
    }
}

/// Moves a gain to a new value across one buffer instead of jumping, so changing a
/// slider while music plays does not click.
public struct GainRamp {
    public private(set) var current: Float

    public init(_ start: Float = 1) { current = start }

    /// The gain for each frame of a buffer of `frames` frames that ends at `target`.
    public mutating func step(to target: Float, frames: Int) -> (start: Float, delta: Float) {
        let start = current
        current = target
        guard frames > 0 else { return (target, 0) }
        return (start, (target - start) / Float(frames))
    }
}
