import AppKit
import CoreAudio
import FaderCore
import ServiceManagement
import SwiftUI

/// Everything the menu shows.
///
/// To save battery it doesn't poll: Core Audio listeners and the players' own
/// notifications say when to refresh. Only while the menu is open does it also
/// check once a second, to move the track position along.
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
    @Published var duck = DuckSettings() {
        didSet {
            guard duck != oldValue, !isPreview else { return }
            defaults.set(duck.encoded(), forKey: Self.duckKey)
            if duck.enabled, permission != .granted { askForPermission() }
            syncTaps()
            startFade()
        }
    }
    /// Someone is speaking in a call, so the other apps are lowered.
    @Published private(set) var isDucking = false
    /// The app the call is in, or nil.
    @Published private(set) var callApp: String?
    @Published private(set) var scenes: [MixScene] = []

    let isPreview: Bool
    private var store: MixStore
    private var taps: [String: TapSession] = [:]
    private var lastHeard: [String: Date] = [:]
    private let listeners = AudioListeners()
    private var refreshPending = false
    private var expiryTimer: Timer?
    private var openTimer: Timer?
    private var menuOpen = false
    private var callID: String?
    private var callObjects: [AudioObjectID] = []
    private var meter: CallMeter?
    private var fade = DuckFade()
    private var fadeTimer: Timer?
    private let defaults = UserDefaults.standard
    private static let storeKey = "mixes"
    private static let duckKey = "duck"
    private static let scenesKey = "scenes"

    init() {
        isPreview = false
        store = MixStore.decode(UserDefaults.standard.data(forKey: Self.storeKey))
        duck = DuckSettings.decode(UserDefaults.standard.data(forKey: Self.duckKey))
        scenes = MixScene.decode(UserDefaults.standard.data(forKey: Self.scenesKey))
        launchAtLogin = SMAppService.mainApp.status == .enabled
        permission = Self.map(AudioCapturePermission.status)
        listeners.onChange = { [weak self] in self?.scheduleRefresh() }
        listeners.watchSystem()
        refresh()
        watchPlayers()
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

    /// Several Core Audio changes often arrive together; refresh once for all of them.
    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.refreshPending = false
            self?.refresh()
        }
    }

    func refresh() {
        guard !isPreview else { return }

        let device = Audio.defaultOutput
        listeners.watch(device: device)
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
    }

    private func refreshApps() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let runningIDs = running.compactMap(\.bundleIdentifier)
        let now = Date()

        let processes = Audio.processes()
        listeners.watch(processes: processes.map(\.object))
        let wasPlaying = Set(apps.filter(\.isPlaying).map(\.id))

        var grouped: [String: (objects: [AudioObjectID], playing: Bool, recording: Bool)] = [:]
        for process in processes where !process.bundleID.isEmpty {
            let owner = AppMatcher.owner(of: process.bundleID, among: runningIDs)
            var entry = grouped[owner] ?? ([], false, false)
            entry.objects.append(process.object)
            entry.playing = entry.playing || process.isPlaying
            entry.recording = entry.recording || process.isRecording
            grouped[owner] = entry
            if process.isPlaying { lastHeard[owner] = now }
        }
        let call = grouped.filter { CallApps.inCall(bundleID: $0.key, isPlaying: $0.value.playing, usesMicrophone: $0.value.recording) }
            .min { $0.key < $1.key }
        callID = call?.key
        callObjects = call?.value.objects.sorted() ?? []
        let callName = callID.flatMap { id in running.first { $0.bundleIdentifier == id }?.localizedName }
        if callName != callApp { callApp = callName }

        // An app that just went quiet stays listed for a little while.
        for owner in wasPlaying where grouped[owner]?.playing != true { lastHeard[owner] = now }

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

        let changed = rows.map { "\($0.id)|\($0.isPlaying)|\($0.processObjects)|\($0.mix.volume)|\($0.mix.muted)|\($0.mix.cleanVoice)" }
            != apps.map { "\($0.id)|\($0.isPlaying)|\($0.processObjects)|\($0.mix.volume)|\($0.mix.muted)|\($0.mix.cleanVoice)" }
        if changed { apps = rows }
        scheduleExpiry(now: now)
    }

    /// Wakes once when the next quiet app should drop off the list.
    private func scheduleExpiry(now: Date) {
        expiryTimer?.invalidate()
        expiryTimer = nil
        let next = apps.filter { !$0.isPlaying && !$0.mix.needsProcessing }
            .compactMap { lastHeard[$0.id]?.addingTimeInterval(20.5) }
            .filter { $0 > now }
            .min()
        guard let next else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.refresh() }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    // MARK: - Menu open and players

    /// While the menu is open, refresh every second (with slack, so macOS can group
    /// wake-ups) and move the track position along. Closed, nothing runs.
    func menuOpened() {
        guard !isPreview, !menuOpen else { return }
        menuOpen = true
        refresh()
        refreshNowPlaying()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.openTick() }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        openTimer = timer
    }

    func menuClosed() {
        menuOpen = false
        openTimer?.invalidate()
        openTimer = nil
    }

    private func openTick() {
        refresh()
        if var track = nowPlaying, track.isPlaying, track.duration > 0 {
            track.position = min(track.position + 1, track.duration)
            nowPlaying = track
        }
    }

    /// Music and Spotify announce every play, pause and track change, so Fader asks
    /// them for details only then, never on a timer.
    private func watchPlayers() {
        let center = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            center.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                self?.refreshNowPlaying()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let id = app?.bundleIdentifier, NowPlaying.Player(rawValue: id) != nil else { return }
                // A player that just opened needs a moment before it answers.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refreshNowPlaying() }
            }
        }
        refreshNowPlaying()
    }

    private func refreshNowPlaying() {
        guard !isPreview else { return }
        nowPlaying = NowPlaying.current()
    }

    /// Taps exactly the apps whose sound Fader has to change.
    private func syncTaps() {
        guard permission == .granted, let outputUID = Audio.uid(of: currentDevice) else {
            taps.removeAll()
            meter = nil
            setDucking(false)
            return
        }
        syncMeter(outputUID: outputUID)
        let wanted = Dictionary(uniqueKeysWithValues: apps.filter { needsTap($0) && !$0.processObjects.isEmpty }.map { ($0.id, $0) })

        for id in taps.keys where wanted[id] == nil { taps[id] = nil }
        for (id, row) in wanted {
            if let tap = taps[id], tap.processObjects == row.processObjects, tap.outputUID == outputUID,
               tap.cleansVoice == row.mix.cleanVoice { continue }
            taps[id] = nil
            do {
                taps[id] = try TapSession(bundleID: id, processObjects: row.processObjects, outputUID: outputUID, mix: heard(row))
                problem = taps[id]?.cleanUpFailed == true ? "\(row.name): voice clean-up doesn't work with this output." : nil
            } catch {
                problem = "\(row.name): \(error)"
            }
        }
    }

    // MARK: - Auto duck

    /// During a call the playing apps are tapped from the start, so the volume can glide
    /// down the moment someone speaks, with no gap in the sound.
    private func needsTap(_ row: AppRow) -> Bool {
        row.mix.needsProcessing || (meter != nil && row.id != callID && row.isPlaying)
    }

    /// What the app sounds like right now: its own mix, lowered while someone speaks.
    private func heard(_ row: AppRow) -> AppMix {
        row.id == callID ? row.mix : row.mix.ducked(fade.gain)
    }

    private func syncMeter(outputUID: String) {
        guard duck.enabled, callID != nil, !callObjects.isEmpty else {
            meter = nil
            setDucking(false)
            return
        }
        if let meter, meter.processObjects == callObjects, meter.outputUID == outputUID { return }
        meter = nil
        setDucking(false)
        meter = CallMeter(processObjects: callObjects, outputUID: outputUID) { [weak self] speaking in
            guard let self, self.meter != nil else { return }
            self.setDucking(speaking)
        }
    }

    private func setDucking(_ on: Bool) {
        guard on != isDucking else { return }
        isDucking = on
        startFade()
    }

    private func startFade() {
        guard fadeTimer == nil, fade.gain != duckTarget else { return }
        let step = 0.03
        let timer = Timer(timeInterval: step, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.fade.step(to: self.duckTarget, seconds: step)
            for row in self.apps { self.taps[row.id]?.update(self.heard(row)) }
            if self.fade.gain == self.duckTarget {
                timer.invalidate()
                self.fadeTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private var duckTarget: Double { isDucking ? duck.level : 1 }

    // MARK: - Scenes

    func saveScene(named name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let i = scenes.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            scenes[i].mixes = store
        } else {
            scenes.append(MixScene(name: name, mixes: store))
        }
        saveScenes()
    }

    func removeScene(_ scene: MixScene) {
        scenes.removeAll { $0.id == scene.id }
        saveScenes()
    }

    /// Every app takes the volume, mute and EQ it had when the scene was saved.
    func apply(_ scene: MixScene) {
        store = scene.mixes
        defaults.set(store.encoded(), forKey: Self.storeKey)
        for i in apps.indices {
            apps[i].mix = store.mix(for: apps[i].id)
            taps[apps[i].id]?.update(heard(apps[i]))
        }
        refresh()
    }

    private func saveScenes() {
        guard !isPreview else { return }
        defaults.set(try? JSONEncoder().encode(scenes), forKey: Self.scenesKey)
    }

    // MARK: - Actions

    func setVolume(_ volume: Double, for id: String) { change(id) { $0.volume = min(max(volume, 0), Gain.maxVolume) } }
    func toggleMute(_ id: String) { change(id) { $0.muted.toggle() } }
    func setEQ(_ eq: EQSettings, for id: String) { change(id) { $0.eq = eq } }
    /// Removes the noise behind the voices in an app's sound.
    func toggleCleanVoice(_ id: String) { change(id) { $0.cleanVoice.toggle() } }
    func reset(_ id: String) { change(id) { $0 = .default } }

    private func change(_ id: String, _ edit: (inout AppMix) -> Void) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        var mix = apps[index].mix
        edit(&mix)
        apps[index].mix = mix
        guard !isPreview else { return }

        store.set(mix, for: id)
        defaults.set(store.encoded(), forKey: Self.storeKey)

        if let tap = taps[id], needsTap(apps[index]), tap.cleansVoice == mix.cleanVoice {
            tap.update(heard(apps[index]))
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refreshNowPlaying() }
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
