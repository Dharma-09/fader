import AppKit
import AVFoundation
import SwiftUI

/// `--showcase out.png [--dark]`: opens the menu in a real window over a colourful
/// backdrop, saves a picture of that window and quits. It is how the README
/// screenshots are made; unlike an offscreen render it shows real Liquid Glass and
/// standard controls.
enum Showcase {
    static var request: (path: String, dark: Bool)? { argument("--showcase") }

    /// `--demo out.mp4 [--dark]`: plays a scripted demo in the window and records it.
    static var demoRequest: (path: String, dark: Bool)? { argument("--demo") }

    private static func argument(_ flag: String) -> (path: String, dark: Bool)? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return (args[i + 1], args.contains("--dark"))
    }

    @MainActor
    static func run<Content: View>(path: String, dark: Bool, @ViewBuilder content: () -> Content) -> Never {
        let window = present(dark: dark, content: content)
        let number = window.windowNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            exit(capture(windowNumber: number, to: URL(fileURLWithPath: path)) ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(1)
    }

    /// Records `duration` seconds of the window at 30 frames a second. `step` moves the
    /// sample data to the given time before each frame is captured, so the video is
    /// smooth however long each capture takes.
    @MainActor
    static func record<Content: View>(path: String, dark: Bool, duration: Double,
                                      step: @escaping (Double) -> Void,
                                      @ViewBuilder content: () -> Content) -> Never {
        let window = present(dark: dark, content: content)
        let recorder = Recorder(url: URL(fileURLWithPath: path), windowNumber: window.windowNumber,
                                frames: Int(duration * Recorder.fps), step: step)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { recorder.next() }
        NSApplication.shared.run()
        exit(1)
    }

    @MainActor
    private static func present<Content: View>(dark: Bool, @ViewBuilder content: () -> Content) -> NSWindow {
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
        return window
    }

    /// The window as the screen shows it. No permission is needed for an app's own window.
    static func windowImage(_ windowNumber: Int) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        // Just this window (1 << 3); bounds ignore framing (1), best resolution (8).
        return create(.null, 1 << 3, UInt32(windowNumber), 1 | 8)?.takeRetainedValue()
    }

    /// Captures the window as the screen shows it. Tries Core Graphics first (no
    /// permission is needed for an app's own window), then `screencapture`.
    private static func capture(windowNumber: Int, to url: URL) -> Bool {
        if let image = windowImage(windowNumber),
           let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
           (try? png.write(to: url)) != nil {
            print("showcase: saved \(url.path) (\(image.width)x\(image.height))")
            return true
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

/// Writes window captures to an H.264 video, one frame at a time.
private final class Recorder {
    static let fps = 30.0

    private let url: URL
    private let windowNumber: Int
    private let frames: Int
    private let step: (Double) -> Void
    private var frame = 0
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var size = CGSize.zero

    init(url: URL, windowNumber: Int, frames: Int, step: @escaping (Double) -> Void) {
        self.url = url
        self.windowNumber = windowNumber
        self.frames = frames
        self.step = step
    }

    func next() {
        step(Double(frame) / Self.fps)
        // Give SwiftUI and the window server a moment to draw the new state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [self] in
            guard let image = Showcase.windowImage(windowNumber), append(image) else {
                print("demo: could not capture frame \(frame)")
                exit(1)
            }
            frame += 1
            if frame < frames { next() } else { finish() }
        }
    }

    private func append(_ image: CGImage) -> Bool {
        if writer == nil {
            // H.264 wants even sizes.
            size = CGSize(width: image.width & ~1, height: image.height & ~1)
            try? FileManager.default.removeItem(at: url)
            guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
            ]
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            i.expectsMediaDataInRealTime = false
            let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ])
            w.add(i)
            guard w.startWriting() else { return false }
            w.startSession(atSourceTime: .zero)
            writer = w; input = i; adaptor = a
        }
        guard let adaptor, let input, let pool = adaptor.pixelBufferPool else { return false }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return false }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        context?.draw(image, in: CGRect(origin: .zero, size: size))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { usleep(2_000) }
        return adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(Self.fps)))
    }

    private func finish() {
        input?.markAsFinished()
        writer?.finishWriting { [self] in
            let ok = writer?.status == .completed
            print(ok ? "demo: saved \(url.path) (\(frames) frames, \(Int(size.width))x\(Int(size.height)))" : "demo: \(String(describing: writer?.error))")
            exit(ok ? 0 : 1)
        }
    }
}
