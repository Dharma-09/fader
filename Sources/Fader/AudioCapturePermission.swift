import Foundation

/// The "Screen & System Audio Recording" permission that process taps need.
///
/// macOS has no public call to read it, so this asks the TCC framework directly, as
/// other open-source process-tap apps do. If that is not possible, Fader goes ahead
/// and macOS shows its own prompt.
enum AudioCapturePermission {
    enum Status { case unknown, granted, denied }

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    static var status: Status {
        guard let handle, let sym = dlsym(handle, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(sym, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }

    static func request(_ done: @escaping (Bool) -> Void) {
        guard let handle, let sym = dlsym(handle, "TCCAccessRequest") else {
            DispatchQueue.main.async { done(true) }
            return
        }
        unsafeBitCast(sym, to: Request.self)(service, nil) { granted in
            DispatchQueue.main.async { done(granted) }
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
}
