import FaderCore
import Foundation

/// The scripted demo for `--demo`: what the sample mixer does at each moment.
enum FaderDemo {
    static func step(_ m: MixerModel, at t: Double) {
        // 0 before `from`, 1 after `to`, eased in between.
        func p(_ from: Double, _ to: Double) -> Double {
            let x = min(max((t - from) / (to - from), 0), 1)
            return x * x * (3 - 2 * x)
        }
        m.setVolume(0.55 - 0.35 * p(1, 3), for: "com.apple.Safari")
        m.setVolume(1.15 + 0.45 * p(3.5, 5.5), for: "com.apple.Music")
        m.setEQ(EQSettings(bass: 4 + 5 * p(6, 8), mid: -1 + 2 * p(7, 8.5), treble: 2 + 3 * p(6.5, 8.5)), for: "com.apple.Music")
        let podcastsMuted = t < 9.5
        if m.apps.first(where: { $0.id == "com.apple.podcasts" })?.mix.muted != podcastsMuted {
            m.toggleMute("com.apple.podcasts")
        }
        m.setMasterVolume(Float(0.62 - 0.17 * p(10, 11.5)))
        if t >= 12, t < 13.4 { m.showDevices = true }
        if t >= 13.4, m.currentDevice != 1, let speakers = m.devices.first { m.select(speakers) }
        m.seek(to: (98 + t) / 243)
    }
}
