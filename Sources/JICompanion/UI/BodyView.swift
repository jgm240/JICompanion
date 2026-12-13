import SwiftUI
import Charts
import CompanionKit

struct BodyView: View {
    @EnvironmentObject var store: HealthStore
    @EnvironmentObject var link: GarminLink
    @State private var days = 3

    private var since: Date { Date().addingTimeInterval(-Double(days) * 86_400) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Picker("Range", selection: $days) { Text("24 h").tag(1); Text("3 days").tag(3); Text("7 days").tag(7); Text("30 days").tag(30) }
                        .pickerStyle(.segmented).frame(width: 300)
                    Spacer()
                    if let b = link.batteryLevel { Label("\(b) %", systemImage: batteryIcon(b)) }
                }
                chart("Body battery", Metric.bodyBattery, unit: "%", color: .green, domain: 0...100, area: true)
                chart("Blood oxygen (SpO2)", Metric.spo2, unit: "%", color: .blue, domain: 80...100)
                chart("Respiration", Metric.respiration, unit: "breaths/min", color: .teal)
                chart("Heart-rate variability", Metric.hrv, unit: "ms", color: .purple)
                bars("Calories (active)", Metric.calories, unit: "kcal", color: .orange)
                bars("Distance", Metric.distance, unit: "m", color: .indigo)
                bars("Intensity minutes", Metric.moderateMinutes, unit: "min", color: .pink, extra: Metric.vigorousMinutes)
                liveSensors
            }.padding()
        }.navigationTitle("Body")
    }

    private func batteryIcon(_ b: Int) -> String { b > 75 ? "battery.100" : b > 50 ? "battery.75" : b > 25 ? "battery.50" : "battery.25" }

    @ViewBuilder private func chart(_ title: String, _ key: String, unit: String, color: Color, domain: ClosedRange<Double>? = nil, area: Bool = false) -> some View {
        let data = store.series(key, since: since)
        VStack(alignment: .leading) {
            HStack { Text(title).font(.headline); Spacer()
                if let l = data.last { Text("\(String(format: l.value < 10 ? "%.1f" : "%.0f", l.value)) \(unit)").foregroundStyle(.secondary).monospacedDigit() } }
            if data.count < 2 {
                Text("No data yet — sync, or the watch hasn't recorded this.").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart(data) {
                    if area { AreaMark(x: .value("Time", $0.date), y: .value(unit, $0.value)).foregroundStyle(color.opacity(0.35)) }
                    LineMark(x: .value("Time", $0.date), y: .value(unit, $0.value)).foregroundStyle(color)
                }
                .chartYScale(domain: domain ?? (data.map(\.value).min()! - 2)...(data.map(\.value).max()! + 2)).frame(height: 130)
            }
        }
    }

    @ViewBuilder private func bars(_ title: String, _ key: String, unit: String, color: Color, extra: String? = nil) -> some View {
        let main = store.dailyMax(key).filter { $0.day >= Calendar.current.startOfDay(for: since) }
        let more = extra.map { k in Dictionary(uniqueKeysWithValues: store.dailyMax(k).map { ($0.day, $0.value) }) } ?? [:]
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            if main.isEmpty { Text("No data yet.").font(.caption).foregroundStyle(.secondary) }
            else {
                Chart(main, id: \.day) { BarMark(x: .value("Day", $0.day, unit: .day), y: .value(unit, $0.value + (more[$0.day] ?? 0) * (extra == nil ? 0 : 2))).foregroundStyle(color) }
                    .frame(height: 110)
                if extra != nil { Text("Vigorous minutes count double.").font(.caption2).foregroundStyle(.tertiary) }
            }
        }
    }

    @ViewBuilder private var liveSensors: some View {
        GroupBox("Live sensors") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Stream extra sensors from the watch", isOn: Binding(get: { link.liveSensorsOn }, set: { link.setLiveSensors($0) }))
                    .disabled(link.state != .ready && link.state != .live)
                Text("Keeps the watch's sensors running, which uses more battery. Turn off when you don't need it.").font(.caption).foregroundStyle(.secondary)
                if link.liveSensorsOn {
                    HStack(spacing: 24) {
                        Stat("SpO2", link.liveSpO2.map { "\($0) %" } ?? "–")
                        Stat("Respiration", link.liveRespiration.map { "\($0) /min" } ?? "–")
                        Stat("Beat interval", link.liveBeatInterval.map { "\($0) ms" } ?? "–")
                    }
                    let unsupported = link.liveStatus.filter { $0.value != 0 }.keys.sorted()
                    if !unsupported.isEmpty { Text("Not offered by this watch: services \(unsupported.map(String.init).joined(separator: ", "))").font(.caption2).foregroundStyle(.secondary) }
                    ForEach(link.liveRaw.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                        HStack { Text(k).font(.caption); Spacer(); Text(v).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary) }
                    }
                }
            }.padding(4)
        }
    }
}
