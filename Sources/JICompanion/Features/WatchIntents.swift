import AppIntents
import Foundation
import CompanionKit

// Actions for Shortcuts, Siri and Spotlight. They run inside the app, which macOS launches in the background if needed.

enum WatchIntentError: Error, CustomLocalizedStringResourceConvertible {
    case appNotReady, notConnected, noData(String)
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .appNotReady: "JICompanion isn't ready yet. Try again in a moment."
        case .notConnected: "The watch isn't connected."
        case .noData(let what): "There is no \(what) yet."
        }
    }
}

@MainActor
private func model() async throws -> AppModel {
    for _ in 0..<60 { if let m = AppModel.current { return m }; try? await Task.sleep(nanoseconds: 100_000_000) }
    throw WatchIntentError.appNotReady
}

@MainActor
private func connectedModel() async throws -> AppModel {
    let m = try await model()
    guard m.link.state == .ready || m.link.state == .live else { throw WatchIntentError.notConnected }
    return m
}

struct SyncWatchTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Watch Time"
    static let description = IntentDescription("Sets the watch clock to the Mac's time and time zone.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = try await connectedModel(); m.link.syncTime()
        return .result(dialog: "Syncing the watch clock.")
    }
}

struct SyncWatchHealthIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Watch Health Data"
    static let description = IntentDescription("Downloads sleep, heart rate, steps and workouts from the watch.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = try await connectedModel(); m.link.syncHealth()
        return .result(dialog: "Syncing health data from the watch.")
    }
}

struct FindWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Find My Watch"
    static let description = IntentDescription("Makes the watch vibrate and show an alert so you can find it.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = try await connectedModel(); m.link.findWatch()
        return .result(dialog: "Your watch is ringing.")
    }
}

struct StopFindingWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Finding My Watch"
    @MainActor func perform() async throws -> some IntentResult {
        let m = try await connectedModel(); m.link.stopFindingWatch()
        return .result()
    }
}

struct SendWatchMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Message on Watch"
    static let description = IntentDescription("Sends a notification to the watch.")
    @Parameter(title: "Title", requestValueDialog: "What should the message say?") var messageTitle: String
    @Parameter(title: "Text", default: "") var text: String
    static var parameterSummary: some ParameterSummary { Summary("Show \(\.$messageTitle) on the watch") { \.$text } }
    @MainActor func perform() async throws -> some IntentResult {
        let m = try await connectedModel()
        m.link.sendNotification(WatchNotification(id: UInt32.random(in: 1...UInt32.max), appID: "com.opengits.JICompanion", title: messageTitle, body: text))
        return .result()
    }
}

struct WatchStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Check My Watch"
    static let description = IntentDescription("Says whether the watch is connected, with its battery, heart rate and steps.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let m = try await model()
        guard m.link.state == .ready || m.link.state == .live else {
            let text = "Your watch isn't connected right now."
            return .result(value: text, dialog: "\(text)")
        }
        var parts = ["Your watch is connected"]
        if let b = m.link.batteryLevel { parts.append("the battery is at \(b) percent") }
        if let hr = m.link.liveHeartRate { parts.append("your heart rate is \(hr)") }
        if let s = m.link.liveSteps { parts.append("you have taken \(s) steps today") }
        let text = parts.joined(separator: ", ") + "."
        return .result(value: text, dialog: "\(text)")
    }
}

struct SendWeatherIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Weather to Watch"
    @MainActor func perform() async throws -> some IntentResult {
        let m = try await connectedModel(); m.pushWeather(force: true)
        return .result()
    }
}

struct MorningBriefIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Morning Brief"
    static let description = IntentDescription("Shows last night's sleep, readiness, weather and your next event.")
    @MainActor func perform() async throws -> some IntentResult {
        let m = try await model(); m.nudges.deliverBrief(manual: true)
        return .result()
    }
}

struct GetHeartRateIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Heart Rate"
    static let description = IntentDescription("The current heart rate from the watch, in beats per minute.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let m = try await connectedModel()
        guard let hr = m.link.liveHeartRate else { throw WatchIntentError.noData("heart rate") }
        return .result(value: hr, dialog: "Your heart rate is \(hr) beats per minute.")
    }
}

