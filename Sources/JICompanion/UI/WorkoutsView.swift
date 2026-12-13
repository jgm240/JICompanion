import SwiftUI
import Charts
import MapKit
import CompanionKit

struct WorkoutsView: View {
    @EnvironmentObject var store: HealthStore
    @State private var selected: Date?

    var body: some View {
        if store.activities.isEmpty {
            ContentUnavailableView("No workouts yet", systemImage: "figure.run",
                                   description: Text("Record an activity on the watch, then sync. You can also import Garmin Connect exports in Settings."))
                .navigationTitle("Workouts")
        } else {
            HSplitView {
                List(store.activities, selection: $selected) { a in
                    HStack {
                        Image(systemName: a.sportSymbol).frame(width: 26).foregroundStyle(.tint)
                        VStack(alignment: .leading) {
                            Text(a.sportName).font(.headline)
                            Text(a.start.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(distance(a.distanceMeters)).font(.callout.monospacedDigit())
                    }.tag(a.id)
                }
                .frame(minWidth: 240, idealWidth: 270, maxWidth: 340)
                Group {
                    if let a = store.activities.first(where: { $0.id == selected }) ?? store.activities.first { WorkoutDetail(activity: a) }
                }.frame(minWidth: 420)
            }
            .navigationTitle("Workouts")
            .onAppear { if selected == nil { selected = store.activities.first?.id } }
        }
    }
}

func distance(_ m: Double) -> String { m >= 1000 ? String(format: "%.2f km", m / 1000) : "\(Int(m)) m" }
func duration(_ s: Double) -> String {
    let t = Int(s); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

struct WorkoutDetail: View {
    let activity: Activity

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(activity.sportName).font(.largeTitle.bold())
                        Text(activity.start.formatted(date: .complete, time: .shortened)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { exportGPX() } label: { Label("Export GPX", systemImage: "square.and.arrow.up") }.disabled(activity.route.isEmpty)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 14) {
                    Stat("Time", duration(activity.durationSeconds))
                    Stat("Distance", distance(activity.distanceMeters))
                    if let p = activity.paceSecondsPerKm, activity.sport == 1 || activity.sport == 11 || activity.sport == 17 {
                        Stat("Pace", String(format: "%d:%02d /km", Int(p) / 60, Int(p) % 60))
                    } else if let s = activity.avgSpeed, s > 0 { Stat("Avg speed", String(format: "%.1f km/h", s * 3.6)) }
                    if let v = activity.avgHeartRate { Stat("Avg HR", "\(v) bpm") }
                    if let v = activity.maxHeartRate { Stat("Max HR", "\(v) bpm") }
                    if let v = activity.calories { Stat("Calories", "\(v) kcal") }
                    if let v = activity.ascent { Stat("Ascent", "\(v) m") }
                    if let v = activity.descent { Stat("Descent", "\(v) m") }
                    if let v = activity.steps { Stat("Steps", "\(v)") }
                }
                let coords = activity.route.map { CLLocationCoordinate2D(latitude: $0.lat!, longitude: $0.lon!) }
                if coords.count > 1 {
                    Map { MapPolyline(coordinates: coords).stroke(.blue, lineWidth: 4)
                        Marker("Start", coordinate: coords.first!).tint(.green); Marker("End", coordinate: coords.last!).tint(.red) }
                        .frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                let hr = activity.points.compactMap { p in p.heartRate.map { (p.date, $0) } }
                if hr.count > 2 {
                    Text("Heart rate").font(.headline)
                    Chart(hr, id: \.0) { LineMark(x: .value("Time", $0.0), y: .value("bpm", $0.1)).foregroundStyle(.red) }.frame(height: 150)
                }
                let alt = activity.points.compactMap { p in p.altitude.map { (p.date, $0) } }
                if alt.count > 2 {
                    Text("Elevation").font(.headline)
                    Chart(alt, id: \.0) { AreaMark(x: .value("Time", $0.0), y: .value("m", $0.1)).foregroundStyle(.brown.opacity(0.5)) }
                        .chartYScale(domain: .automatic(includesZero: false)).frame(height: 120)
                }
                let spd = activity.points.compactMap { p in p.speed.map { (p.date, $0 * 3.6) } }
                if spd.count > 2 {
                    Text("Speed (km/h)").font(.headline)
                    Chart(spd, id: \.0) { LineMark(x: .value("Time", $0.0), y: .value("km/h", $0.1)).foregroundStyle(.blue) }.frame(height: 120)
                }
            }.padding()
        }
    }

    private func exportGPX() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "gpx")!]
        panel.nameFieldStringValue = "\(activity.sportName) \(activity.start.formatted(.iso8601.year().month().day())).gpx"
        if panel.runModal() == .OK, let url = panel.url { try? ActivityExtractor.gpx(activity).write(to: url, atomically: true, encoding: .utf8) }
    }
}
