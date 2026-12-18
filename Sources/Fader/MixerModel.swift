import AppKit
import CoreAudio
import FaderCore
import ServiceManagement
import SwiftUI

/// Everything the menu shows, refreshed once a second.
final class MixerModel: ObservableObject {
    struct AppRow: Identifiable {
        let id: String // bundle id of the app the sound belongs to
        var name: String
        var icon: NSImage?
        var processObjects: [AudioObjectID]
        var isPlaying: Bool
        var mix: AppMix
    }

    enum Permission { case unknown, granted, denied }

    @Published private(set) var apps: [AppRow] = []
    @Published private(set) var devices: [OutputDevice] = []
    @Published private(set) var currentDevice: AudioObjectID = .unknown
    @Published var masterVolume: Float = 0.5
    @Published private(set) var masterMuted = false
    @Published private(set) var hasMasterVolume = true
    @Published private(set) var permission: Permission = .unknown
    @Published private(set) var nowPlaying: NowPlaying.Track?
    @Published private(set) var launchAtLogin = false
    @Published private(set) var problem: String?
    @Published var expandedEQ: String?
    @Published var showDevices = false

    let isPreview: Bool
    private var store: MixStore
    private var taps: [String: TapSession] = [:]
    private var lastHeard: [String: Date] = [:]
    private var timer: Timer?
    private var tick = 0
    private let defaults = UserDefaults.standard
    private static let storeKey = "mixes"

    init() {
        isPreview = false
        store = MixStore.decode(UserDefaults.standard.data(forKey: Self.storeKey))
        launchAtLogin = SMAppService.mainApp.status == .enabled
        permission = Self.map(AudioCapturePermission.status)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    /// Sample data for screenshots (`Fader --snapshot`). Touches no audio.
    init(preview: Void) {
        isPreview = true
        store = MixStore()
        permission = .granted
        let icon = Self.icon(at:)
        apps = [
            AppRow(id: "com.apple.Music", name: "Music", icon: icon("/System/Applications/Music.app"),
                   processObjects: [], isPlaying: true, mix: AppMix(volume: 1.15, eq: EQSettings(bass: 4, mid: -1, treble: 2))),
            AppRow(id: "com.apple.Safari", name: "Safari", icon: icon("/Applications/Safari.app"),
                   processObjects: [], isPlaying: true, mix: AppMix(volume: 0.55)),
            AppRow(id: "com.apple.FaceTime", name: "FaceTime", icon: icon("/System/Applications/FaceTime.app"),
                   processObjects: [], isPlaying: true, mix: AppMix(volume: 1)),
            AppRow(id: "com.apple.podcasts", name: "Podcasts", icon: icon("/System/Applications/Podcasts.app"),
                   processObjects: [], isPlaying: false, mix: AppMix(volume: 0.8, muted: true)),
        ]
        devices = [
            OutputDevice(id: 1, uid: "speakers", name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn),
            OutputDevice(id: 2, uid: "airpods", name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth),
        ]
        currentDevice = 2
        masterVolume = 0.62
        nowPlaying = NowPlaying.Track(player: .music, title: "Midnight City", artist: "M83",
                                      album: "Hurry Up, We're Dreaming", duration: 243, position: 98, isPlaying: true)
        expandedEQ = "com.apple.Music"
    }

    var currentDeviceInfo: OutputDevice? { devices.first { $0.id == currentDevice } }

    /// An app's icon for the screenshots. Resolves aliases (Safari is one on recent
    /// macOS), so the icon has no shortcut arrow.
    static func icon(at path: String) -> NSImage? {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return FileManager.default.fileExists(atPath: real) ? NSWorkspace.shared.icon(forFile: real) : nil
    }

    // MARK: - Refresh

    func refresh() {
        guard !isPreview else { return }
        tick += 1

        let device = Audio.defaultOutput
        if device != currentDevice { currentDevice = device }
        let list = Audio.outputDevices()
        if list != devices { devices = list }
        if let v = Audio.volume(of: device) {
            hasMasterVolume = Audio.canSetVolume(of: device)
            if abs(v - masterVolume) > 0.001 { masterVolume = v }
        } else {
            hasMasterVolume = false
        }
        masterMuted = Audio.isMuted(device)

        refreshApps()
        syncTaps()
        if tick % 2 == 1 { nowPlaying = NowPlaying.current() }
    }

    private func refreshApps() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let runningIDs = running.compactMap(\.bundleIdentifier)
        let now = Date()

        var grouped: [String: (objects: [AudioObjectID], playing: Bool)] = [:]
        for process in Audio.processes() where !process.bundleID.isEmpty {
            let owner = AppMatcher.owner(of: process.bundleID, among: runningIDs)
            var entry = grouped[owner] ?? ([], false)
            entry.objects.append(process.object)
            entry.playing = entry.playing || process.isPlaying
            grouped[owner] = entry
            if process.isPlaying { lastHeard[owner] = now }
        }

        // Show apps playing now, heard in the last 20 seconds, or set to something other than the default.
        var rows: [AppRow] = []
        for (owner, entry) in grouped {
            let mix = store.mix(for: owner)
            let recent = lastHeard[owner].map { now.timeIntervalSince($0) < 20 } ?? false
            guard entry.playing || recent || mix.needsProcessing else { continue }
            let app = running.first { $0.bundleIdentifier == owner }
                ?? NSRunningApplication.runningApplications(withBundleIdentifier: owner).first
            guard let app else { continue } // background helpers with no app of their own
            rows.append(AppRow(id: owner, name: app.localizedName ?? owner, icon: app.icon,
                               processObjects: entry.objects.sorted(), isPlaying: entry.playing, mix: mix))
        }
        rows.sort { ($0.isPlaying ? 0 : 1, $0.name.lowercased()) < ($1.isPlaying ? 0 : 1, $1.name.lowercased()) }

        let changed = rows.map { "\($0.id)|\($0.isPlaying)|\($0.processObjects)|\($0.mix.volume)|\($0.mix.muted)" }
            != apps.map { "\($0.id)|\($0.isPlaying)|\($0.processObjects)|\($0.mix.volume)|\($0.mix.muted)" }
        if changed { apps = rows }
    }

