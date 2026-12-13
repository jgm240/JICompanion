import AppIntents
import SwiftUI
import WidgetKit
import CompanionKit

// Control Center / menu-bar controls. The extension is sandboxed and cannot talk to the watch itself, so each
// button drops a command into the app's inbox (see CommandInbox); the app picks it up within a few seconds.

struct ControlFindWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Find My Watch"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { CommandInbox.post("find-watch"); return .result() }
}

struct ControlSyncTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Watch Time"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { CommandInbox.post("sync-time"); return .result() }
}

struct ControlSyncHealthIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Watch Health Data"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { CommandInbox.post("sync-now"); return .result() }
}

struct ControlMorningBriefIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Morning Brief"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { CommandInbox.post("morning-brief"); return .result() }
}

@available(macOS 26.0, *)
struct FindWatchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.opengits.JICompanion.control.find") {
            ControlWidgetButton(action: ControlFindWatchIntent()) { Label("Find Watch", systemImage: "bell.and.waves.left.and.right") }
        }
        .displayName("Find My Watch").description("Makes your Garmin watch vibrate and show an alert.")
    }
}

@available(macOS 26.0, *)
struct SyncTimeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.opengits.JICompanion.control.time") {
            ControlWidgetButton(action: ControlSyncTimeIntent()) { Label("Sync Time", systemImage: "clock.arrow.2.circlepath") }
        }
        .displayName("Sync Watch Time").description("Sets the watch clock to this Mac's time.")
    }
}

@available(macOS 26.0, *)
struct SyncHealthControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.opengits.JICompanion.control.sync") {
            ControlWidgetButton(action: ControlSyncHealthIntent()) { Label("Sync Watch", systemImage: "arrow.triangle.2.circlepath") }
        }
        .displayName("Sync Watch Data").description("Downloads sleep, heart rate and workouts from the watch.")
    }
}

@available(macOS 26.0, *)
struct MorningBriefControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.opengits.JICompanion.control.brief") {
            ControlWidgetButton(action: ControlMorningBriefIntent()) { Label("Morning Brief", systemImage: "sun.max.fill") }
        }
        .displayName("Morning Brief").description("Shows last night's sleep, readiness, weather and your next event.")
    }
}
