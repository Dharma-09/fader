import AppKit
import Foundation

/// Reads and controls Music and Spotify through AppleScript. Fader only talks to a
/// player that is already open, so it never launches one by itself.
enum NowPlaying {
    enum Player: String, CaseIterable {
        case music = "com.apple.Music"
        case spotify = "com.spotify.client"

        var name: String { self == .music ? "Music" : "Spotify" }

        var isRunning: Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty
        }

        var icon: NSImage? {
            NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).first?.icon
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
    }

    struct Track: Equatable {
        var player: Player
        var title: String
        var artist: String
        var album: String
        var duration: Double
        var position: Double
        var isPlaying: Bool
    }

    enum Command {
        case playPause, next, previous

        var script: String {
            switch self {
            case .playPause: return "playpause"
            case .next: return "next track"
            case .previous: return "previous track"
            }
        }
    }

    /// The track to show: a playing one first, else the first paused one.
    static func current() -> Track? {
        let tracks = Player.allCases.filter(\.isRunning).compactMap(read)
        return tracks.first(where: \.isPlaying) ?? tracks.first
    }

    static func send(_ command: Command, to player: Player) {
        guard player.isRunning else { return }
        run("tell application \"\(player.name)\" to \(command.script)")
    }

    static func seek(_ player: Player, to seconds: Double) {
        guard player.isRunning else { return }
        run("tell application \"\(player.name)\" to set player position to \(String(format: "%.1f", seconds))")
    }

    // MARK: -

    private static let separator = "‖"

    private static func readScript(_ player: Player) -> String {
        // Spotify reports duration in milliseconds, Music in seconds.
        let duration = player == .spotify ? "((duration of t) / 1000)" : "(duration of t)"
        return """
        tell application "\(player.name)"
            if player state is stopped then return "stopped"
            set t to current track
            set s to "\(separator)"
            return (player state as text) & s & (name of t) & s & (artist of t) & s & (album of t) & s & (\(duration) as text) & s & ((player position) as text)
        end tell
        """
    }

    private static func read(_ player: Player) -> Track? {
        guard let text = run(readScript(player)), text != "stopped" else { return nil }
        let parts = text.components(separatedBy: separator)
        guard parts.count == 6 else { return nil }
        // AppleScript writes numbers with the user's decimal separator.
        let number = { (s: String) in Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return Track(player: player, title: parts[1], artist: parts[2], album: parts[3],
                     duration: number(parts[4]), position: number(parts[5]), isPlaying: parts[0] == "playing")
    }

    private static var cache: [String: NSAppleScript] = [:]

    @discardableResult
    private static func run(_ source: String) -> String? {
        let script = cache[source] ?? {
            let s = NSAppleScript(source: source)!
            cache[source] = s
            return s
        }()
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result.stringValue : nil
    }
}
