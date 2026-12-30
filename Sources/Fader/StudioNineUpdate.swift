// Tells people about a new version, the same way in every studio nine app: a quiet check once a day, then a small
// window with what is new, Update Now and Later.
//
// THIS FILE IS SHARED. The master copy is StudioNine/shared/StudioNineUpdate.swift; tools/sync-license.sh copies it into
// each Swift app. LicenseGate.begin starts it in the paid apps; the free ones call start(name:) themselves.
//
// The newest version, and the checksum of its disk image, come from the app's cask in the public tap: one small file.
// Update Now installs only an app signed by studio nine with this app's own bundle id. A copy that Homebrew installed
// shows the brew command instead, so Homebrew keeps knowing what is installed. App Store builds leave all of this out.

#if !APPSTORE
import AppKit
import CryptoKit
import SwiftUI

@MainActor
final class StudioNineUpdate: ObservableObject {
    static let shared = StudioNineUpdate()

    struct Release: Equatable {
        var version: String
        var sha256: String
        var notes: [String] = []
    }

    enum Step: Equatable { case idle, checking, current, working(String), failed(String) }

    nonisolated static let repo = "getstudionine/studionine"
    /// studio nine's Apple Developer team.
    nonisolated static let team = "53S8QM2998"
    private static let checksKey = "studioNineUpdateChecks", laterKey = "studioNineUpdateLater", lastKey = "studioNineUpdateChecked"
    private static let day: TimeInterval = 86_400

