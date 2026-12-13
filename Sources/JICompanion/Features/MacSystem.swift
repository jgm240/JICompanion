import Foundation
import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import UserNotifications

/// Small wrappers around Mac system services used by presence, nudges and the morning brief.
enum MacSystem {
    // MARK: Locking

    /// Locks the screen. Uses the same private login-window call as the system's own "Lock Screen" menu item
    /// (there is no public API); if it is missing, puts the display to sleep, which locks the Mac when
    /// "Require password" is set to immediately in System Settings ▸ Lock Screen.
    @discardableResult
    static func lockScreen() -> Bool {
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            typealias Fn = @convention(c) () -> Int32
            _ = unsafeBitCast(sym, to: Fn.self)()
            return true
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]
        return (try? p.run()) != nil
    }

    /// True when the private lock call can be found on this macOS version.
    static var canLockDirectly: Bool {
        guard let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY) else { return false }
        return dlsym(h, "SACLockScreenImmediate") != nil
    }

    static var isScreenLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Wakes the display, as if a key had been pressed.
    static func wakeDisplay() {
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("JICompanion: watch is back" as CFString, kIOPMUserActiveLocal, &id)
    }

    // MARK: Activity

    /// Seconds since the last keyboard, mouse or trackpad input.
    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    // MARK: Battery

    struct Battery { var percent: Int; var charging: Bool }

    /// The internal battery, or nil on a desktop Mac.
    static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let state = d[kIOPSPowerSourceStateKey] as? String
            return Battery(percent: cur * 100 / max, charging: state == kIOPSACPowerValue)
        }
        return nil
    }
}

/// Posts ordinary macOS notifications (permission is requested the first time one is needed).
@MainActor
enum MacAlerts {
    private static var asked = false
    private static var available: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func post(title: String, body: String, id: String = UUID().uuidString) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        func add() {
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
        }
        if asked { add(); return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { DispatchQueue.main.async { add() } } }
    }
}
