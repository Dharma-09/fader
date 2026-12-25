import FaderCore
import SwiftUI

struct MixerView: View {
    @ObservedObject var model: MixerModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.showDevices { deviceList }
            masterCard
            if let track = model.nowPlaying { NowPlayingCard(model: model, track: track) }
            if model.permission == .denied { permissionBanner }
            appsSection
            duckRow
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            Divider().opacity(0.6)
            footer
        }
        .padding(14)
        .frame(width: 340)
        .glassGroup(spacing: 10)
        .onAppear { model.menuOpened() }
        .onDisappear { model.menuClosed() }
    }

    // MARK: - Header and devices

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "slider.vertical.3")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.gradient))
            Text("Fader").font(.system(size: 15, weight: .semibold))
            Spacer()
            Button { model.showDevices.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: model.currentDeviceInfo?.symbol ?? "speaker.wave.2")
                    Text(model.currentDeviceInfo?.name ?? "No output").lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(model.showDevices ? 180 : 0))
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .glassCapsule()
                .frame(maxWidth: 190, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help("Choose where sound plays")
        }
    }

    private var deviceList: some View {
        VStack(spacing: 2) {
            ForEach(model.devices) { device in
                Button { model.select(device) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: device.symbol).frame(width: 18)
                        Text(device.name).lineLimit(1)
                        Spacer()
                        if device.id == model.currentDevice {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent2)
                        }
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassCard(cornerRadius: 14)
    }

    private var masterCard: some View {
        HStack(spacing: 10) {
            IconButton(symbol: masterSymbol, active: model.masterMuted, help: model.masterMuted ? "Unmute" : "Mute") {
                model.toggleMasterMute()
            }
            FaderSlider(value: Binding(get: { Double(model.masterVolume) }, set: { model.setMasterVolume(Float($0)) }),
                        dimmed: model.masterMuted || !model.hasMasterVolume)
                .disabled(!model.hasMasterVolume)
            Text(model.masterMuted ? "Muted" : "\(Int((model.masterVolume * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .padding(10)
        .glassCard(cornerRadius: 16)
    }

    private var masterSymbol: String {
        if model.masterMuted || model.masterVolume == 0 { return "speaker.slash.fill" }
        return model.masterVolume < 0.34 ? "speaker.wave.1.fill" : model.masterVolume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Allow Fader to change app volumes").font(.system(size: 12, weight: .semibold))
            Text("Turn on Fader in System Settings › Privacy & Security › Screen & System Audio Recording.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") { model.askForPermission() }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.accent2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14, tint: .orange)
    }

    // MARK: - Apps

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("APPS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).tracking(0.6)
                Spacer()
                if !model.apps.isEmpty {
                    Text("\(model.apps.filter(\.isPlaying).count) playing")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
            if model.apps.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "speaker.zzz").font(.system(size: 20)).foregroundStyle(.tertiary)
                    Text("No apps are playing sound").font(.system(size: 12)).foregroundStyle(.secondary)
                    Text("Play something and it shows up here.").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 4) {
                    ForEach(model.apps) { app in AppRowView(model: model, app: app) }
                }
            }
        }
    }

    // MARK: - Auto duck

    private var duckRow: some View {
        HStack(spacing: 8) {
            Image(systemName: model.isDucking ? "waveform" : "person.wave.2")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(model.isDucking ? AnyShapeStyle(Theme.accent2) : AnyShapeStyle(Color.secondary))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text("Auto duck").font(.system(size: 12, weight: .medium))
                Text(duckText).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
            FaderSwitch(isOn: model.duck.enabled) { model.duck.enabled.toggle() }
        }
        .padding(.horizontal, 8)
        .help("Lowers your other apps while someone speaks in a call")
    }

    private var duckText: String {
        guard model.duck.enabled else { return "Lower other apps when a call speaks" }
        if model.isDucking { return "Someone is speaking" }
        return model.callApp.map { "Listening to \($0)" } ?? "Waits for a call"
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Settings…") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            if !model.scenes.isEmpty {
                Menu("Scenes") {
                    ForEach(model.scenes) { scene in Button(scene.name) { model.apply(scene) } }
                }
                .menuStyle(.borderlessButton)
                .font(.system(size: 11))
                .fixedSize()
            }
            Spacer()
            Button { NSWorkspace.shared.open(URL(string: "https://getstudionine.com/?ref=fader")!) } label: {
                Text("studio nine").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accent2)
            }
            .buttonStyle(.plain)
            .help("Fader is free. More Mac apps from studio nine.")
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

