import SwiftUI
import CompanionKit

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var link: GarminLink
    @EnvironmentObject var store: HealthStore
    @Environment(\.openWindow) private var openWindow

    private var connected: Bool { link.state == .ready || link.state == .live }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ForEach(model.popover.active) { sectionView($0) }
            footer
        }
        .padding(14).frame(width: 330)
        .onAppear { model.music.refresh(); model.calendar.loadUpcoming() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            FileDrop.urls(from: providers) { model.openFiles($0) }
            return true
        }
    }

    private var header: some View {
        HStack {
            Circle().fill(connected ? Color.green : Color.secondary).frame(width: 8, height: 8)
            Text(link.knownName ?? "No watch paired").font(.headline)
            Spacer()
            if let b = link.batteryLevel { Label("\(b)%", systemImage: "battery.75").font(.caption).foregroundStyle(.secondary) }
            Text(statusText).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func sectionView(_ s: PopoverSection) -> some View {
        switch s {
        case .hexagons:
            let today = model.fitnessDay()
            HStack(spacing: 14) { HexagonsView(day: today).frame(width: 84, height: 84); HexagonLegend(day: today, compact: true); Spacer() }
        case .vitals: vitals
        case .readiness: Divider(); readinessRow
        case .weather: if let w = model.weather.snapshot { Divider(); weatherRow(w) }
        case .calendar: calendarRows
        case .music: if let np = model.music.nowPlaying { Divider(); musicRow(np) }
        case .actions: Divider(); actions
        }
    }

    private var vitals: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading) {
                Label(link.liveHeartRate.map { "\($0)" } ?? "–", systemImage: "heart.fill")
                    .font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.red)
                Text(link.restingHeartRate.map { "resting \($0) bpm" } ?? "bpm").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Label(link.liveSteps.map { "\($0)" } ?? "–", systemImage: "figure.walk").font(.title2.weight(.semibold))
                if let goal = link.stepGoal, let s = link.liveSteps, goal > 0 {
                    ProgressView(value: min(Double(s) / Double(goal), 1)).frame(width: 110)
                    Text("of \(goal)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var readinessRow: some View {
        HStack {
            if let r = store.readiness() {
                Gauge(value: Double(r.score), in: 0...100) { Text("") } currentValueLabel: { Text("\(r.score)") }
                    .gaugeStyle(.accessoryCircularCapacity).tint(.green)
                VStack(alignment: .leading) { Text("Readiness: \(r.label)").font(.subheadline.weight(.medium)); sleepLine }
            } else { sleepLine }
            Spacer()
        }
    }

    private func weatherRow(_ w: WeatherSnapshot) -> some View {
        HStack {
            Image(systemName: w.current.condition.symbol).font(.title2).frame(width: 34)
            VStack(alignment: .leading) {
                Text("\(w.current.tempC)° in \(w.place)").font(.subheadline.weight(.medium))
                Text("\(w.current.lowC)° / \(w.current.highC)° · \(w.current.condition.title)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var calendarRows: some View {
        let next = model.calendar.upcoming.filter { Date(timeIntervalSince1970: TimeInterval($0.end)) > Date() }.prefix(3)
        if !next.isEmpty {
            Divider()
            ForEach(Array(next), id: \.start) { e in
                HStack {
                    Image(systemName: "calendar").foregroundStyle(.secondary).frame(width: 20)
                    Text(e.title).lineLimit(1).font(.subheadline)
                    Spacer()
                    Text(e.allDay ? "all day" : Date(timeIntervalSince1970: TimeInterval(e.start)).formatted(date: .omitted, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func musicRow(_ np: MusicBridge.NowPlaying) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(np.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(np.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { model.music.perform(.previous) } label: { Image(systemName: "backward.fill") }
            Button { model.music.perform(.togglePlayPause) } label: { Image(systemName: np.playing ? "pause.fill" : "play.fill") }
            Button { model.music.perform(.next) } label: { Image(systemName: "forward.fill") }
        }.buttonStyle(.borderless)
    }

    private var actions: some View {
        HStack {
            Button("Sync time") { link.syncTime() }.disabled(link.state != .ready)
            Button("Sync now") { link.syncHealth() }.disabled(link.state != .ready || link.syncProgress != nil)
            Button(link.findingWatch ? "Stop" : "Find watch") { link.findingWatch ? link.stopFindingWatch() : link.findWatch() }.disabled(link.state != .ready)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.phoneRinging { Button("Stop ringing (watch is looking for this Mac)") { model.stopRinging() }.buttonStyle(.borderedProminent) }
            Divider()
            HStack {
                if link.state == .idle, link.knownName != nil { Button("Reconnect") { link.reconnectKnown() } }
                Spacer()
                Button("Open") { NSApp.setActivationPolicy(.regular); openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                Button("Quit") { NSApp.terminate(nil) }
            }
            if let p = link.syncProgress { Text(p).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var sleepLine: some View {
        Group {
            if let n = store.lastNight {
                Text("Slept \(n.asleepMinutes / 60) h \(n.asleepMinutes % 60) min").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No recent sleep data").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var statusText: String {
        switch link.state {
        case .ready: "connected"
        case .live: "live only"
        case .connecting, .pairing: "connecting…"
        case .scanning: "scanning…"
        case .poweredOff: "Bluetooth off"
        case .unauthorized: "no Bluetooth access"
        case .idle: "disconnected"
        }
    }
}

extension FitWeatherCondition {
    var title: String {
        switch self {
        case .clear: "Clear"; case .partlyCloudy: "Partly cloudy"; case .mostlyCloudy: "Mostly cloudy"; case .cloudy: "Cloudy"
        case .rain, .lightRain, .scatteredShowers: "Rain"; case .heavyRain: "Heavy rain"
        case .snow, .lightSnow: "Snow"; case .heavySnow: "Heavy snow"; case .thunderstorms, .scatteredThunderstorms: "Thunderstorms"
        case .fog, .hazy: "Fog"; case .windy: "Windy"; case .wintryMix, .lightRainSnow, .heavyRainSnow, .hail: "Wintry mix"
        }
    }
    var symbol: String {
        switch self {
        case .clear: "sun.max.fill"; case .partlyCloudy: "cloud.sun.fill"; case .mostlyCloudy, .cloudy: "cloud.fill"
        case .rain, .lightRain, .scatteredShowers: "cloud.rain.fill"; case .heavyRain: "cloud.heavyrain.fill"
        case .snow, .lightSnow, .heavySnow: "cloud.snow.fill"; case .thunderstorms, .scatteredThunderstorms: "cloud.bolt.rain.fill"
        case .fog, .hazy: "cloud.fog.fill"; case .windy: "wind"; case .wintryMix, .lightRainSnow, .heavyRainSnow, .hail: "cloud.sleet.fill"
        }
    }
}
