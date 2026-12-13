import Foundation
import AppKit
import CompanionKit

/// Proactive prompts (meeting soon, time to stand up, low batteries, high stress) and the morning brief.
/// Nothing here leaves the Mac except messages to the paired watch.
@MainActor
final class NudgeController: ObservableObject {
    private func key<T>(_ k: String, _ d: T) -> T { UserDefaults.standard.object(forKey: k) as? T ?? d }

    @Published var meetingEnabled: Bool { didSet { UserDefaults.standard.set(meetingEnabled, forKey: "nudgeMeeting") } }
    @Published var meetingLead: Int { didSet { UserDefaults.standard.set(meetingLead, forKey: "nudgeMeetingLead") } }
    @Published var sittingEnabled: Bool { didSet { UserDefaults.standard.set(sittingEnabled, forKey: "nudgeSitting") } }
    @Published var sittingMinutes: Int { didSet { UserDefaults.standard.set(sittingMinutes, forKey: "nudgeSittingMinutes"); sitting.limit = TimeInterval(sittingMinutes * 60) } }
    @Published var watchBatteryEnabled: Bool { didSet { UserDefaults.standard.set(watchBatteryEnabled, forKey: "nudgeWatchBattery") } }
    @Published var macBatteryEnabled: Bool { didSet { UserDefaults.standard.set(macBatteryEnabled, forKey: "nudgeMacBattery") } }
    @Published var stressEnabled: Bool { didSet { UserDefaults.standard.set(stressEnabled, forKey: "nudgeStress") } }
    @Published var briefEnabled: Bool { didSet { UserDefaults.standard.set(briefEnabled, forKey: "briefEnabled") } }
    @Published var briefOnMac: Bool { didSet { UserDefaults.standard.set(briefOnMac, forKey: "briefOnMac") } }
    @Published var briefOnWatch: Bool { didSet { UserDefaults.standard.set(briefOnWatch, forKey: "briefOnWatch") } }
    @Published private(set) var lastBrief: [String] = []
    @Published private(set) var lastBriefDate: Date? = UserDefaults.standard.object(forKey: "briefLastShown") as? Date

    weak var model: AppModel?

    private var sitting = SittingTracker()
    private var meetings = OnceFilter()
    private var watchBattery = LowLevelWarning(limit: 15, rearmAt: 30)
    private var macBattery = LowLevelWarning(limit: 20, rearmAt: 35)
    private var lastStressNudge = Date.distantPast
    private var briefBusy = false
    private var lastCheck = Date.distantPast

    init() {
        meetingEnabled = UserDefaults.standard.object(forKey: "nudgeMeeting") as? Bool ?? true
        meetingLead = UserDefaults.standard.object(forKey: "nudgeMeetingLead") as? Int ?? 5
        sittingEnabled = UserDefaults.standard.object(forKey: "nudgeSitting") as? Bool ?? false
        sittingMinutes = UserDefaults.standard.object(forKey: "nudgeSittingMinutes") as? Int ?? 50
        watchBatteryEnabled = UserDefaults.standard.object(forKey: "nudgeWatchBattery") as? Bool ?? true
        macBatteryEnabled = UserDefaults.standard.object(forKey: "nudgeMacBattery") as? Bool ?? true
        stressEnabled = UserDefaults.standard.object(forKey: "nudgeStress") as? Bool ?? false
        briefEnabled = UserDefaults.standard.object(forKey: "briefEnabled") as? Bool ?? true
        briefOnMac = UserDefaults.standard.object(forKey: "briefOnMac") as? Bool ?? true
        briefOnWatch = UserDefaults.standard.object(forKey: "briefOnWatch") as? Bool ?? true
        sitting = SittingTracker(limit: TimeInterval(sittingMinutes * 60))
    }