    @Published private(set) var release: Release?
    @Published private(set) var step = Step.idle
    @Published var checks = UserDefaults.standard.object(forKey: StudioNineUpdate.checksKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(checks, forKey: Self.checksKey) }
    }

    private(set) var name = ""
    private var timer: Timer?
    private var window: NSWindow?

    /// "magic-cursor" and "MagicCursor": how the tap names the cask and its disk image.
    private var cask: String { name.lowercased().replacingOccurrences(of: " ", with: "-") }
    private var stem: String { name.replacingOccurrences(of: " ", with: "") }

    nonisolated static var installed: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// True when this start follows an update, whoever installed it (this file, the launcher or Homebrew): then the app
    /// opens no window, so it goes back to how it was. macOS reports such a restart like one by the person, so the
    /// signs are the app's own files, put here in the last two minutes, and a version other than the last one that ran.
    /// Read first in start(name:), which then notes the version.
    nonisolated static let justUpdated: Bool = {
        var info = stat()
        guard Bundle.main.bundleURL.pathExtension == "app",
              stat(Bundle.main.bundlePath + "/Contents/Info.plist", &info) == 0 else { return false }
        let defaults = UserDefaults.standard
        return followsUpdate(installedAgo: Date().timeIntervalSince1970 - Double(info.st_ctimespec.tv_sec), version: installed,
                             lastRun: defaults.string(forKey: "studioNineLastVersion"),
                             ranBefore: defaults.double(forKey: "studioNineUpdateChecked") > 0)
    }()

    /// `ranBefore`: versions from before the last version was noted left only the time of their update check.
    nonisolated static func followsUpdate(installedAgo: TimeInterval, version: String, lastRun: String?, ranBefore: Bool) -> Bool {
        guard installedAgo < 120 else { return false }
        return lastRun.map { $0 != version } ?? ranBefore
    }

    /// Starts the daily check. The first one waits half a minute, so it is never in the way of opening the app.
    func start(name: String) {
        guard timer == nil, Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        self.name = name
        _ = Self.justUpdated   // before the version is noted
        UserDefaults.standard.set(Self.installed, forKey: "studioNineLastVersion")
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.checkIfDue() }
        // Hourly, so a Mac that was asleep at the time catches up.
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkIfDue() } }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func checkIfDue() {
        guard checks, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: Self.lastKey) > Self.day - 1800 else { return }
        Task { await check(asked: false) }
    }

    /// `asked`: from the Check Now button, which shows the window even for a version put off with Later.
    func check(asked: Bool) async {
        if case .working = step { return }
        if asked { step = .checking }
        do {
            var found = try await Self.newest(cask: cask)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastKey)
            guard Self.isNewer(found.version, than: Self.installed) else {
                release = nil
                step = asked ? .current : .idle
                return
            }
            found.notes = await Self.notes(tag: "\(cask)-v\(found.version)")
            release = found
            step = .idle
            if asked || !isPutOff(found.version) { show() }
        } catch {
            if asked { step = .failed("Could not check. Are you online?") }
        }
    }

    // MARK: Later

    func later() {
        if let release { UserDefaults.standard.set("\(release.version)|\(Date().timeIntervalSince1970 + Self.day * 3)", forKey: Self.laterKey) }
        window?.close()
    }

    private func isPutOff(_ version: String) -> Bool {
        let parts = (UserDefaults.standard.string(forKey: Self.laterKey) ?? "").split(separator: "|")
        return parts.count == 2 && parts[0] == version && (Double(parts[1]) ?? 0) > Date().timeIntervalSince1970
    }

    // MARK: finding

    nonisolated static func isNewer(_ version: String, than other: String) -> Bool { version.compare(other, options: .numeric) == .orderedDescending }

    nonisolated static func newest(cask: String) async throws -> Release {
        let text = try await fetch("https://raw.githubusercontent.com/\(repo)/main/Casks/\(cask).rb")
        guard let release = read(cask: text) else { throw URLError(.cannotParseResponse) }
        return release
    }

    /// The version and checksum in a Homebrew cask.
    nonisolated static func read(cask text: String) -> Release? {
        func value(_ key: String, _ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: "(?m)^\\s*\(key) \"(\(pattern))\""),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
        guard let version = value("version", "[0-9]+(?:\\.[0-9]+)+"), let sha = value("sha256", "[0-9a-f]{64}") else { return nil }
        return Release(version: version, sha256: sha)
    }

    /// What is new, from the release's page: its lines that begin with a dash. None is fine.
    private nonisolated static func notes(tag: String) async -> [String] {
        guard let text = try? await fetch("https://api.github.com/repos/\(repo)/releases/tags/\(tag)"),
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let body = json["body"] as? String else { return [] }
        return body.components(separatedBy: .newlines).filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
    }

    private nonisolated static func fetch(_ address: String) async throws -> String {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("studio-nine-update", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
        return text
    }

    // MARK: installing

    var brewCommand: String { "brew update && brew upgrade --cask \(cask)" }

    /// Homebrew put this copy here: it lists the cask, and this is the copy in Applications.
    var isFromHomebrew: Bool {
        Bundle.main.bundleURL.deletingLastPathComponent().path == "/Applications"
            && ["/opt/homebrew/Caskroom/", "/usr/local/Caskroom/"].contains { FileManager.default.fileExists(atPath: $0 + cask) }
    }

    func copyBrewCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(brewCommand, forType: .string)
    }

    /// The website's page for this app, for when it cannot update itself.
    func openPage() {
        if let url = URL(string: "https://getstudionine.com/\(cask)") { NSWorkspace.shared.open(url) }
    }

    func install() {
        guard let release else { return }
        if case .working = step { return }
        step = .working("Downloading…")
        let stem = stem, name = name
        let address = "https://github.com/\(Self.repo)/releases/download/\(cask)-v\(release.version)/\(stem)-\(release.version).dmg"
        Task {
            do {
                try await Self.replace(Bundle.main.bundleURL, from: address, release: release, app: "\(name).app") { line in self.step = .working(line) }
                step = .working("Restarting…")
                Self.reopenAfterQuit()
                NSApp.terminate(nil)
            } catch {
                step = .failed((error as? Problem)?.text ?? "Could not update: \(error.localizedDescription)")
            }
        }
    }

    struct Problem: Error { var text: String }

    /// Downloads the disk image, checks it, and puts its app in the place of `target`. The old app comes back if that fails.
    nonisolated static func replace(_ target: URL, from address: String, release: Release, app: String,
                                    progress: @escaping @MainActor (String) -> Void) async throws {
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path), fm.isWritableFile(atPath: target.path) else {
            throw Problem(text: "This copy can't replace itself where it is now. Move it to Applications, open it from there and try again.")
        }
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        let work = fm.temporaryDirectory.appendingPathComponent("studio-nine-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let (download, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let dmg = work.appendingPathComponent("update.dmg")
        try fm.moveItem(at: download, to: dmg)

        await progress("Checking…")
        guard SHA256.hash(data: try Data(contentsOf: dmg, options: .mappedIfSafe)).map({ String(format: "%02x", $0) }).joined() == release.sha256 else {
            throw Problem(text: "The download is not the file studio nine published, so it was not installed.")
        }
        let disk = work.appendingPathComponent("disk"), new = work.appendingPathComponent("new.app")
        guard await run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", disk.path, dmg.path]) == 0 else {
            throw Problem(text: "The download could not be opened.")
        }
        let copied = await run("/usr/bin/ditto", [disk.appendingPathComponent(app).path, new.path])
        _ = await run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", disk.path])
        guard copied == 0 else { throw Problem(text: "The download has no app in it.") }
        guard isOurs(new, id: Bundle(url: target)?.bundleIdentifier),
              Bundle(url: new)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version else {
            throw Problem(text: "The download is not signed by studio nine, so it was not installed.")
        }

        await progress("Installing…")
        let old = work.appendingPathComponent("old.app")
        try fm.moveItem(at: target, to: old)
        do { try fm.moveItem(at: new, to: target) } catch {
            try? fm.removeItem(at: target)
            try? fm.moveItem(at: old, to: target)
            throw error
        }
    }

    /// Validly signed by studio nine's team through Apple, and the same app as this one.
    nonisolated static func isOurs(_ app: URL, id: String?) -> Bool {
        guard let id, !id.contains("\"") else { return false }
        var code: SecStaticCode?, rule: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(id)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) == errSecSuccess
    }

    /// Waits for this copy to quit (it may first save), then opens the new one in its place.
    private static func reopenAfterQuit() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "i=0; while kill -0 \"$1\" 2>/dev/null; do i=$((i+1)); [ $i -gt 3000 ] && exit; sleep 0.2; done; /usr/bin/open \"$2\"",
                             "sh", "\(getpid())", Bundle.main.bundleURL.path]
        try? process.run()
    }

    private nonisolated static func run(_ tool: String, _ args: [String]) async -> Int32 {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = args
                guard (try? process.run()) != nil else { return done.resume(returning: -1) }
                process.waitUntilExit()
                done.resume(returning: process.terminationStatus)
            }
        }
    }

    // MARK: the window

    /// Comes up in front without taking the keyboard from the app in use.
    private func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200), styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "\(name) Update"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            window = w
        }
        guard let window else { return }
        let host = NSHostingView(rootView: StudioNineUpdateView())
        window.contentView = host
        window.setContentSize(host.fittingSize)
        if !window.isVisible { window.center() }
        window.orderFrontRegardless()
    }
}