struct AppRowView: View {
    @ObservedObject var model: MixerModel
    let app: MixerModel.AppRow

    private var expanded: Bool { model.expandedEQ == app.id }

    var body: some View {
        if expanded {
            row.glassCard(cornerRadius: 16)
        } else {
            row
        }
    }

    private var row: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                AppIcon(image: app.icon, size: 30)
                    .opacity(app.mix.muted ? 0.45 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        if app.isPlaying && !app.mix.muted {
                            Circle().fill(Color.green).frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                                .offset(x: 2, y: 2)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer()
                        Text(app.mix.muted ? "Muted" : Gain.percentText(volume: app.mix.volume))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(app.mix.volume > 1.005 && !app.mix.muted ? AnyShapeStyle(Theme.accent2) : AnyShapeStyle(Color.secondary))
                    }
                    FaderSlider(value: Binding(get: { app.mix.volume }, set: { model.setVolume($0, for: app.id) }),
                                range: 0...Gain.maxVolume, mark: 1, dimmed: app.mix.muted, height: 16)
                }
                IconButton(symbol: app.mix.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", size: 24,
                           active: app.mix.muted, help: app.mix.muted ? "Unmute" : "Mute") { model.toggleMute(app.id) }
                IconButton(symbol: "slider.horizontal.3", size: 24, active: expanded || !app.mix.eq.isFlat || app.mix.cleanVoice,
                           help: "Equalizer and voice clean-up") {
                    withAnimation(.easeOut(duration: 0.15)) { model.expandedEQ = expanded ? nil : app.id }
                }
            }
            if expanded { eqPanel }
        }
        .padding(8)
    }

    private var eqPanel: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clean up voices").font(.system(size: 11, weight: .medium))
                    Text("Removes fans, typing and street noise. Music sounds wrong with it.")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                FaderSwitch(isOn: app.mix.cleanVoice) { model.toggleCleanVoice(app.id) }
            }
            .padding(.bottom, 2)
            band("Bass", \.bass)
            band("Mid", \.mid)
            band("Treble", \.treble)
            HStack(spacing: 4) {
                Text("Preset").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                Menu(EQPreset.allCases.first { $0.eq == app.mix.eq }?.title ?? "Custom") {
                    ForEach(EQPreset.allCases) { p in Button(p.title) { model.setEQ(p.eq, for: app.id) } }
                }
                .menuStyle(.borderlessButton)
                .font(.system(size: 11))
                .fixedSize()
                Spacer()
            }
            HStack {
                Text("Volume above 100% is boosted, with a limiter so it never crackles.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset") { model.reset(app.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent2)
            }
            .padding(.top, 2)
        }
        .padding(.leading, 40)
    }

    private func band(_ name: String, _ key: WritableKeyPath<EQSettings, Double>) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
            FaderSlider(value: Binding(get: { app.mix.eq[keyPath: key] }, set: {
                var eq = app.mix.eq
                eq[keyPath: key] = $0
                model.setEQ(eq, for: app.id)
            }), range: EQSettings.range, mark: 0, fillFrom: 0, height: 14)
            Text(String(format: "%+.0f dB", app.mix.eq[keyPath: key]))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}

struct NowPlayingCard: View {
    @ObservedObject var model: MixerModel
    let track: NowPlaying.Track

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(image: model.isPreview ? previewIcon : track.player.icon, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if track.duration > 0 {
                    HStack(spacing: 6) {
                        Text(timeText(track.position)).frame(width: 30, alignment: .leading)
                        FaderSlider(value: Binding(get: { track.position / track.duration },
                                                   set: { model.seek(to: $0) }), height: 10)
                        Text(timeText(track.duration)).frame(width: 30, alignment: .trailing)
                    }
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 2) {
                control("backward.fill", .previous, 13)
                control(track.isPlaying ? "pause.fill" : "play.fill", .playPause, 17)
                control("forward.fill", .next, 13)
            }
        }
        .padding(10)
        .glassCard(cornerRadius: 16)
    }

    private var previewIcon: NSImage? {
        MixerModel.icon(at: "/System/Applications/Music.app")
    }

    private func control(_ symbol: String, _ command: NowPlaying.Command, _ size: CGFloat) -> some View {
        Button { model.player(command) } label: {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 26, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(command == .playPause ? "Play or pause" : command == .next ? "Next" : "Previous")
    }
}