    /// Taps exactly the apps whose sound Fader has to change.
    private func syncTaps() {
        guard permission == .granted, let outputUID = Audio.uid(of: currentDevice) else {
            taps.removeAll()
            return
        }
        let wanted = Dictionary(uniqueKeysWithValues: apps.filter { $0.mix.needsProcessing && !$0.processObjects.isEmpty }.map { ($0.id, $0) })

        for id in taps.keys where wanted[id] == nil { taps[id] = nil }
        for (id, row) in wanted {
            if let tap = taps[id], tap.processObjects == row.processObjects, tap.outputUID == outputUID { continue }
            taps[id] = nil
            do {
                taps[id] = try TapSession(bundleID: id, processObjects: row.processObjects, outputUID: outputUID, mix: row.mix)
                problem = nil
            } catch {
                problem = "\(row.name): \(error)"
            }
        }
    }

    // MARK: - Actions

    func setVolume(_ volume: Double, for id: String) { change(id) { $0.volume = min(max(volume, 0), Gain.maxVolume) } }
    func toggleMute(_ id: String) { change(id) { $0.muted.toggle() } }
    func setEQ(_ eq: EQSettings, for id: String) { change(id) { $0.eq = eq } }
    func reset(_ id: String) { change(id) { $0 = .default } }

    private func change(_ id: String, _ edit: (inout AppMix) -> Void) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        var mix = apps[index].mix
        edit(&mix)
        apps[index].mix = mix
        guard !isPreview else { return }

        store.set(mix, for: id)
        defaults.set(store.encoded(), forKey: Self.storeKey)

        if let tap = taps[id], mix.needsProcessing {
            tap.update(mix)
        } else if mix.needsProcessing, permission != .granted {
            askForPermission()
        } else {
            syncTaps()
        }
    }

    func askForPermission() {
        if permission == .denied {
            NSWorkspace.shared.open(AudioCapturePermission.settingsURL)
            return
        }
        AudioCapturePermission.request { [weak self] granted in
            guard let self else { return }
            self.permission = granted ? .granted : .denied
            self.syncTaps()
        }
    }

    func setMasterVolume(_ value: Float) {
        masterVolume = value
        guard !isPreview else { return }
        Audio.setVolume(value, of: currentDevice)
        if masterMuted, value > 0 { toggleMasterMute() }
    }

    func toggleMasterMute() {
        masterMuted.toggle()
        guard !isPreview else { return }
        Audio.setMuted(masterMuted, currentDevice)
    }

    func select(_ device: OutputDevice) {
        showDevices = false
        guard !isPreview else { currentDevice = device.id; return }
        Audio.defaultOutput = device.id
        refresh()
    }

    func player(_ command: NowPlaying.Command) {
        guard let track = nowPlaying, !isPreview else { return }
        NowPlaying.send(command, to: track.player)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.nowPlaying = NowPlaying.current() }
    }

    func seek(to fraction: Double) {
        guard var track = nowPlaying, track.duration > 0 else { return }
        track.position = fraction * track.duration
        nowPlaying = track
        guard !isPreview else { return }
        NowPlaying.seek(track.player, to: track.position)
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard !isPreview else { launchAtLogin = on; return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Could not change Open at Login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private static func map(_ status: AudioCapturePermission.Status) -> Permission {
        switch status {
        case .granted: return .granted
        case .denied: return .denied
        case .unknown: return .unknown
        }
    }
}
