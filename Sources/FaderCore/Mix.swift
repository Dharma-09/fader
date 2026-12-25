import Foundation

/// Bass, middle and treble, each -12...+12 dB.
public struct EQSettings: Codable, Equatable {
    public var bass: Double
    public var mid: Double
    public var treble: Double

    public static let range: ClosedRange<Double> = -12...12
    public static let flat = EQSettings(bass: 0, mid: 0, treble: 0)

    public static let bassFrequency = 110.0
    public static let midFrequency = 1_000.0
    public static let trebleFrequency = 7_500.0

    public init(bass: Double = 0, mid: Double = 0, treble: Double = 0) {
        self.bass = bass; self.mid = mid; self.treble = treble
    }

    public var isFlat: Bool { abs(bass) < 0.05 && abs(mid) < 0.05 && abs(treble) < 0.05 }

    /// The three filters for this EQ at a sample rate.
    public func coefficients(sampleRate: Double) -> [BiquadCoefficients] {
        [
            BiquadCoefficients(kind: .lowShelf, frequency: Self.bassFrequency, gainDB: bass, sampleRate: sampleRate),
            BiquadCoefficients(kind: .peak, frequency: Self.midFrequency, gainDB: mid, q: 0.9, sampleRate: sampleRate),
            BiquadCoefficients(kind: .highShelf, frequency: Self.trebleFrequency, gainDB: treble, sampleRate: sampleRate),
        ]
    }
}

/// What the user set for one app.
public struct AppMix: Codable, Equatable {
    /// 0...2, shown as 0–200%.
    public var volume: Double
    public var muted: Bool
    public var eq: EQSettings
    /// Keep the voices and drop the noise behind them.
    public var cleanVoice: Bool

    public static let `default` = AppMix()

    public init(volume: Double = 1, muted: Bool = false, eq: EQSettings = .flat, cleanVoice: Bool = false) {
        self.volume = min(max(volume, 0), Gain.maxVolume)
        self.muted = muted
        self.eq = eq
        self.cleanVoice = cleanVoice
    }

    /// Mixes saved before a setting existed keep the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(volume: try c.decode(Double.self, forKey: .volume), muted: try c.decode(Bool.self, forKey: .muted),
                  eq: try c.decode(EQSettings.self, forKey: .eq),
                  cleanVoice: try c.decodeIfPresent(Bool.self, forKey: .cleanVoice) ?? false)
    }

    /// An app left at 100%, unmuted and flat plays straight to the speakers: Fader
    /// only taps the apps it has to change.
    public var needsProcessing: Bool { muted || abs(volume - 1) > 0.005 || !eq.isFlat || cleanVoice }

    /// The gain the audio thread applies.
    public var amplitude: Float { muted ? 0 : Float(Gain.amplitude(volume: volume)) }
}

/// Every app's mix, saved by bundle id.
public struct MixStore: Codable, Equatable {
    public private(set) var apps: [String: AppMix] = [:]

    public init() {}

    public func mix(for bundleID: String) -> AppMix { apps[bundleID] ?? .default }

    public mutating func set(_ mix: AppMix, for bundleID: String) {
        // Only remember apps that differ from the default, so the file stays small.
        apps[bundleID] = mix == .default ? nil : mix
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data?) -> MixStore {
        guard let data, let store = try? JSONDecoder().decode(MixStore.self, from: data) else { return MixStore() }
        return store
    }
}

/// Audio often comes from a helper process (Chrome's renderer, Safari's WebKit GPU
/// process). This finds the app the helper belongs to, so its sound shows as that app.
public enum AppMatcher {
    /// The bundle id the mixer should list `processBundleID` under.
    /// `appBundleIDs` are the regular apps that are running.
    public static func owner(of processBundleID: String, among appBundleIDs: [String]) -> String {
        if appBundleIDs.contains(processBundleID) { return processBundleID }
        if processBundleID.hasPrefix("com.apple.WebKit."), appBundleIDs.contains("com.apple.Safari") {
            return "com.apple.Safari"
        }
        // Longest running app whose bundle id is a prefix: com.google.Chrome.helper -> com.google.Chrome.
        let best = appBundleIDs
            .filter { processBundleID.hasPrefix($0 + ".") }
            .max { $0.count < $1.count }
        return best ?? processBundleID
    }
}

/// "3:07", for track positions.
public func timeText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds.rounded(.down))
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}