struct StudioNineUpdateView: View {
    @ObservedObject private var update = StudioNineUpdate.shared

    private var isWorking: Bool { if case .working = update.step { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(update.name) \(update.release?.version ?? "") is available").font(.system(size: 15, weight: .semibold))
                    Text("You have \(StudioNineUpdate.installed).").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            if let notes = update.release?.notes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(notes.prefix(6).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text("•").foregroundStyle(.secondary)
                            Text(line).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.system(size: 12.5))
            }
            if update.isFromHomebrew {
                Text("Homebrew installed this copy. Run this in Terminal:").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(update.brewCommand).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            }
            if case .failed(let why) = update.step {
                HStack(alignment: .firstTextBaseline) {
                    Text(why).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Button("Download Page") { update.openPage() }.buttonStyle(.link)
                }
            }
            HStack {
                if case .working(let line) = update.step {
                    ProgressView().controlSize(.small)
                    Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Later") { update.later() }.disabled(isWorking)
                if update.isFromHomebrew {
                    Button("Copy Command") { update.copyBrewCommand() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Update Now") { update.install() }.keyboardShortcut(.defaultAction).disabled(isWorking)
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 18)
        .frame(width: 440, alignment: .leading)
    }
}

/// In Settings: the switch, and a check right now.
struct StudioNineUpdateRows: View {
    @ObservedObject private var update = StudioNineUpdate.shared

    private var line: String {
        switch update.step {
        case .checking: return "Checking…"
        case .current: return "You have the newest version, \(StudioNineUpdate.installed)."
        case .working(let what): return what
        case .failed(let why): return why
        case .idle: return update.release.map { "Version \($0.version) is available." } ?? "You have version \(StudioNineUpdate.installed)."
        }
    }

    var body: some View {
        Toggle("Check for updates every day", isOn: $update.checks).toggleStyle(.switch).controlSize(.small)
        HStack {
            Text(line).foregroundStyle(.secondary)
            Spacer()
            Button("Check Now") { Task { await update.check(asked: true) } }.disabled(update.step == .checking)
        }
    }
}
#else
/// The App Store updates its own copies.
enum StudioNineUpdate { static let justUpdated = false }
#endif
