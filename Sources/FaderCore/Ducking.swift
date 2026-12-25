import Foundation

/// Auto duck: other apps drop while someone speaks in a call, then rise again.
public struct DuckSettings: Codable, Equatable {
    public var enabled: Bool
    /// How loud the other apps stay while someone speaks, 0...1 of their own volume.
    public var level: Double

    public static let levelRange: ClosedRange<Double> = 0...0.8

    public init(enabled: Bool = false, level: Double = 0.35) {
        self.enabled = enabled
        self.level = min(max(level, Self.levelRange.lowerBound), Self.levelRange.upperBound)
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data?) -> DuckSettings {
        guard let data, let s = try? JSONDecoder().decode(DuckSettings.self, from: data) else { return DuckSettings() }
        return DuckSettings(enabled: s.enabled, level: s.level)
    }
}

/// Which apps count as being in a call. An app also has to use the microphone and play
/// sound at the same time, so a chat app that only pings never ducks anything.
public enum CallApps {
    static let ids: Set<String> = [
        "com.apple.FaceTime", "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.cisco.webexmeetingsapp", "Cisco-Systems.Spark",
        "com.skype.skype", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
        "org.whispersystems.signal-desktop", "com.apple.mobilephone",
        // Meetings in a browser tab.
        "com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
        "org.mozilla.firefox", "company.thebrowser.Browser", "company.thebrowser.dia", "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
    ]

    public static func inCall(bundleID: String, isPlaying: Bool, usesMicrophone: Bool) -> Bool {
        isPlaying && usesMicrophone && ids.contains(bundleID)
    }
}

/// Decides from the call's loudness whether someone is speaking. Starts quickly, and waits
/// out the short gaps between words so the music doesn't pump up and down.
public struct SpeechGate {
    /// RMS level that counts as speech, about -46 dBFS.
    public var threshold: Float = 0.005
    public var attack: Double = 0.08
    public var release: Double = 1.4

    public private(set) var isSpeaking = false
    private var loudFor: Double = 0
    private var quietFor: Double = 0

    public init() {}

    /// Feed the level of the next `seconds` of sound. Returns true when `isSpeaking` changed.
    public mutating func feed(level: Float, seconds: Double) -> Bool {
        if level >= threshold {
            loudFor += seconds
            quietFor = 0
        } else {
            quietFor += seconds
            // A click or a pop is loud only for a moment.
            if quietFor > 0.06 { loudFor = 0 }
        }
        let was = isSpeaking
        if !isSpeaking, loudFor >= attack { isSpeaking = true }
        if isSpeaking, quietFor >= release { isSpeaking = false }
        return was != isSpeaking
    }

    public static func rms(_ samples: UnsafePointer<Float>, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        return (sum / Float(count)).squareRoot()
    }
}

/// Moves the duck gain towards its target: down fast, up slowly.
public struct DuckFade {
    public private(set) var gain: Double = 1
    public init() {}

    public mutating func step(to target: Double, seconds: Double) {
        let speed = target < gain ? 1 / 0.25 : 1 / 0.9
        let move = speed * seconds
        gain = abs(target - gain) <= move ? target : gain + (target < gain ? -move : move)
    }

    public mutating func reset() { gain = 1 }
}

public extension AppMix {
    /// This mix with its volume lowered for the duck. The saved mix never changes.
    func ducked(_ gain: Double) -> AppMix {
        AppMix(volume: volume * gain, muted: muted, eq: eq, cleanVoice: cleanVoice)
    }
}

/// Ready-made EQ settings.
public enum EQPreset: String, CaseIterable, Identifiable {
    case flat, bass, voice, bright, warm, night
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .flat: return "Flat"
        case .bass: return "More bass"
        case .voice: return "Clear voices"
        case .bright: return "Bright"
        case .warm: return "Warm"
        case .night: return "Late night"
        }
    }

    public var eq: EQSettings {
        switch self {
        case .flat: return .flat
        case .bass: return EQSettings(bass: 6, mid: -1, treble: 1)
        case .voice: return EQSettings(bass: -5, mid: 4, treble: 2)
        case .bright: return EQSettings(bass: -1, mid: 0, treble: 5)
        case .warm: return EQSettings(bass: 3, mid: 1, treble: -3)
        case .night: return EQSettings(bass: -8, mid: 2, treble: -1)
        }
    }
}

/// A saved mix of every app, to bring back in one click.
public struct MixScene: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var mixes: MixStore

    public init(id: UUID = UUID(), name: String, mixes: MixStore) {
        self.id = id; self.name = name; self.mixes = mixes
    }

    public static func decode(_ data: Data?) -> [MixScene] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([MixScene].self, from: data)) ?? []
    }
}
