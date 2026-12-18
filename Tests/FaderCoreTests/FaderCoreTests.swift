import XCTest
@testable import FaderCore

final class GainTests: XCTestCase {
    func testCurve() {
        XCTAssertEqual(Gain.amplitude(volume: 0), 0)
        XCTAssertEqual(Gain.amplitude(volume: 1), 1)
        XCTAssertEqual(Gain.amplitude(volume: 2), 4)
        XCTAssertEqual(Gain.amplitude(volume: 3), 4, "clamped to 200%")
        XCTAssertEqual(Gain.decibels(volume: 0.5)!, -12.04, accuracy: 0.01)
        XCTAssertEqual(Gain.decibels(volume: 2)!, 12.04, accuracy: 0.01)
        XCTAssertNil(Gain.decibels(volume: 0))
        XCTAssertEqual(Gain.percentText(volume: 0.856), "86%")
    }

    func testSoftClip() {
        XCTAssertEqual(Gain.softClip(0.5), 0.5)
        XCTAssertEqual(Gain.softClip(-0.9), -0.9)
        for x: Float in [1, 2, 4, 50] {
            XCTAssertLessThan(Gain.softClip(x), 1)
            XCTAssertGreaterThan(Gain.softClip(x), 0.9)
            XCTAssertEqual(Gain.softClip(-x), -Gain.softClip(x))
        }
        XCTAssertLessThan(Gain.softClip(1.5), Gain.softClip(3), "still rises")
    }

    func testRamp() {
        var r = GainRamp(1)
        let (start, delta) = r.step(to: 0, frames: 100)
        XCTAssertEqual(start, 1)
        XCTAssertEqual(delta, -0.01, accuracy: 1e-6)
        XCTAssertEqual(r.current, 0)
    }
}

final class EQTests: XCTestCase {
    let rate = 48_000.0

    func testFlatIsPassthrough() {
        XCTAssertTrue(EQSettings.flat.coefficients(sampleRate: rate).allSatisfy(\.isPassthrough))
    }

    func testLowShelf() {
        let c = BiquadCoefficients(kind: .lowShelf, frequency: 110, gainDB: 6, sampleRate: rate)
        XCTAssertEqual(20 * log10(c.magnitude(at: 20, sampleRate: rate)), 6, accuracy: 0.3)
        XCTAssertEqual(20 * log10(c.magnitude(at: 10_000, sampleRate: rate)), 0, accuracy: 0.1)
    }

    func testHighShelf() {
        let c = BiquadCoefficients(kind: .highShelf, frequency: 7_500, gainDB: -9, sampleRate: rate)
        XCTAssertEqual(20 * log10(c.magnitude(at: 20_000, sampleRate: rate)), -9, accuracy: 0.5)
        XCTAssertEqual(20 * log10(c.magnitude(at: 100, sampleRate: rate)), 0, accuracy: 0.1)
    }

    func testPeak() {
        let c = BiquadCoefficients(kind: .peak, frequency: 1_000, gainDB: 8, q: 0.9, sampleRate: rate)
        XCTAssertEqual(20 * log10(c.magnitude(at: 1_000, sampleRate: rate)), 8, accuracy: 0.01)
        XCTAssertEqual(20 * log10(c.magnitude(at: 30, sampleRate: rate)), 0, accuracy: 0.2)
    }
}

final class ProcessorTests: XCTestCase {
    func sine(_ freq: Double, frames: Int, rate: Double = 48_000, amp: Float = 0.25) -> [Float] {
        (0..<frames).flatMap { i -> [Float] in
            let v = amp * Float(sin(2 * .pi * freq * Double(i) / rate))
            return [v, v]
        }
    }

