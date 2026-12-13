import Foundation
import AppKit
import CompanionKit

/// Controls Apple Music or Spotify on this Mac and reports what is playing. Uses AppleScript, so macOS asks
/// once for permission to control each app; the apps are only queried while they are already running.
@MainActor
final class MusicBridge: ObservableObject {
    struct NowPlaying: Equatable {
        var app: String, title: String, artist: String, album: String
        var duration: Int, position: Double, playing: Bool
    }
    @Published private(set) var nowPlaying: NowPlaying?
    @Published var lastError: String?

    private let players: [(name: String, bundle: String)] = [("Music", "com.apple.Music"), ("Spotify", "com.spotify.client")]

    private func running(_ bundle: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundle }
    }

    @discardableResult
    private func run(_ source: String) -> String? {
        var err: NSDictionary?
        let r = NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err { lastError = (err[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"; return nil }
        return r?.stringValue
    }

    /// Reads what is playing. Apple Music / Spotify are asked directly; anything else (browsers, VLC, …) is
    /// read from the system-wide Now Playing info when macOS provides it.
    func refresh() { Task { await refreshAsync() } }

    func refreshAsync() async {
        var best = scriptedPlayer()
        if best?.playing != true, let sys = await SystemNowPlaying.fetch(), sys.playing || best == nil {
            best = NowPlaying(app: "System", title: sys.title, artist: sys.artist, album: sys.album,
                              duration: sys.duration, position: sys.position, playing: sys.playing)
        }
        if best != nowPlaying { nowPlaying = best }
    }

    private func scriptedPlayer() -> NowPlaying? {
        var best: NowPlaying?
        for p in players where running(p.bundle) {
            let durationExpr = p.name == "Spotify" ? "((duration of current track) / 1000) as integer" : "(duration of current track) as integer"
            let src = """
            tell application "\(p.name)"
              if player state is stopped then return ""
              set st to (player state is playing)
              return (name of current track) & "\\t" & (artist of current track) & "\\t" & (album of current track) & "\\t" & (\(durationExpr)) & "\\t" & (player position) & "\\t" & (st as text)
            end tell
            """
            guard let out = run(src), !out.isEmpty else { continue }
            let f = out.components(separatedBy: "\t")
            guard f.count >= 6 else { continue }
            let np = NowPlaying(app: p.name, title: f[0], artist: f[1], album: f[2], duration: Int(Double(f[3]) ?? 0),
                                position: Double(f[4].replacingOccurrences(of: ",", with: ".")) ?? 0, playing: f[5] == "true")
            if best == nil || (np.playing && !(best?.playing ?? false)) { best = np }
        }
        return best
    }

    @Published var accessibilityGranted = MediaKeys.isTrusted()

    func requestAccessibility() { accessibilityGranted = MediaKeys.isTrusted(prompt: true) }

    func perform(_ command: MusicCommand) {
        switch command {
        case .volumeUp, .volumeDown:
            let delta = command == .volumeUp ? 6 : -6
            run("set v to (output volume of (get volume settings)) + (\(delta))\nif v > 100 then set v to 100\nif v < 0 then set v to 0\nset volume output volume v")
        default:
            if let app = nowPlaying?.app, app == "Music" || app == "Spotify" {
                let verb: String
                switch command {
                case .togglePlayPause: verb = "playpause"
                case .next: verb = "next track"
                case .previous: verb = "previous track"
                case .play: verb = "play"
                case .pause: verb = "pause"
                default: return
                }
                run("tell application \"\(app)\" to \(verb)")
            } else {
                // Browsers and other players: whichever app owns playback receives the media key.
                accessibilityGranted = MediaKeys.isTrusted()
                let key: MediaKeys.Key
                switch command {
                case .togglePlayPause, .play, .pause: key = .playPause
                case .next: key = .next
                case .previous: key = .previous
                default: return
                }
                if accessibilityGranted { MediaKeys.press(key) }
                else {
                    // Without Accessibility access, fall back to the system command channel.
                    let id: UInt32 = key == .playPause ? 2 : key == .next ? 4 : 5
                    if !SystemNowPlaying.send(id) { lastError = "Allow Accessibility access (Settings tab) to control browsers and other apps." }
                }
            }
        }
        Task { try? await Task.sleep(nanoseconds: 500_000_000); await refreshAsync() }
    }

    /// System output volume 0–100, or nil when the output device has no volume control.
    func systemVolume() -> Int? { run("output volume of (get volume settings)").flatMap { Int($0) } }

    func togglePlayPause() { perform(.togglePlayPause) }
}
