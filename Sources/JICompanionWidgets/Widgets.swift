import WidgetKit
import SwiftUI
import CompanionKit

// MARK: - Timeline

struct Entry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot?
    var stale: Bool { snap.map { date.timeIntervalSince($0.updated) > 30 * 60 } ?? true }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), snap: context.isPreview ? .sample : WidgetSnapshot.load() ?? .sample))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date(), snap = WidgetSnapshot.load()
        // The app also asks for a reload whenever data changes; this is the fallback.
        completion(Timeline(entries: [Entry(date: now, snap: snap), Entry(date: now.addingTimeInterval(1800), snap: snap)],
                            policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

// MARK: - Shared pieces

private func shortSteps(_ n: Int) -> String { n >= 10_000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }
private func hm(_ minutes: Int) -> String { "\(minutes / 60) h \(minutes % 60) m" }

private struct Sparkline: View {
    let values: [Int]
    var body: some View {
        GeometryReader { g in
            if values.count > 1, let lo = values.min(), let hi = values.max(), hi > lo {
                Path { p in
                    for (i, v) in values.enumerated() {
                        let pt = CGPoint(x: g.size.width * CGFloat(i) / CGFloat(values.count - 1),
                                         y: g.size.height * (1 - CGFloat(v - lo) / CGFloat(hi - lo)))
                        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                    }
                }.stroke(.red, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct StaleNote: View {
    let entry: Entry
    var body: some View {
        if entry.stale {
            Text(entry.snap == nil ? "Open JICompanion" : "Updated \(entry.snap!.updated.formatted(date: .omitted, time: .shortened))")
                .font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }
}

private func ring(_ progress: Double, _ color: Color, _ symbol: String) -> some View {
    ZStack {
        Circle().stroke(color.opacity(0.2), lineWidth: 6)
        Circle().trim(from: 0, to: min(max(progress, 0), 1)).stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
        Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(color)
    }
}

// MARK: - Heart rate & steps

struct VitalsView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    var body: some View {
        let s = entry.snap
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Heart rate", systemImage: "heart.fill").font(.caption).foregroundStyle(.red)
                    Text(s?.heartRate.map { "\($0)" } ?? "–").font(.system(size: 40, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6)
                    Text(s?.restingHeartRate.map { "resting \($0)" } ?? "bpm").font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    HStack { Image(systemName: "figure.walk"); Text(s?.steps.map(shortSteps) ?? "–").fontWeight(.medium) }.font(.callout)
                    StaleNote(entry: entry)
                }
            } else {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Heart rate", systemImage: "heart.fill").font(.caption).foregroundStyle(.red)
                        Text(s?.heartRate.map { "\($0)" } ?? "–").font(.system(size: 44, weight: .semibold, design: .rounded))
                        Text(s?.restingHeartRate.map { "resting \($0) bpm" } ?? "bpm").font(.caption2).foregroundStyle(.secondary)
                        Sparkline(values: s?.heartRateTrend ?? []).frame(height: 28)
                    }
                    VStack(spacing: 6) {
                        let p = Double(s?.steps ?? 0) / Double(max(s?.stepGoal ?? 10_000, 1))
                        ring(p, .green, "figure.walk").frame(width: 62, height: 62)
                        Text(s?.steps.map(shortSteps) ?? "–").font(.headline)
                        Text(s?.stepGoal.map { "of \(shortSteps($0))" } ?? "steps").font(.caption2).foregroundStyle(.secondary)
                        StaleNote(entry: entry)
                    }.frame(width: 90)
                }
            }
        }.containerBackground(.fill.tertiary, for: .widget)
    }
}

struct VitalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JICompanionVitals", provider: Provider()) { VitalsView(entry: $0) }
            .configurationDisplayName("Heart rate & steps").description("Live heart rate and today's steps from your watch.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Readiness & sleep

struct ReadinessView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    private func color(_ v: Int) -> Color { v >= 80 ? .green : v >= 60 ? .mint : v >= 40 ? .orange : .red }
    var body: some View {
        let s = entry.snap
        Group {
            HStack(spacing: 14) {
                VStack(spacing: 4) {
                    let score = s?.readinessScore
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 8)
                        Circle().trim(from: 0, to: Double(score ?? 0) / 100).stroke(color(score ?? 0), style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text(score.map { "\($0)" } ?? "–").font(.system(size: 26, weight: .bold, design: .rounded))
                    }.frame(width: family == .systemSmall ? 70 : 84, height: family == .systemSmall ? 70 : 84)
                    Text(s?.readinessLabel ?? "Readiness").font(.caption.weight(.medium))
                }
                if family != .systemSmall {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(s?.sleepMinutes.map(hm) ?? "No sleep data", systemImage: "bed.double.fill").font(.callout)
                        if let d = s?.deepMinutes, let r = s?.remMinutes {
                            Text("Deep \(d) min · REM \(r) min").font(.caption).foregroundStyle(.secondary)
                        }
                        if let rhr = s?.restingHeartRate { Label("Resting \(rhr) bpm", systemImage: "heart").font(.caption).foregroundStyle(.secondary) }
                        StaleNote(entry: entry)
                    }
                }
            }
        }.containerBackground(.fill.tertiary, for: .widget)
    }
}

struct ReadinessWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JICompanionReadiness", provider: Provider()) { ReadinessView(entry: $0) }
            .configurationDisplayName("Readiness & sleep").description("Your readiness score and last night's sleep.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Today overview

struct TodayView: View {
    let entry: Entry
    var body: some View {
        let s = entry.snap
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("JICompanion", systemImage: "hexagon.fill").font(.headline)
                Spacer()
                if let b = s?.batteryPercent { Label("\(b)%", systemImage: "battery.75").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading) {
                    Label(s?.heartRate.map { "\($0) bpm" } ?? "– bpm", systemImage: "heart.fill").font(.title3.weight(.semibold)).foregroundStyle(.red)
                    Sparkline(values: s?.heartRateTrend ?? []).frame(height: 30)
                }
                VStack(alignment: .leading) {
                    Label(s?.steps.map { "\($0)" } ?? "–", systemImage: "figure.walk").font(.title3.weight(.semibold))
                    ProgressView(value: Double(s?.steps ?? 0), total: Double(max(s?.stepGoal ?? 10_000, 1))).tint(.green)
                    Text(s?.stepGoal.map { "goal \($0)" } ?? "").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                Label(s?.readinessScore.map { "Readiness \($0) · \(s?.readinessLabel ?? "")" } ?? "Readiness –", systemImage: "gauge.with.dots.needle.67percent").font(.callout)
                Spacer()
                Label(s?.sleepMinutes.map(hm) ?? "–", systemImage: "bed.double.fill").font(.callout)
            }
            if let sym = s?.weatherSymbol, let t = s?.temperatureC {
                HStack { Image(systemName: sym).symbolRenderingMode(.multicolor); Text("\(t)° \(s?.weatherTitle ?? "")"); Text(s?.place ?? "").foregroundStyle(.secondary); Spacer() }.font(.callout)
            }
            if let title = s?.nextEventTitle {
                HStack { Image(systemName: "calendar").foregroundStyle(.secondary); Text(title).lineLimit(1)
                    Spacer(); if let t = s?.nextEventStart { Text(t.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary) } }.font(.callout)
            }
            if let w = s?.lastWorkout { Label(w, systemImage: "figure.run").font(.callout).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            StaleNote(entry: entry)
        }.containerBackground(.fill.tertiary, for: .widget)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JICompanionToday", provider: Provider()) { TodayView(entry: $0) }
            .configurationDisplayName("Today").description("Heart rate, steps, readiness, sleep, weather and your next event.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: - Fitness hexagons

struct HexagonsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    var body: some View {
        let day = entry.snap?.fitness.flatMap { Calendar.current.isDateInToday($0.day) ? $0 : nil } ?? FitnessDay(day: Date())
        Group {
            if family == .systemSmall { HexagonsView(day: day) }
            else { HStack(spacing: 16) { HexagonsView(day: day); HexagonLegend(day: day); Spacer(minLength: 0) } }
        }.containerBackground(.fill.tertiary, for: .widget)
    }
}

struct HexagonsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JICompanionHexagons", provider: Provider()) { HexagonsWidgetView(entry: $0) }
            .configurationDisplayName("Fitness Hexagons").description("Today's steps, active minutes and calories.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct JICompanionWidgets: WidgetBundle {
    var body: some Widget {
        HexagonsWidget(); VitalsWidget(); ReadinessWidget(); TodayWidget()
        if #available(macOS 26.0, *) { FindWatchControl(); SyncTimeControl(); SyncHealthControl(); MorningBriefControl() }
    }
}
