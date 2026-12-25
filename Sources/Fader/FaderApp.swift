import AppKit
import SwiftUI

@main
enum Main {
    /// `--showcase out.png [--dark]` shows the menu in a window and saves a picture of it
    /// (real Liquid Glass). `--snapshot out.png [--dark]` draws it offscreen instead.
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if let demo = Showcase.demoRequest {
            let model = MixerModel(preview: ())
            Showcase.record(path: demo.path, dark: demo.dark, duration: 15, step: { FaderDemo.step(model, at: $0) }) {
                MixerView(model: model)
            }
        }
        if let shot = Showcase.request {
            Showcase.run(path: shot.path, dark: shot.dark) {
                MixerView(model: MixerModel(preview: ()))
            }
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let ok = Snapshot.render(to: URL(fileURLWithPath: args[i + 1]), dark: args.contains("--dark"))
            exit(ok ? 0 : 1)
        }
        StudioNineUpdate.shared.start(name: "Fader")
        FaderApp.main()
    }
}

struct FaderApp: App {
    @StateObject private var model = MixerModel()

    var body: some Scene {
        MenuBarExtra {
            MixerView(model: model)
        } label: {
            Image(systemName: "slider.vertical.3")
        }
        .menuBarExtraStyle(.window)

        Window("Fader Settings", id: "settings") {
            SettingsView(model: model)
                .frame(minWidth: 640, minHeight: 440)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 680, height: 480)
        .settingsLaunchSuppressed()
    }
}

enum Snapshot {
    @MainActor
    static func render(to url: URL, dark: Bool) -> Bool {
        let scheme: ColorScheme = dark ? .dark : .light
        let background = dark ? Color(red: 0.13, green: 0.13, blue: 0.15) : Color(red: 0.97, green: 0.96, blue: 0.95)
        let view = MixerView(model: MixerModel(preview: ()))
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(1)
            .environment(\.colorScheme, scheme)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.isOpaque = false
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return false }
        do {
            try png.write(to: url)
            return true
        } catch {
            return false
        }
    }
}

extension Scene {
    /// Fader lives in the menu bar: its Settings window opens only when asked for, not at launch.
    func settingsLaunchSuppressed() -> some Scene {
        if #available(macOS 15.0, *) {
            return defaultLaunchBehavior(.suppressed)
        } else {
            return self
        }
    }
}
