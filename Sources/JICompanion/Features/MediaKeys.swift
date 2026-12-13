import Foundation
import AppKit
import ApplicationServices

/// Sends the Mac's media keys (play/pause, next, previous). macOS delivers them to whichever app currently
/// owns playback, so this works for Safari, Chrome, Firefox, DuckDuckGo, Spotify, VLC and so on.
/// Posting key events needs the Accessibility permission (System Settings ▸ Privacy & Security).
enum MediaKeys {
    enum Key: Int32 { case playPause = 16, next = 17, previous = 18 }

    static func isTrusted(prompt: Bool = false) -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary)
    }

    static func press(_ key: Key) {
        for down in [true, false] {
            let state: Int32 = down ? 0xA : 0xB
            let data1 = Int((key.rawValue << 16) | (state << 8))
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                           subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