    func rms(_ x: ArraySlice<Float>) -> Float { sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(x.count)) }

    func run(_ mix: AppMix, _ input: [Float], outChannels: Int = 2, previous: AppMix? = nil) -> [Float] {
        let p = StripProcessor(.init(mix: previous ?? mix, sampleRate: 48_000))
        p.apply(.init(mix: mix, sampleRate: 48_000))
        let frames = input.count / 2
        var out = [Float](repeating: 9, count: frames * outChannels)
        input.withUnsafeBufferPointer { i in
            out.withUnsafeMutableBufferPointer { o in
                p.process(input: i.baseAddress!, inChannels: 2, output: o.baseAddress!, outChannels: outChannels, frames: frames)
            }
        }
        return out
    }

    func testDefaultIsUntouched() {
        let input = sine(440, frames: 4_800)
        XCTAssertEqual(run(.default, input), input)
    }

    func testHalfVolume() {
        let out = run(AppMix(volume: 0.5), sine(440, frames: 4_800))
        XCTAssertEqual(rms(out[...]), 0.25 / sqrt(2) * 0.25, accuracy: 0.002)
    }

    func testMuteIsSilent() {
        XCTAssertTrue(run(AppMix(muted: true), sine(440, frames: 512)).allSatisfy { $0 == 0 })
    }

    func testBoostNeverClips() {
        let out = run(AppMix(volume: 2), sine(440, frames: 4_800, amp: 0.9))
        XCTAssertTrue(out.allSatisfy { abs($0) < 1 })
    }

    func testVolumeGlides() {
        let out = run(AppMix(volume: 0), [Float](repeating: 0.5, count: 2 * 100), previous: .default)
        XCTAssertEqual(out[0], 0.5, accuracy: 1e-6, "starts where it was")
        XCTAssertLessThan(out[198], 0.01, "ends at the new volume")
        XCTAssertTrue(zip(out.dropFirst(2), out).allSatisfy { $0 <= $1 + 1e-6 }, "no jumps up")
    }

    func testBassBoostRaisesLowNotes() {
        let eq = AppMix(eq: EQSettings(bass: 9))
        let low = run(eq, sine(50, frames: 48_000))
        let high = run(eq, sine(5_000, frames: 48_000))
        XCTAssertGreaterThan(rms(low[48_000...]), 0.25 / sqrt(2) * 2.2)
        XCTAssertEqual(rms(high[48_000...]), 0.25 / sqrt(2), accuracy: 0.01)
    }

    func testMonoOutputAndExtraChannels() {
        let input = sine(440, frames: 64)
        let mono = run(.default, input, outChannels: 1)
        XCTAssertEqual(mono.count, 64)
        XCTAssertEqual(mono[10], input[20])
        let quad = run(.default, input, outChannels: 4)
        XCTAssertEqual(quad[4 * 10 + 3], input[2 * 10 + 1], "extra channels repeat the last one")
    }
}

final class MixTests: XCTestCase {
    func testNeedsProcessing() {
        XCTAssertFalse(AppMix.default.needsProcessing)
        XCTAssertTrue(AppMix(volume: 0.8).needsProcessing)
        XCTAssertTrue(AppMix(muted: true).needsProcessing)
        XCTAssertTrue(AppMix(eq: EQSettings(treble: 3)).needsProcessing)
        XCTAssertEqual(AppMix(muted: true).amplitude, 0)
        XCTAssertEqual(AppMix(volume: 9).volume, 2)
    }

    func testStoreKeepsOnlyChanges() {
        var store = MixStore()
        store.set(AppMix(volume: 0.4), for: "com.spotify.client")
        store.set(.default, for: "com.apple.Music")
        XCTAssertEqual(store.apps.count, 1)
        let back = MixStore.decode(store.encoded())
        XCTAssertEqual(back.mix(for: "com.spotify.client").volume, 0.4)
        XCTAssertEqual(back.mix(for: "com.apple.Music"), .default)
        XCTAssertEqual(MixStore.decode(Data("junk".utf8)), MixStore())
        store.set(.default, for: "com.spotify.client")
        XCTAssertTrue(store.apps.isEmpty)
    }

    func testHelpersBelongToTheirApp() {
        let apps = ["com.google.Chrome", "com.apple.Safari", "com.spotify.client", "com.microsoft.teams2"]
        XCTAssertEqual(AppMatcher.owner(of: "com.google.Chrome.helper", among: apps), "com.google.Chrome")
        XCTAssertEqual(AppMatcher.owner(of: "com.google.Chrome.helper.Renderer", among: apps), "com.google.Chrome")
        XCTAssertEqual(AppMatcher.owner(of: "com.apple.WebKit.GPU", among: apps), "com.apple.Safari")
        XCTAssertEqual(AppMatcher.owner(of: "com.spotify.client", among: apps), "com.spotify.client")
        XCTAssertEqual(AppMatcher.owner(of: "com.google.Chromecast", among: apps), "com.google.Chromecast", "needs a dot")
        XCTAssertEqual(AppMatcher.owner(of: "org.videolan.vlc", among: apps), "org.videolan.vlc")
    }

    func testTimeText() {
        XCTAssertEqual(timeText(187.9), "3:07")
        XCTAssertEqual(timeText(0), "0:00")
        XCTAssertEqual(timeText(.nan), "0:00")
        XCTAssertEqual(timeText(3_725), "1:02:05")
    }
}
