import SwiftUI
import Charts
import CompanionKit

enum Tab: String, CaseIterable, Identifiable {
    case today = "Today", device = "Device", heart = "Heart Rate", sleep = "Sleep", body = "Body", activity = "Activity", workouts = "Workouts", send = "Send to Watch", settings = "Settings", log = "Log"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: "gauge.with.dots.needle.67percent"; case .device: "watch.analog"; case .heart: "heart.fill"
        case .sleep: "bed.double.fill"; case .body: "lungs.fill"; case .activity: "figure.walk"; case .workouts: "figure.run"; case .send: "square.and.arrow.up.on.square"; case .settings: "gearshape"; case .log: "terminal"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var tab: Tab? = .today
    var body: some View {
        NavigationSplitView {
            List(selection: $tab) {
                ForEach(Tab.allCases) { t in Label(t.rawValue, systemImage: t.icon).tag(t) }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Wordmark().frame(width: 150).padding(.top, 6).padding(.bottom, 8).frame(maxWidth: .infinity)
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            switch tab ?? .today {
            case .today: TodayView()
            case .device: DeviceView()
            case .heart: HeartView()
            case .sleep: SleepView()
            case .body: BodyView()
            case .workouts: WorkoutsView()
            case .send: SendToWatchView()
            case .activity: ActivityView()
            case .settings: SettingsView()
            case .log: LogView()
            }
        }
        .onChange(of: model.requestedTab) { _, t in if let t { tab = t; model.requestedTab = nil } }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            FileDrop.urls(from: providers) { model.openFiles($0) }
            return true
        }
        .safeAreaInset(edge: .top) {
            if let m = model.fileMessage {
                HStack { Image(systemName: "checkmark.circle.fill"); Text(m); Spacer(); Button("Dismiss") { model.fileMessage = nil } }
                    .padding(8).background(.green.opacity(0.2))
            }
            if model.phoneRinging {
                HStack {
                    Image(systemName: "bell.and.waves.left.and.right.fill")
                    Text("Your watch is looking for this Mac").font(.headline)
                    Spacer()
                    Button("Stop ringing") { model.stopRinging() }.buttonStyle(.borderedProminent)
                }.padding(10).background(.orange.opacity(0.25))
            }
        }
    }
}

struct DeviceView: View {
    @EnvironmentObject var link: GarminLink
    @State private var passkey = ""

    var status: String {
        switch link.state {
        case .unauthorized: "Bluetooth access denied — enable it in System Settings ▸ Privacy & Security"
        case .poweredOff: "Bluetooth is off"
        case .idle: "Not connected"
        case .scanning: "Scanning…"
        case .connecting: "Connecting…"
        case .pairing: "Pairing — accept the request on the Mac and confirm on the watch"
        case .live: "Connected — live heart rate and steps (time sync and history need Garmin authentication)"
        case .ready: "Connected"
        }
    }

