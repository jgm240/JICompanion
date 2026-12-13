import SwiftUI
import CompanionKit

struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var link: GarminLink
    @EnvironmentObject var store: HealthStore

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                card("Fitness hexagons", "hexagon") { hexagonCard }
                card("Readiness", "gauge.with.dots.needle.67percent") { readiness }
                card("Right now", "heart.fill") { liveCard }
                card("Weather", "cloud.sun.fill") { weatherCard }
                card("Music", "music.note") { musicCard }
                card("Calendar", "calendar") { calendarCard }
            }.padding()
        }.navigationTitle("Today")
    }

    private func card<C: View>(_ title: String, _ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            content()
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var hexagonCard: some View {
        let today = model.fitnessDay()
        HStack(spacing: 18) {
            HexagonsView(day: today).frame(width: 130, height: 130)
            HexagonLegend(day: today)
        }
        HStack(spacing: 8) {
            ForEach((0..<7).reversed(), id: \.self) { back in
                let date = Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date()
                VStack(spacing: 2) {
                    HexagonsView(day: model.fitnessDay(date)).frame(width: 30, height: 30)
                    Text(date.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(back == 0 ? .primary : .secondary)
                }
            }
        }
    }

    @ViewBuilder private var readiness: some View {
        if let r = store.readiness() {
            HStack(spacing: 16) {
                Gauge(value: Double(r.score), in: 0...100) { Text("") } currentValueLabel: { Text("\(r.score)").font(.title.bold()) }
                    .gaugeStyle(.accessoryCircularCapacity).scaleEffect(1.5).frame(width: 80, height: 80).tint(color(r.score))
                VStack(alignment: .leading) { Text(r.label).font(.title3.weight(.semibold)); Text("based on last night").font(.caption).foregroundStyle(.secondary) }
            }
            ForEach(r.components, id: \.name) { c in
                HStack { Text(c.name).font(.caption); Spacer(); Text(c.detail).font(.caption).foregroundStyle(.secondary); Text("\(c.score)").font(.caption.monospacedDigit()).frame(width: 28, alignment: .trailing) }
            }
            Text("This is the app's own score, not Garmin's.").font(.caption2).foregroundStyle(.tertiary)
        } else {
            Text("Not enough data yet. Sync after a night of sleep and your readiness appears here.").foregroundStyle(.secondary)
        }
    }

    private func color(_ s: Int) -> Color { s >= 80 ? .green : s >= 60 ? .mint : s >= 40 ? .orange : .red }

    @ViewBuilder private var liveCard: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            VStack(alignment: .leading) {
                Text(link.liveHeartRate.map { "\($0)" } ?? "–").font(.system(size: 44, weight: .semibold, design: .rounded)).foregroundStyle(.red)
                Text(link.restingHeartRate.map { "bpm · resting \($0)" } ?? "bpm").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading) {
                Text(link.liveSteps.map { "\($0)" } ?? "–").font(.system(size: 34, weight: .semibold, design: .rounded))
                Text(link.stepGoal.map { "steps of \($0)" } ?? "steps").font(.caption).foregroundStyle(.secondary)
            }
        }
        if let g = link.stepGoal, let s = link.liveSteps, g > 0 { ProgressView(value: min(Double(s) / Double(g), 1)) }
        if let n = store.lastNight {
            Text("Last night: \(n.asleepMinutes / 60) h \(n.asleepMinutes % 60) min asleep · deep \(n.minutes(.deep)) min · REM \(n.minutes(.rem)) min").font(.caption).foregroundStyle(.secondary)
        }
        syncLine
    }

    private var syncLine: some View {
        HStack {
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
            Text("Health data: \(link.lastHealthSync.map { $0.formatted(.relative(presentation: .named)) } ?? "never synced") · clock: \(link.lastTimeSync.map { $0.formatted(.relative(presentation: .named)) } ?? "never")")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var weatherCard: some View {
        if let w = model.weather.snapshot {
            HStack {
                Image(systemName: w.current.condition.symbol).font(.system(size: 40)).symbolRenderingMode(.multicolor)
                VStack(alignment: .leading) {
                    Text("\(w.current.tempC)° · \(w.current.condition.title)").font(.title3.weight(.semibold))
                    Text("\(w.place) · \(w.current.lowC)° / \(w.current.highC)° · wind \(Int(w.current.windSpeedMS)) m/s").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                ForEach(w.daily.dropFirst().prefix(4), id: \.date) { d in
                    VStack { Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.caption2); Image(systemName: d.condition.symbol).symbolRenderingMode(.multicolor)
                        Text("\(d.highC)°/\(d.lowC)°").font(.caption2.monospacedDigit()) }
                }
            }
        } else { Text(model.weather.status).foregroundStyle(.secondary) }
        HStack {
            Link("Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.caption2)
            Button("Send to watch now") { model.pushWeather(force: true) }.disabled(link.state != .ready || !model.weatherEnabled)
            Text(model.weatherEnabled ? "" : "Off in Settings").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var calendarCard: some View {
        if model.calendar.access != .granted {
            Text("Allow Calendar access in Settings to see events here and on your watch.").foregroundStyle(.secondary)
        } else if model.calendar.upcoming.isEmpty {
            Text("No events in the next 7 days.").foregroundStyle(.secondary)
        } else {
            ForEach(model.calendar.upcoming.prefix(5), id: \.start) { e in
                HStack {
                    Text(e.title).lineLimit(1)
                    Spacer()
                    Text(e.allDay ? "all day" : Date(timeIntervalSince1970: TimeInterval(e.start)).formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var musicCard: some View {
        if let np = model.music.nowPlaying {
            Text(np.title).font(.title3.weight(.semibold)).lineLimit(1)
            Text("\(np.artist) — \(np.album)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 18) {
                Button { model.music.perform(.previous) } label: { Image(systemName: "backward.fill") }
                Button { model.music.perform(.togglePlayPause) } label: { Image(systemName: np.playing ? "pause.circle.fill" : "play.circle.fill").font(.title) }
                Button { model.music.perform(.next) } label: { Image(systemName: "forward.fill") }
                Text(np.app).font(.caption).foregroundStyle(.secondary)
            }.buttonStyle(.borderless)
        } else {
            Text("Nothing playing in Music or Spotify.").foregroundStyle(.secondary)
            Button("Refresh") { model.music.refresh() }
        }
        Text(link.watchWantsMusic ? "Watch music controls are active." : "Open the music controls on the watch to connect them.").font(.caption).foregroundStyle(.secondary)
        if let e = model.music.lastError { Text(e).font(.caption2).foregroundStyle(.orange) }
    }
}