    private static let timeFormat: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }

    private func toWatch(_ title: String, _ body: String) {
        guard let model else { return }
        model.link.sendNotification(WatchNotification(id: UInt32.random(in: 1...UInt32.max), appID: "com.opengits.JICompanion", title: title, body: body))
    }

    /// Called from the app's 3-second tick.
    func tick() {
        guard let model else { return }
        let now = Date()
        let idle = MacSystem.idleSeconds
        let atMac = idle < 120 && !MacSystem.isScreenLocked
        let watchUp = model.link.state == .ready

        // Sitting: counted continuously, nudged when due.
        if sittingEnabled, sitting.update(idle: idle, steps: model.link.liveSteps, now: now) {
            if watchUp { toWatch("Time to stand up", "You've been at the Mac for \(sittingMinutes) minutes.") }
            else { MacAlerts.post(title: "Time to stand up", body: "You've been at the Mac for \(sittingMinutes) minutes.") }
            model.link.note("Nudge: stand up")
        }

        // The rest is cheap but needs no more than once a minute.
        guard now.timeIntervalSince(lastCheck) >= 55 else { return }
        lastCheck = now

        if meetingEnabled, watchUp, model.calendarEnabled, model.calendar.access == .granted {
            let req = CalendarRequest(begin: UInt32(now.timeIntervalSince1970), end: UInt32(now.addingTimeInterval(Double(meetingLead + 2) * 60).timeIntervalSince1970),
                                      includeAllDay: false, maxTitle: 40, maxLocation: 30, maxEvents: 5)
            for e in model.calendar.events(req) where !e.allDay {
                let start = Date(timeIntervalSince1970: TimeInterval(e.start))
                let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
                guard minutes >= 0, minutes <= meetingLead, meetings.firstTime("\(e.start)-\(e.title)") else { continue }
                let where_ = e.location.isEmpty ? "" : "\n\(e.location)"
                toWatch(minutes <= 1 ? "Starting now" : "In \(minutes) min", "\(e.title)\(where_)")
                model.link.note("Nudge: meeting in \(minutes) min")
            }
        }

        if watchBatteryEnabled, watchBattery.update(model.link.batteryLevel), let b = model.link.batteryLevel {
            MacAlerts.post(title: "Watch battery \(b)%", body: "Charge your watch soon.")
            model.link.note("Nudge: watch battery \(b)%")
        }
        if macBatteryEnabled, let bat = MacSystem.battery(), macBattery.update(bat.percent, charging: bat.charging) {
            if watchUp { toWatch("Mac battery \(bat.percent)%", "Plug in your Mac.") }
            model.link.note("Nudge: Mac battery \(bat.percent)%")
        }

        if stressEnabled, watchUp, atMac, now.timeIntervalSince(lastStressNudge) > 3 * 3600 {
            let recent = model.store.batch.stress.filter { $0.date > now.addingTimeInterval(-30 * 60) }.map { Double($0.value) }
            if recent.count >= 5, recent.reduce(0, +) / Double(recent.count) >= 75 {
                lastStressNudge = now
                toWatch("Stress is high", "Take a few slow breaths or a short walk.")
                model.link.note("Nudge: high stress")
            }
        }

        if briefEnabled, atMac, idle < 15, MorningBrief.isDue(now: now, lastShown: lastBriefDate, earliestHour: 5) { deliverBrief(manual: false) }
    }

    // MARK: Morning brief

    /// Builds the brief from what is known now.
    func composeInput() -> MorningBrief.Input {
        guard let model else { return .init() }
        let r = model.store.readiness(), night = model.store.lastNight, w = model.weather.snapshot
        let now = Date()
        let req = CalendarRequest(begin: UInt32(now.timeIntervalSince1970), end: UInt32(now.addingTimeInterval(14 * 3600).timeIntervalSince1970),
                                  includeAllDay: false, maxTitle: 40, maxLocation: 0, maxEvents: 3)
        let next = model.calendarEnabled ? model.calendar.events(req).first { !$0.allDay } : nil
        // Only report a night that ended recently.
        let fresh = night.flatMap { now.timeIntervalSince($0.end) < 20 * 3600 ? $0 : nil }
        return .init(readinessScore: fresh == nil ? nil : r?.score, readinessLabel: fresh == nil ? nil : r?.label,
                     sleepMinutes: fresh?.asleepMinutes, deepMinutes: fresh?.minutes(.deep), remMinutes: fresh?.minutes(.rem),
                     restingHR: model.link.restingHeartRate, temperatureC: w?.current.tempC, weather: w?.current.condition.title,
                     nextEventTitle: next?.title, nextEventStart: next.map { Date(timeIntervalSince1970: TimeInterval($0.start)) },
                     batteryPercent: model.link.batteryLevel)
    }

    func deliverBrief(manual: Bool) {
        guard let model, !briefBusy else { return }
        briefBusy = true
        if !manual { lastBriefDate = Date(); UserDefaults.standard.set(lastBriefDate, forKey: "briefLastShown") }
        Task { @MainActor in
            defer { briefBusy = false }
            // Fetch last night's sleep first if the watch is here and the data isn't in yet.
            if model.link.state == .ready, model.store.lastNight.map({ Date().timeIntervalSince($0.end) > 20 * 3600 }) ?? true {
                model.link.syncHealth()
                for _ in 0..<30 {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if model.link.syncProgress == nil { break }
                }
            }
            let input = composeInput()
            let lines = MorningBrief.lines(input, timeFormat: Self.timeFormat)
            lastBrief = lines
            lastBriefDate = Date(); UserDefaults.standard.set(lastBriefDate, forKey: "briefLastShown")
            guard !lines.isEmpty else { model.link.note("Morning brief: nothing to report yet"); return }
            if briefOnMac || manual { MacAlerts.post(title: "Good morning", body: lines.joined(separator: "\n"), id: "morning-brief") }
            if briefOnWatch, model.link.state == .ready {
                toWatch("Good morning", MorningBrief.watchText(input, timeFormat: Self.timeFormat))
            }
            model.link.note("Morning brief delivered")
        }
    }
}
