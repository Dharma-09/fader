import Foundation

/// One second-order filter section, from Robert Bristow-Johnson's "Audio EQ Cookbook".
public struct BiquadCoefficients: Equatable {
    public var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double

    public static let passthrough = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    public var isPassthrough: Bool { self == .passthrough }

    public enum Kind { case lowShelf, peak, highShelf }

    /// A filter of `kind` at `frequency` Hz with `gainDB` of boost or cut.
    public init(kind: Kind, frequency: Double, gainDB: Double, q: Double = 0.7071, sampleRate: Double) {
        if abs(gainDB) < 0.01 || sampleRate <= 0 {
            self = .passthrough
            return
        }
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosw = cos(w0), sinw = sin(w0)
        let alpha = sinw / (2 * q)
        let s = 2 * sqrt(a) * alpha
        var b0, b1, b2, a0, a1, a2: Double
        switch kind {
        case .lowShelf:
            b0 = a * ((a + 1) - (a - 1) * cosw + s)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
            b2 = a * ((a + 1) - (a - 1) * cosw - s)
            a0 = (a + 1) + (a - 1) * cosw + s
            a1 = -2 * ((a - 1) + (a + 1) * cosw)
            a2 = (a + 1) + (a - 1) * cosw - s
        case .highShelf:
            b0 = a * ((a + 1) + (a - 1) * cosw + s)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
            b2 = a * ((a + 1) + (a - 1) * cosw - s)
            a0 = (a + 1) - (a - 1) * cosw + s
            a1 = 2 * ((a - 1) - (a + 1) * cosw)
            a2 = (a + 1) - (a - 1) * cosw - s
        case .peak:
            b0 = 1 + alpha * a
            b1 = -2 * cosw
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosw
            a2 = 1 - alpha / a
        }
        self.init(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    /// How much the filter scales a sine at `frequency` (1 = unchanged).
    public func magnitude(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        // H(z) with z = e^{jw}: evaluate numerator and denominator as complex numbers.
        let c1 = cos(w), s1 = -sin(w), c2 = cos(2 * w), s2 = -sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = b1 * s1 + b2 * s2
        let dr = 1 + a1 * c1 + a2 * c2, di = a1 * s1 + a2 * s2
        return sqrt((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

/// Filter memory for one channel (transposed direct form II).
public struct BiquadState {
    var z1: Double = 0, z2: Double = 0
    public init() {}

    @inline(__always)
    public mutating func process(_ x: Double, _ c: BiquadCoefficients) -> Double {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }

    public mutating func reset() { z1 = 0; z2 = 0 }
}
