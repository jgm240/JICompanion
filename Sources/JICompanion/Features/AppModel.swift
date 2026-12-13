import Foundation
import AppKit
import Combine
import CompanionKit
import ServiceManagement
import WidgetKit

/// Owns the services and runs the automation: auto time sync, auto health sync, weather and music pushes.
@MainActor
final class AppModel: ObservableObject {
    let store = HealthStore()
    let link: GarminLink
    let music = MusicBridge()
    let weather = WeatherService()
    let calendar = CalendarProvider()
    let notifications = MacNotificationSource()
    var presence = PresenceController()
    var nudges = NudgeController()
    static weak var current: AppModel?
    private let urls = URLCommands()
    @Published var phoneRinging = false
    /// Set when a file is opened with the app; the Send to Watch tab picks it up.
    @Published var pendingFile: URL?
    @Published var requestedTab: Tab?
    @Published var fileMessage: String?
    private var ringSound: NSSound?
    private var ringTask: Task<Void, Never>?
    private var lastVolume: Int?

    // Settings (persisted)
    @Published var autoSync: Bool { didSet { UserDefaults.standard.set(autoSync, forKey: "autoSync") } }
    @Published var syncMinutes: Int { didSet { UserDefaults.standard.set(syncMinutes, forKey: "syncMinutes") } }
    @Published var autoTimeSync: Bool { didSet { UserDefaults.standard.set(autoTimeSync, forKey: "autoTimeSync") } }
    @Published var weatherEnabled: Bool { didSet { UserDefaults.standard.set(weatherEnabled, forKey: "weatherEnabled") } }
    @Published var musicEnabled: Bool { didSet { UserDefaults.standard.set(musicEnabled, forKey: "musicEnabled") } }
    @Published var calendarEnabled: Bool { didSet { UserDefaults.standard.set(calendarEnabled, forKey: "calendarEnabled"); if calendarEnabled { calendar.requestAccess() } } }
    @Published var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled"); notificationsEnabled ? notifications.start() : notifications.stop() }
    }
    @Published var notificationText: Bool { didSet { UserDefaults.standard.set(notificationText, forKey: "notificationText") } }
    // Menu bar customization
    @Published var menuBarItems: OrderedChoice<MenuBarItem> { didSet { menuBarItems.save("menuBarItems") } }
    @Published var popover: OrderedChoice<PopoverSection> { didSet { popover.save("popoverSections") } }
    @Published var menuBarShowIcon: Bool { didSet { UserDefaults.standard.set(menuBarShowIcon, forKey: "menuBarShowIcon") } }
    @Published var menuBarIconOnlyWhenOffline: Bool { didSet { UserDefaults.standard.set(menuBarIconOnlyWhenOffline, forKey: "menuBarIconOnlyWhenOffline") } }
    @Published var menuBarSeparator: String { didSet { UserDefaults.standard.set(menuBarSeparator, forKey: "menuBarSeparator") } }
    @Published var menuBarOnly: Bool {
        didSet { UserDefaults.standard.set(menuBarOnly, forKey: "menuBarOnly"); NSApp.setActivationPolicy(menuBarOnly ? .accessory : .regular) }
    }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    @Published var launchAtLoginError: String?

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch { launchAtLoginError = error.localizedDescription }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // Fitness hexagon goals (the step goal comes from the watch)
    @Published var minuteGoal: Int { didSet { UserDefaults.standard.set(minuteGoal, forKey: "minuteGoal") } }
    @Published var calorieGoal: Int { didSet { UserDefaults.standard.set(calorieGoal, forKey: "calorieGoal") } }

    func fitnessDay(_ day: Date = Date()) -> FitnessDay {
        DailyTotals.fitnessDay(day, metrics: store.batch.metrics, stepGoal: link.stepGoal ?? FitnessDay.defaultStepGoal,
                               minuteGoal: minuteGoal, calorieGoal: calorieGoal,
                               liveSteps: Calendar.current.isDateInToday(day) ? link.liveSteps : nil)
    }

    @Published var mutedApps: Set<String> { didSet { UserDefaults.standard.set(Array(mutedApps), forKey: "mutedApps") } }

    private var bag = Set<AnyCancellable>()
    private var lastSentMusic: MusicBridge.NowPlaying?
    private var lastWeatherSent = Date.distantPast
    private var weatherBusy = false

    private static func bool(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? d }

    init() {
        autoSync = Self.bool("autoSync", true)
        syncMinutes = UserDefaults.standard.object(forKey: "syncMinutes") as? Int ?? 15
        autoTimeSync = Self.bool("autoTimeSync", true)
        weatherEnabled = Self.bool("weatherEnabled", true)
        musicEnabled = Self.bool("musicEnabled", true)
        calendarEnabled = Self.bool("calendarEnabled", true)
        notificationsEnabled = Self.bool("notificationsEnabled", false)      // off until you opt in (needs Full Disk Access)
        notificationText = Self.bool("notificationText", true)
        mutedApps = Set(UserDefaults.standard.stringArray(forKey: "mutedApps") ?? [])
        minuteGoal = UserDefaults.standard.object(forKey: "minuteGoal") as? Int ?? FitnessDay.defaultMinuteGoal
        calorieGoal = UserDefaults.standard.object(forKey: "calorieGoal") as? Int ?? FitnessDay.defaultCalorieGoal
        menuBarItems = OrderedChoice(key: "menuBarItems", defaultEnabled: [.heartRate, .steps])
        popover = OrderedChoice(key: "popoverSections", defaultEnabled: PopoverSection.allCases)
        menuBarShowIcon = Self.bool("menuBarShowIcon", true)
        menuBarIconOnlyWhenOffline = Self.bool("menuBarIconOnlyWhenOffline", false)
        menuBarSeparator = UserDefaults.standard.string(forKey: "menuBarSeparator") ?? "  "
        menuBarOnly = Self.bool("menuBarOnly", false)
        link = GarminLink(store: store)
        Self.current = self
        nudges.model = self
        presence.music = music
        presence.onNote = { [weak self] in self?.link.note($0) }
        presence.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        nudges.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)

        link.onMusicCommand = { [weak self] c in if self?.musicEnabled == true { self?.music.perform(c) } }
        link.onMusicSubscribed = { [weak self] in self?.pushMusic(force: true) }
        link.onWeatherRequest = { [weak self] in self?.pushWeather(watchAsked: true) }
        link.onCalendarRequest = { [weak self] req in
            guard let self, self.calendarEnabled else { return [] }
            return self.calendar.events(req)
        }
        notifications.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        calendar.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        notifications.onNotification = { [weak self] n in
            guard let self, self.notificationsEnabled, !self.mutedApps.contains(n.appID) else { return }
            var n = n
            if !self.notificationText { n.body = ""; n.subtitle = "" }
            self.link.sendNotification(n)
        }
        if notificationsEnabled { notifications.start() }
        if calendarEnabled, calendar.access == .unknown { calendar.requestAccess() } else { calendar.loadUpcoming() }
        link.onFindPhone = { [weak self] start, seconds in
            if start { self?.startRinging(seconds: seconds) } else { self?.stopRinging() }
        }
        if menuBarOnly { NSApp.setActivationPolicy(.accessory) }
        if !AppDelegate.queued.isEmpty { let q = AppDelegate.queued; AppDelegate.queued = []; Task { @MainActor in self.openFiles(q) } }
        urls.handler = { [weak self] path, q in self?.handle(url: path, query: q) }

        // Re-publish nested changes so views observing the model update.
        link.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        music.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        weather.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)

        // When a full session comes up: sync the clock, then health data, then push weather.
        link.$state.removeDuplicates().sink { [weak self] st in
            guard st == .ready, let self else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if self.autoTimeSync { self.link.syncTime() }
                if self.autoSync { self.link.syncHealth() }
                self.pushWeather()
            }
        }.store(in: &bag)

        // After the Mac wakes, reconnect (or re-sync the clock if still connected).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self.link.note("Mac woke up")
                if self.link.state == .idle { self.link.reconnectKnown() } else if self.link.state == .ready, self.autoTimeSync { self.link.syncTime() }
            }
        }

        Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                tick()
            }
        }
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        if tickCount % 3 == 0 { writeStatusFile() }
        for c in CommandInbox.drain() { handle(url: c, query: [:]) }
        if tickCount % 100 == 1 { calendar.loadUpcoming() }
        link.pollRSSI()
        presence.tick(connected: link.state == .ready || link.state == .live, rssi: link.rssi)
        nudges.tick()
        guard link.state == .ready else { return }
        let now = Date()
        if autoTimeSync, now.timeIntervalSince(link.lastTimeSync ?? .distantPast) > 3 * 3600 { link.syncTime() }
        if autoSync, link.syncProgress == nil, now.timeIntervalSince(link.lastHealthSync ?? .distantPast) > Double(syncMinutes) * 60 { link.syncHealth() }
        if musicEnabled, link.watchWantsMusic {
            pushMusic(force: false)
            if let v = music.systemVolume(), v != lastVolume { lastVolume = v; link.sendPhoneVolume(percent: v) }
        }
        if tickCount % 200 == 0 { link.requestBattery() }
        if weatherEnabled, now.timeIntervalSince(lastWeatherSent) > 30 * 60 { pushWeather() }
    }

    // MARK: Files opened with the app

    /// GPX tracks and FIT courses/workouts/locations go to the Send to Watch tab; FIT activity files are added to your history.
    func openFiles(_ urls: [URL]) {
        var send: URL?
        var imported = 0, workouts = 0
        for u in urls {
            switch u.pathExtension.lowercased() {
            case "gpx": send = u
            case "fit":
                if let d = try? Data(contentsOf: u), let s = FitFileSummary.inspect([UInt8](d)), s.type != nil { send = u }
                else { let r = store.importFiles([u]); imported += r.files; workouts += r.workouts }
            default: break
            }
        }
        if imported > 0 { fileMessage = "Imported \(imported) file\(imported == 1 ? "" : "s")" + (workouts > 0 ? " (\(workouts) workout\(workouts == 1 ? "" : "s"))" : ""); link.note(fileMessage ?? "") }
        if let send { pendingFile = send; requestedTab = .send; link.note("Opened \(send.lastPathComponent)") }
        if send != nil || imported > 0 {
            NSApp.activate(ignoringOtherApps: true)
            if let w = NSApp.windows.first(where: { $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
        }
    }

    // MARK: Find my phone (the watch rings the Mac)

    func startRinging(seconds: Int) {
        stopRinging()
        phoneRinging = true
        let s = NSSound(named: "Submarine") ?? NSSound(named: "Funk")
        s?.loops = true; s?.play(); ringSound = s
        NSApp.activate(ignoringOtherApps: true)
        link.note("Watch is looking for the Mac — ringing")
        ringTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds > 0 ? min(seconds, 60) : 30) * 1_000_000_000)
            if !Task.isCancelled { self.stopRinging() }
        }
    }

    func stopRinging() {
        ringTask?.cancel(); ringSound?.stop(); ringSound = nil
        if phoneRinging { phoneRinging = false; link.note("Stopped ringing") }
    }

    // MARK: Shortcuts / automation

    func handle(url path: String, query q: [String: String]) {
        link.note("URL command: \(path)")
        switch path {
        case "sync-time": link.syncTime()
        case "sync-now": link.syncHealth()
        case "find-watch": link.findWatch()
        case "stop-find-watch": link.stopFindingWatch()
        case "stop-ringing": stopRinging()
        case "weather": pushWeather(force: true)
        case "music/play-pause": music.perform(.togglePlayPause)
        case "music/next": music.perform(.next)
        case "music/previous": music.perform(.previous)
        case "music/volume-up": music.perform(.volumeUp)
        case "music/volume-down": music.perform(.volumeDown)
        case "morning-brief": nudges.deliverBrief(manual: true)
        case "notify":
            let n = WatchNotification(id: UInt32.random(in: 1...UInt32.max), appID: "com.opengits.JICompanion",
                                      title: q["title"] ?? "JICompanion", body: q["body"] ?? "")
            link.sendNotification(n)
        default: break
        }
    }

    /// A small JSON file other tools can read, e.g. with Shortcuts' "Run Shell Script" action.
    static let statusURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("JICompanion/status.json")

    private var lastSnapshot: WidgetSnapshot?
    private var lastWidgetReload = Date.distantPast

    /// Writes the data the home-screen widgets show, and nudges them to refresh when it changed.
    private func writeWidgetSnapshot() {
        let r = store.readiness(), night = store.lastNight, w = weather.snapshot
        let hr = store.heartRate(since: Date().addingTimeInterval(-3 * 3600)).map(\.bpm)
        let every = max(1, hr.count / 36)
        let next = calendar.upcoming.first { Date(timeIntervalSince1970: TimeInterval($0.end)) > Date() }
        let snap = WidgetSnapshot(
            connected: link.state == .ready || link.state == .live, heartRate: link.liveHeartRate, restingHeartRate: link.restingHeartRate,
            steps: link.liveSteps, stepGoal: link.stepGoal, readinessScore: r?.score, readinessLabel: r?.label,
            sleepMinutes: night?.asleepMinutes, deepMinutes: night?.minutes(.deep), remMinutes: night?.minutes(.rem),
            batteryPercent: link.batteryLevel, temperatureC: w?.current.tempC, weatherSymbol: w?.current.condition.symbol,
            weatherTitle: w?.current.condition.title, place: w?.place, nextEventTitle: next?.title,
            nextEventStart: next.map { Date(timeIntervalSince1970: TimeInterval($0.start)) },
            lastWorkout: store.activities.first.map { "\($0.sportName) \(distance($0.distanceMeters))" },
            heartRateTrend: stride(from: 0, to: hr.count, by: every).map { hr[$0] }, fitness: fitnessDay())
        var compare = snap; compare.updated = lastSnapshot?.updated ?? snap.updated
        guard compare != lastSnapshot else { return }
        lastSnapshot = snap
        snap.write()
        if Date().timeIntervalSince(lastWidgetReload) > 300 { lastWidgetReload = Date(); WidgetCenter.shared.reloadAllTimelines() }
    }

    private func writeStatusFile() {
        writeWidgetSnapshot()
        let r = store.readiness()
        let night = store.lastNight
        var d: [String: Any] = [
            "updated": ISO8601DateFormatter().string(from: Date()),
            "connected": link.state == .ready || link.state == .live,
            "fullSession": link.state == .ready,
        ]
        if let v = link.liveHeartRate { d["heartRate"] = v }
        if let v = link.restingHeartRate { d["restingHeartRate"] = v }
        if let v = link.liveSteps { d["steps"] = v }
        if let v = link.stepGoal { d["stepGoal"] = v }
        if let v = link.batteryLevel { d["batteryPercent"] = v }
        if let v = link.rssi { d["signalDbm"] = v }
        if presence.enabled { d["presence"] = presence.isNear ? "near" : "away" }
        if let a = store.activities.first { d["lastWorkout"] = "\(a.sportName) \(Int(a.distanceMeters)) m" }
        if let r { d["readinessScore"] = r.score; d["readinessLabel"] = r.label }
        if let night { d["lastNightSleepMinutes"] = night.asleepMinutes; d["lastNightDeepMinutes"] = night.minutes(.deep); d["lastNightRemMinutes"] = night.minutes(.rem) }
        if let w = weather.snapshot { d["temperatureC"] = w.current.tempC; d["place"] = w.place }
        if let np = music.nowPlaying { d["nowPlaying"] = "\(np.artist) – \(np.title)"; d["isPlaying"] = np.playing }
        if let t = link.lastHealthSync { d["lastHealthSync"] = ISO8601DateFormatter().string(from: t) }
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: Self.statusURL, options: .atomic)
    }

    func pushMusic(force: Bool) {
        guard musicEnabled else { return }
        Task { @MainActor in
            await music.refreshAsync()
            let np = music.nowPlaying
            // Position changes constantly; only re-send when the track or play state changes.
            let changed = force || np?.title != lastSentMusic?.title || np?.playing != lastSentMusic?.playing || np?.app != lastSentMusic?.app
            lastSentMusic = np
            if changed { link.sendNowPlaying(np) }
        }
    }

    /// `watchAsked`: the watch itself requested weather. It repeats the request until it gets an answer, so answer every
    /// one (from the cached forecast unless it is stale) instead of waiting out the usual one-minute spacing.
    func pushWeather(force: Bool = false, watchAsked: Bool = false) {
        guard weatherEnabled, !weatherBusy, force || Date().timeIntervalSince(lastWeatherSent) > (watchAsked ? 2 : 60) else { return }
        weatherBusy = true
        Task { @MainActor in
            defer { weatherBusy = false }
            if let w = await weather.current(forceRefresh: force) {
                link.sendWeather(w); lastWeatherSent = Date()
            }
        }
    }
}
