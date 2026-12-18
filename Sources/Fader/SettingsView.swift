import FaderCore
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, permission, about
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .permission: "Permission"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .permission: "hand.raised"
        case .about: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .permission: .blue
        case .about: Theme.accent2
        }
    }
}

/// The settings window, laid out like System Settings: a sidebar of panes and a grouped form.
struct SettingsView: View {
    @ObservedObject var model: MixerModel
    @State private var pane: SettingsPane = .general
    @State private var search = ""

    private var panes: [SettingsPane] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return SettingsPane.allCases }
        return SettingsPane.allCases.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<SettingsPane?>(get: { pane }, set: { if let p = $0 { pane = p } })) {
                ForEach(panes) { p in
                    Label {
                        Text(p.title)
                    } icon: {
                        SettingsIcon(symbol: p.symbol, tint: p.tint)
                    }
                    .tag(p)
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $search, placement: .sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            Group {
                switch pane {
                case .general: general
                case .permission: permission
                case .about: about
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .navigationTitle(pane.title)
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            } footer: {
                Text("Fader sits in the menu bar. Click its icon to change the volume of each app.")
                    .foregroundStyle(.secondary)
            }
            Section("Output") {
                if model.devices.isEmpty {
                    LabeledContent("Play sound on", value: "No output")
                } else {
                    Picker("Play sound on", selection: Binding(
                        get: { model.currentDevice },
                        set: { id in if let d = model.devices.first(where: { $0.id == id }) { model.select(d) } }
                    )) {
                        ForEach(model.devices) { d in
                            Label(d.name, systemImage: d.symbol).tag(d.id)
                        }
                    }
                }
            }
        }
    }

    private var permission: some View {
        Form {
            Section {
                LabeledContent("System audio") {
                    switch model.permission {
                    case .granted:
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied:
                        Button("Open System Settings…") { model.askForPermission() }
                    case .unknown:
                        Button("Allow…") { model.askForPermission() }
                    }
                }
            } footer: {
                Text("To change the volume of one app, Fader needs Screen & System Audio Recording, in System Settings › Privacy & Security. Fader never records or sends sound.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var about: some View {
        Form {
            Section {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fader is free and open source, from studio nine.")
                        .foregroundStyle(.secondary)
                    Link("Get studio nine: more small Mac apps →", destination: URL(string: "https://getstudionine.com/?ref=fader")!)
                }
            }
        }
    }
}

/// A small coloured rounded square with a white symbol, as in System Settings.
struct SettingsIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