struct GetStepsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Steps Today"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let m = try await connectedModel()
        guard let s = m.link.liveSteps else { throw WatchIntentError.noData("step count") }
        return .result(value: s, dialog: "You have taken \(s) steps today.")
    }
}

struct GetReadinessIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Readiness Score"
    static let description = IntentDescription("Today's readiness score from 0 to 100, based on last night's sleep and recovery.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let m = try await model()
        guard let r = m.store.readiness() else { throw WatchIntentError.noData("readiness score") }
        return .result(value: r.score, dialog: "Your readiness is \(r.score), \(r.label).")
    }
}

struct GetSleepIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Last Night's Sleep"
    static let description = IntentDescription("How long you slept last night, in minutes.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let m = try await model()
        guard let n = m.store.lastNight else { throw WatchIntentError.noData("sleep data") }
        let mins = n.asleepMinutes
        return .result(value: mins, dialog: "You slept \(mins / 60) hours and \(mins % 60) minutes.")
    }
}

struct GetWatchBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Watch Battery"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let m = try await connectedModel()
        guard let b = m.link.batteryLevel else { throw WatchIntentError.noData("battery level") }
        return .result(value: b, dialog: "Your watch is at \(b) percent.")
    }
}

struct WatchShortcuts: AppShortcutsProvider {
    // Siri phrases must contain the app name; macOS allows ten shortcuts per app.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FindWatchIntent(),
                    phrases: ["Find my watch with \(.applicationName)", "Ring my watch with \(.applicationName)", "Where is my watch in \(.applicationName)",
                              "Find my \(.applicationName)"],
                    shortTitle: "Find My Watch", systemImageName: "bell.and.waves.left.and.right")
        AppShortcut(intent: WatchStatusIntent(),
                    phrases: ["Check my watch with \(.applicationName)", "Is my watch connected in \(.applicationName)", "Watch status in \(.applicationName)"],
                    shortTitle: "Check My Watch", systemImageName: "watch.analog")
        AppShortcut(intent: GetWatchBatteryIntent(),
                    phrases: ["What's my watch battery in \(.applicationName)", "Watch battery in \(.applicationName)", "How much battery does my watch have in \(.applicationName)"],
                    shortTitle: "Watch Battery", systemImageName: "battery.75")
        AppShortcut(intent: GetHeartRateIntent(),
                    phrases: ["What's my heart rate in \(.applicationName)", "Heart rate from \(.applicationName)", "Check my heart rate with \(.applicationName)"],
                    shortTitle: "Heart Rate", systemImageName: "heart.fill")
        AppShortcut(intent: GetStepsIntent(),
                    phrases: ["How many steps today in \(.applicationName)", "Steps from \(.applicationName)", "How many steps have I taken in \(.applicationName)"],
                    shortTitle: "Steps", systemImageName: "figure.walk")
        AppShortcut(intent: GetReadinessIntent(),
                    phrases: ["What's my readiness in \(.applicationName)", "Am I ready today in \(.applicationName)", "Readiness from \(.applicationName)"],
                    shortTitle: "Readiness", systemImageName: "gauge.with.dots.needle.67percent")
        AppShortcut(intent: GetSleepIntent(),
                    phrases: ["How did I sleep according to \(.applicationName)", "How long did I sleep in \(.applicationName)", "Sleep from \(.applicationName)"],
                    shortTitle: "Last Night's Sleep", systemImageName: "bed.double.fill")
        AppShortcut(intent: MorningBriefIntent(),
                    phrases: ["Morning brief from \(.applicationName)", "Give me my morning brief with \(.applicationName)"],
                    shortTitle: "Morning Brief", systemImageName: "sun.max.fill")
        AppShortcut(intent: SyncWatchHealthIntent(),
                    phrases: ["Sync my watch with \(.applicationName)", "Download my health data with \(.applicationName)", "Update my health data in \(.applicationName)"],
                    shortTitle: "Sync Health Data", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: SendWatchMessageIntent(),
                    phrases: ["Send a message to my watch with \(.applicationName)", "Show a message on my watch with \(.applicationName)"],
                    shortTitle: "Message to Watch", systemImageName: "bubble.left.fill")
    }
}
