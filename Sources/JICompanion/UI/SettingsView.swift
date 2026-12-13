import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: HealthStore
    @State private var importResult: String?

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = true; panel.canChooseFiles = true
        panel.allowedContentTypes = [.init(filenameExtension: "fit")!, .zip, .folder]
        guard panel.runModal() == .OK else { return }
        let r = store.importFiles(panel.urls)
        importResult = r.files == 0 ? "No FIT files found." : "Imported \(r.files) file\(r.files == 1 ? "" : "s") (\(r.workouts) workout\(r.workouts == 1 ? "" : "s"))."
    }
    @ViewBuilder private var notificationStatus: some View {
        switch model.notifications.access {
        case .off: EmptyView()
        case .running: Label("Reading notifications", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .needsFullDiskAccess:
            HStack {
                Label("Full Disk Access needed", systemImage: "lock.fill").font(.caption).foregroundStyle(.orange)
                Spacer()
                Button("Open Settings…") { MacNotificationSource.openFullDiskAccessSettings() }
            }
        case .unsupported(let why): Label(why, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
        }
    }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var link: GarminLink

    var body: some View {
        Form {
            Section("Automatic sync") {
                Toggle("Keep the watch clock in sync", isOn: $model.autoTimeSync)
                Text("Sets the time when connecting, after the Mac wakes, and every few hours.").font(.caption).foregroundStyle(.secondary)
                Toggle("Download health data automatically", isOn: $model.autoSync)
                Picker("Every", selection: $model.syncMinutes) {
                    ForEach([5, 15, 30, 60, 180], id: \.self) { Text($0 < 60 ? "\($0) minutes" : "\($0 / 60) hour\($0 == 60 ? "" : "s")").tag($0) }
                }.disabled(!model.autoSync)
            }
            Section("Weather on the watch") {
                Link("Weather data by Open-Meteo.com (CC BY 4.0)", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
                Toggle("Send weather to the watch", isOn: $model.weatherEnabled)
                Text("Uses your Mac's approximate location (Location Services). The forecast comes from Open-Meteo: it receives only coordinates rounded to about 1 km, nothing that identifies you. The town name is looked up with Apple's geocoder.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(model.weather.status).font(.caption).foregroundStyle(.secondary)
            }
            Section("Music remote") {
                Toggle("Control Music / Spotify from the watch", isOn: $model.musicEnabled)
                Text("Apple Music and Spotify are controlled directly (macOS asks once for permission). For browsers and other players the app presses the Mac's media keys, so whichever app is playing responds.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Image(systemName: model.music.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.music.accessibilityGranted ? .green : .orange)
                    Text(model.music.accessibilityGranted ? "Media-key control allowed" : "Media-key control needs Accessibility access")
                    Spacer()
                    if !model.music.accessibilityGranted { Button("Allow…") { model.music.requestAccessibility() } }
                }
            }
            Section("Notifications on the watch") {
                Toggle("Mirror Mac notifications to the watch", isOn: $model.notificationsEnabled)
                Toggle("Include the message text", isOn: $model.notificationText).disabled(!model.notificationsEnabled)
                notificationStatus
                Text("macOS has no public way to read notifications, so this needs Full Disk Access for this app. Everything stays on your Mac and goes straight to your watch over Bluetooth. The watch must also have Smart Notifications switched on.")
                    .font(.caption).foregroundStyle(.secondary)
                Label(link.watchNotificationsEnabled ? "Watch: notifications on" : "Watch: notifications off (Settings ▸ Phone ▸ Smart Notifications)",
                      systemImage: link.watchNotificationsEnabled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(link.watchNotificationsEnabled ? .green : .orange)
                if !model.notifications.seenApps.isEmpty {
                    DisclosureGroup("Apps (untick to mute)") {
                        ForEach(model.notifications.seenApps, id: \.self) { app in
                            Toggle(MacNotificationSource.appName(app), isOn: Binding(
                                get: { !model.mutedApps.contains(app) },
                                set: { on in if on { model.mutedApps.remove(app) } else { model.mutedApps.insert(app) } }))
                        }
                    }
                }
            }
            Section("Away from the Mac") {
                Toggle("React when I leave with the watch", isOn: $model.presence.enabled)
                Group {
                    Toggle("Lock the Mac", isOn: $model.presence.lockOnAway)
                    Toggle("Pause music", isOn: $model.presence.pauseMusic)
                    Toggle("Resume music when I'm back", isOn: $model.presence.resumeMusic).disabled(!model.presence.pauseMusic)
                    Toggle("Wake the display when I'm back", isOn: $model.presence.wakeOnReturn)
                    Picker("Away after", selection: $model.presence.awaySeconds) {
                        ForEach([20, 45, 60, 120, 300], id: \.self) { Text($0 < 60 ? "\($0) seconds" : "\($0 / 60) minute\($0 == 60 ? "" : "s")").tag($0) }
                    }
                    Picker("Counts as away", selection: $model.presence.sensitivity) {
                        ForEach(PresenceController.Sensitivity.allCases) { Text($0.title).tag($0) }
                    }
                }.disabled(!model.presence.enabled)
                HStack {
                    Image(systemName: model.presence.isNear ? "person.fill.checkmark" : "figure.walk.departure")
                    Text(!model.presence.enabled ? "Off" : model.presence.isNear ? "Watch is near" : "Watch is away")
                    Spacer()
                    Text(link.rssi.map { "Signal \($0) dBm" + (model.presence.smoothedRSSI.map { " (avg \($0))" } ?? "") } ?? "No signal reading")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if let e = model.presence.lastEvent { Text(e).font(.caption).foregroundStyle(.secondary) }
                Text("Nothing happens until the watch has been near the Mac at least once, and it acts once per departure. The Mac is only ever locked, never unlocked: you still sign in yourself. To make the lock immediate, set System Settings ▸ Lock Screen ▸ Require password to \"Immediately\".")
                    .font(.caption).foregroundStyle(.secondary)
                if !MacSystem.canLockDirectly { Text("The system lock call isn't available on this macOS version, so the display is put to sleep instead.").font(.caption).foregroundStyle(.orange) }
            }
            Section("Nudges") {
                Toggle("Meeting about to start", isOn: $model.nudges.meetingEnabled)
                Picker("Warn", selection: $model.nudges.meetingLead) {
                    ForEach([2, 5, 10, 15], id: \.self) { Text("\($0) minutes before").tag($0) }
                }.disabled(!model.nudges.meetingEnabled)
                Toggle("Time to stand up", isOn: $model.nudges.sittingEnabled)
                Picker("After", selection: $model.nudges.sittingMinutes) {
                    ForEach([30, 45, 50, 60, 90], id: \.self) { Text("\($0) minutes at the Mac").tag($0) }
                }.disabled(!model.nudges.sittingEnabled)
                Toggle("Watch battery low (alert on the Mac)", isOn: $model.nudges.watchBatteryEnabled)
                Toggle("Mac battery low (alert on the watch)", isOn: $model.nudges.macBatteryEnabled)
                Toggle("Stress is high (suggest a break)", isOn: $model.nudges.stressEnabled)
                Text("Nudges to the watch need notifications switched on above. \"Stand up\" counts time since you last stopped for 5 minutes and resets when your watch records you walking. Stress is judged from the last 30 minutes of synced data.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Morning brief") {
                Toggle("Show a good-morning summary", isOn: $model.nudges.briefEnabled)
                Toggle("On the Mac", isOn: $model.nudges.briefOnMac).disabled(!model.nudges.briefEnabled)
                Toggle("On the watch", isOn: $model.nudges.briefOnWatch).disabled(!model.nudges.briefEnabled)
                HStack {
                    Button("Show it now") { model.nudges.deliverBrief(manual: true) }
                    if let d = model.nudges.lastBriefDate { Text("Last shown \(d.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
                }
                ForEach(model.nudges.lastBrief, id: \.self) { Text($0).font(.caption) }
                Text("Appears the first time you use the Mac after 5 am, once a day. It fetches last night's sleep from the watch first if it isn't in yet. Allow notifications for this app when macOS asks.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Calendar on the watch") {
                Toggle("Show my calendar events on the watch", isOn: $model.calendarEnabled)
                HStack {
                    switch model.calendar.access {
                    case .granted: Label("Calendar access allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied: Label("Calendar access denied — allow it in System Settings ▸ Privacy ▸ Calendars", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .unknown: Label("Not asked yet", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.calendar.access == .unknown { Button("Allow…") { model.calendar.requestAccess() } }
                }.font(.caption)
                ForEach(model.calendar.upcoming.prefix(4), id: \.start) { e in
                    HStack { Text(e.title).lineLimit(1); Spacer()
                        Text(Date(timeIntervalSince1970: TimeInterval(e.start)).formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary) }.font(.caption)
                }
            }
            Section("Siri") {
                Text("Say “Hey Siri” (or type to Siri) followed by a phrase that ends with the app's name:").font(.caption).foregroundStyle(.secondary)
                ForEach(["Find my watch with JICompanion", "Check my watch with JICompanion", "What's my heart rate in JICompanion",
                         "How many steps today in JICompanion", "What's my readiness in JICompanion", "How did I sleep according to JICompanion",
                         "What's my watch battery in JICompanion", "Morning brief from JICompanion", "Sync my watch with JICompanion",
                         "Send a message to my watch with JICompanion"], id: \.self) { Text("“\($0)”").font(.caption) }
                Text("The first time, macOS may take a minute to learn the phrases after the app is installed. If Siri doesn't react, open the Shortcuts app once and check that JICompanion's actions are listed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Shortcuts & automation") {
                Text("In the Shortcuts app, search for “JICompanion” to find actions such as Find My Watch, Sync Watch Time, Get Heart Rate, Get Readiness Score and Show Message on Watch. They also appear in Spotlight and work with Siri (“Find my watch with JICompanion”). Find My Watch, Sync Time, Sync Watch Data and Morning Brief are also available as controls: edit Control Center or the menu bar and look for JICompanion.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Run these from Shortcuts (\"Open URLs\"), Terminal (open \"…\"), Alfred or Raycast:").font(.caption).foregroundStyle(.secondary)
                ForEach(URLCommands.reference, id: \.0) { url, what in
                    VStack(alignment: .leading) { Text(url).font(.system(.caption, design: .monospaced)).textSelection(.enabled); Text(what).font(.caption2).foregroundStyle(.secondary) }
                }
                Text("Drop a .gpx or .fit file on the Dock icon or the menu-bar panel, double-click it with “Open With ▸ JICompanion”, or right-click it in Finder ▸ Quick Actions/Services ▸ Send to Watch with JICompanion.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Live data (heart rate, steps, readiness, sleep…) is written to a JSON file; read it with Shortcuts' \"Run Shell Script\" action:")
                    .font(.caption).foregroundStyle(.secondary)
                Text("cat ~/Library/Application\\ Support/JICompanion/status.json").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            Section("Import") {
                Button("Import Garmin data…") { importFiles() }
                Text("Choose .fit files, folders or .zip archives, such as the export from Garmin Connect (Account ▸ Data Management ▸ Export). Workouts and health records are added to your history.")
                    .font(.caption).foregroundStyle(.secondary)
                if let r = importResult { Text(r).font(.caption) }
            }
            Section("Fitness hexagons") {
                Stepper("Active minutes goal: \(model.minuteGoal) a day", value: $model.minuteGoal, in: 10...180, step: 5)
                Stepper("Active calories goal: \(model.calorieGoal) kcal a day", value: $model.calorieGoal, in: 100...2000, step: 50)
                Text("The step goal comes from your watch. Active minutes and calories update with each health-data sync; vigorous minutes count double.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Menu bar text") {
                Text("Choose what appears next to the clock, and in what order. Items without data are skipped.").font(.caption).foregroundStyle(.secondary)
                ChoiceEditor(choice: $model.menuBarItems, title: { $0.title }, symbol: { $0.symbol })
                Toggle("Show the watch icon", isOn: $model.menuBarShowIcon)
                Toggle("Show only the icon while the watch is disconnected", isOn: $model.menuBarIconOnlyWhenOffline)
                Picker("Separator", selection: $model.menuBarSeparator) {
                    Text("Space").tag("  "); Text("Dot  ·").tag(" · "); Text("Bar  |").tag(" | "); Text("Slash  /").tag(" / ")
                }.pickerStyle(.segmented)
                HStack { Text("Preview").foregroundStyle(.secondary); Spacer(); MenuBarLabel(model: model, link: link).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6)) }
            }
            Section("Menu bar panel") {
                Text("Choose the sections of the panel that opens when you click the menu-bar item, and their order.").font(.caption).foregroundStyle(.secondary)
                ChoiceEditor(choice: $model.popover, title: { $0.title }, symbol: { $0.symbol })
            }
            Section("App behaviour") {
                Toggle("Menu bar only (hide the Dock icon)", isOn: $model.menuBarOnly)
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let e = model.launchAtLoginError { Text(e).font(.caption).foregroundStyle(.orange) }
                Text("Open the main window any time from the menu-bar panel's Open button.").font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).navigationTitle("Settings")
    }
}

/// A list of choices with an on/off switch and up/down arrows for each.
struct ChoiceEditor<T: RawRepresentable & CaseIterable & Hashable & Identifiable>: View where T.RawValue == String {
    @Binding var choice: OrderedChoice<T>
    let title: (T) -> String
    let symbol: (T) -> String

    var body: some View {
        ForEach(choice.order) { item in
            HStack {
                Toggle(isOn: Binding(get: { choice.enabled.contains(item) }, set: { choice.set(item, enabled: $0) })) {
                    Label(title(item), systemImage: symbol(item))
                }
                Spacer()
                Button { choice.move(item, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(choice.order.first == item)
                Button { choice.move(item, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(choice.order.last == item)
            }.buttonStyle(.borderless)
        }
    }
}