    var body: some View {
        Form {
            Section("Watch") {
                LabeledContent("Status", value: status)
                if let i = link.info {
                    LabeledContent("Model", value: i.deviceModel.isEmpty ? i.deviceName : i.deviceModel)
                    LabeledContent("Firmware", value: String(format: "%.2f", Double(i.softwareVersion) / 100))
                    if let b = link.batteryLevel { LabeledContent("Battery", value: "\(b) %") }
                } else if let n = link.knownName { LabeledContent("Paired with", value: n) }
                HStack {
                    switch link.state {
                    case .ready, .live: Button("Disconnect") { link.disconnect() }
                    case .connecting, .pairing: Button("Cancel") { link.disconnect() }
                    default:
                        Button("Pair / Scan") { link.startScan() }.disabled(link.state == .poweredOff || link.state == .unauthorized)
                        if link.knownName != nil { Button("Reconnect") { link.reconnectKnown() } }
                    }
                }
                .buttonStyle(.bordered)
                if link.state == .idle || link.state == .scanning, link.knownName != nil {
                    Button("Forget this watch", role: .destructive) { link.forgetDevice() }.buttonStyle(.link)
                }
            }
            if link.state == .scanning {
                Section("Nearby devices — on the watch: Settings ▸ Phone ▸ Pair Phone") {
                    ForEach(link.found) { d in
                        HStack {
                            Image(systemName: d.isGarmin ? "watch.analog" : "dot.radiowaves.left.and.right")
                            Text(d.name); Spacer(); Text("\(d.rssi) dBm").foregroundStyle(.secondary)
                            Button("Pair") { link.connect(d.id) }.buttonStyle(.borderedProminent)
                        }
                    }
                    if link.found.isEmpty { ProgressView().controlSize(.small) }
                }
            }
            if link.passkeyRequested {
                Section("Enter the code shown on your watch") {
                    HStack {
                        TextField("Code", text: $passkey).frame(width: 140)
                        Button("Pair") { link.submitPasskey(passkey); passkey = "" }.buttonStyle(.borderedProminent)
                    }
                }
            }
            if let caps = link.capabilities {
                Section("What this watch supports") {
                    DisclosureGroup("Advertised capabilities") {
                        ForEach(WatchCapabilities.Capability.allCases, id: \.rawValue) { c in
                            Label(c.title, systemImage: caps.has(c) ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(caps.has(c) ? Color.green : Color.secondary)
                        }
                    }
                }
            }
            Section("Sync") {
                HStack {
                    Button { link.syncTime() } label: { Label("Sync Time", systemImage: "clock.arrow.2.circlepath") }.buttonStyle(.bordered)
                    Text(link.lastTimeSync.map { "Last: \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Never synced")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button { link.findingWatch ? link.stopFindingWatch() : link.findWatch() } label: {
                        Label(link.findingWatch ? "Stop ringing" : "Find my watch", systemImage: "bell.and.waves.left.and.right")
                    }.buttonStyle(.bordered)
                    Text("Makes the watch ring and flash for 30 seconds.").foregroundStyle(.secondary)
                }
                HStack {
                    Button { link.syncHealth() } label: { Label("Sync Health Data", systemImage: "arrow.triangle.2.circlepath") }.buttonStyle(.bordered)
                    if let p = link.syncProgress { ProgressView().controlSize(.small); Text(p).foregroundStyle(.secondary) }
                }
            }
            .disabled(link.state != .ready)
        }
        .formStyle(.grouped).navigationTitle("Device")
    }
}

struct HeartView: View {
    @EnvironmentObject var store: HealthStore
    @EnvironmentObject var link: GarminLink
    @State private var hours = 24

    var body: some View {
        let data = store.heartRate(since: Date().addingTimeInterval(-Double(hours) * 3600))
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            LiveHeartChart()
            Divider()
            HStack(spacing: 24) {
                Stat("Latest", store.latestHR.map { "\($0.bpm) bpm" } ?? "–")
                Stat("Resting", link.restingHeartRate.map { "\($0)" } ?? "–")
                Stat("Min", data.map(\.bpm).min().map { "\($0)" } ?? "–")
                Stat("Avg", data.isEmpty ? "–" : "\(data.map(\.bpm).reduce(0, +) / data.count)")
                Stat("Max", data.map(\.bpm).max().map { "\($0)" } ?? "–")
                Spacer()
                Picker("Range", selection: $hours) { Text("6 h").tag(6); Text("24 h").tag(24); Text("7 d").tag(168) }
                    .pickerStyle(.segmented).frame(width: 180)
            }
            if data.isEmpty { ContentUnavailableView("No heart-rate data yet", systemImage: "heart", description: Text("Connect your watch on the Device tab. Live readings appear within a few seconds.")) }
            else {
                Chart(data) { LineMark(x: .value("Time", $0.date), y: .value("BPM", $0.bpm)).foregroundStyle(.red) }
                    .chartYScale(domain: 40...200)
                    .frame(height: 220)
            }
            if !store.batch.stress.isEmpty {
                Text("Stress").font(.headline)
                Chart(store.batch.stress.filter { $0.date > Date().addingTimeInterval(-Double(hours) * 3600) }) {
                    AreaMark(x: .value("Time", $0.date), y: .value("Stress", $0.value)).foregroundStyle(.orange.opacity(0.6))
                }.chartYScale(domain: 0...100).frame(height: 140)
            }
        }.padding()
        }.navigationTitle("Heart Rate")
    }
}

struct SleepView: View {
    @EnvironmentObject var store: HealthStore
    var body: some View {
        let nights = store.nights
        if nights.isEmpty { ContentUnavailableView("No sleep data", systemImage: "bed.double", description: Text("Sync health data from the Device tab.")) }
        else {
            List(nights.prefix(14)) { n in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(n.end.formatted(date: .complete, time: .omitted)).font(.headline)
                        Spacer()
                        if let s = store.score(for: n) { Text("Score \(s)").foregroundStyle(.secondary) }
                    }
                    Text("\(n.start.formatted(date: .omitted, time: .shortened)) – \(n.end.formatted(date: .omitted, time: .shortened))  ·  asleep \(n.asleepMinutes / 60) h \(n.asleepMinutes % 60) min")
                        .foregroundStyle(.secondary)
                    Chart(n.segments) {
                        BarMark(xStart: .value("Start", $0.start), xEnd: .value("End", $0.end), y: .value("Stage", $0.level.label))
                            .foregroundStyle(by: .value("Stage", $0.level.label))
                    }
                    .chartYScale(domain: ["Awake", "REM", "Light", "Deep"]).chartLegend(.hidden).frame(height: 110)
                    HStack(spacing: 20) {
                        Stat("Deep", "\(n.minutes(.deep)) min"); Stat("Light", "\(n.minutes(.light)) min")
                        Stat("REM", "\(n.minutes(.rem)) min"); Stat("Awake", "\(n.minutes(.awake)) min")
                    }
                }.padding(.vertical, 8)
            }.navigationTitle("Sleep")
        }
    }
}

struct ActivityView: View {
    @EnvironmentObject var store: HealthStore
    @EnvironmentObject var link: GarminLink
    var body: some View {
        let d = store.dailySteps
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 24) {
                Stat("Steps today (live)", link.liveSteps.map { "\($0)" } ?? "–")
                Stat("Goal", link.stepGoal.map { "\($0)" } ?? "–")
            }
            if d.isEmpty { ContentUnavailableView("No step history yet", systemImage: "figure.walk", description: Text("History needs the full Garmin session. Live steps show above while connected.")) }
            else {
                Chart(d.suffix(14)) { BarMark(x: .value("Day", $0.day, unit: .day), y: .value("Steps", $0.steps)).foregroundStyle(.green) }
            }
        }.padding().navigationTitle("Activity")
    }
}

struct LogView: View {
    @EnvironmentObject var link: GarminLink
    var body: some View {
        ScrollView { Text(link.log.joined(separator: "\n")).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding() }
            .navigationTitle("Protocol Log")
    }
}

struct Stat: View {
    let title: String, value: String
    init(_ t: String, _ v: String) { title = t; value = v }
    var body: some View { VStack(alignment: .leading) { Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.title3.monospacedDigit()) } }
}
