import AppKit
import SwiftUI

/// `--showcase out.png [--dark]`: opens the menu in a real window over a colourful
/// backdrop, saves a picture of that window and quits. It is how the README
/// screenshots are made; unlike an offscreen render it shows real Liquid Glass and
/// standard controls.
enum Showcase {
    static var request: (path: String, dark: Bool)? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--showcase"), i + 1 < args.count else { return nil }
        return (args[i + 1], args.contains("--dark"))
    }

    @MainActor
    static func run<Content: View>(path: String, dark: Bool, @ViewBuilder content: () -> Content) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

        let root = ZStack {
            Backdrop(dark: dark)
            content().glassPanel().padding(48)
        }
        .environment(\.colorScheme, dark ? .dark : .light)

        let hosting = NSHostingView(rootView: root)
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        let number = window.windowNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            exit(capture(windowNumber: number, to: URL(fileURLWithPath: path)) ? 0 : 1)
        }
        app.run()
        exit(1)
    }

    /// Captures the window as the screen shows it. Tries Core Graphics first (no
    /// permission is needed for an app's own window), then `screencapture`.
    private static func capture(windowNumber: Int, to url: URL) -> Bool {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
           let symbol = dlsym(handle, "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: CreateImage.self)
            // Including just this window; bounds ignore framing (1) at best resolution (8).
            if let image = create(.null, 1 << 3, UInt32(windowNumber), 1 | 8)?.takeRetainedValue(),
               let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
               (try? png.write(to: url)) != nil {
                print("showcase: saved \(url.path) (\(image.width)x\(image.height))")
                return true
            }
        }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l\(windowNumber)", url.path]
        try? tool.run()
        tool.waitUntilExit()
        let ok = tool.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
        print(ok ? "showcase: saved \(url.path) with screencapture" : "showcase: could not capture the window")
        return ok
    }
}

/// Soft colour blobs, so the glass has something to bend.
private struct Backdrop: View {
    let dark: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: dark
                           ? [Color(red: 0.08, green: 0.10, blue: 0.24), Color(red: 0.30, green: 0.08, blue: 0.30)]
                           : [Color(red: 0.62, green: 0.80, blue: 1.00), Color(red: 1.00, green: 0.80, blue: 0.70)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            blob(Color(red: 1.0, green: 0.55, blue: 0.25), 300, x: -170, y: -220)
            blob(Color(red: 0.95, green: 0.30, blue: 0.55), 260, x: 190, y: 40)
            blob(Color(red: 0.20, green: 0.75, blue: 0.75), 280, x: -120, y: 260)
        }
    }

    private func blob(_ color: Color, _ size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle().fill(color.opacity(dark ? 0.55 : 0.75)).frame(width: size, height: size).blur(radius: 60).offset(x: x, y: y)
    }
}
