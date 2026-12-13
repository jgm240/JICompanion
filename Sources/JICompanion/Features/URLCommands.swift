import Foundation
import AppKit

/// Handles `jicompanion://…` links so Shortcuts, Terminal (`open "jicompanion://sync-now"`), Alfred, Raycast and
/// others can drive the app. Registered with the system via `CFBundleURLTypes` in Info.plist.
final class URLCommands: NSObject {
    var handler: ((String, [String: String]) -> Void)?

    override init() {
        super.init()
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(get(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    @objc private func get(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let u = URLComponents(string: s) else { return }
        var q: [String: String] = [:]
        for item in u.queryItems ?? [] { q[item.name] = item.value ?? "" }
        let path = ((u.host ?? "") + u.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        DispatchQueue.main.async { self.handler?(path, q) }
    }

    static let reference: [(String, String)] = [
        ("jicompanion://sync-time", "Set the watch clock now"),
        ("jicompanion://sync-now", "Download health data now"),
        ("jicompanion://find-watch", "Make the watch ring and flash"),
        ("jicompanion://stop-find-watch", "Stop the ringing"),
        ("jicompanion://weather", "Refresh weather and send it to the watch"),
        ("jicompanion://morning-brief", "Show the morning brief now (Mac and watch)"),
        ("jicompanion://music/play-pause", "Also: music/next, music/previous, music/volume-up, music/volume-down"),
        ("jicompanion://notify?title=Hello&body=World", "Show a message on the watch"),
    ]
}
