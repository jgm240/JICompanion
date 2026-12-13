import SwiftUI
import MapKit
import UniformTypeIdentifiers
import CompanionKit

struct SendToWatchView: View {
    @EnvironmentObject var link: GarminLink
    @EnvironmentObject var model: AppModel

    private enum Picked {
        case gpx(GPXFile, name: String)
        case fit([UInt8], FitFileSummary, name: String)
    }
    @State private var picked: Picked?
    @State private var courseName = ""
    @State private var error: String?
    @State private var dropping = false

    // workout builder
    @State private var wName = "Intervals"
    @State private var wSport = 1
    @State private var warmMin = 10
    @State private var repeats = 5
    @State private var workByDistance = false
    @State private var workValue = 3            // minutes, or hundreds of metres
    @State private var workTarget = 0           // 0 none, 1 heart rate, 2 pace
    @State private var lowValue = 160
    @State private var highValue = 175
    @State private var restMin = 2
    @State private var coolMin = 5

    /// True when the watch advertises support for the capability (or it hasn't told us yet).
    private func can(_ c: WatchCapabilities.Capability) -> Bool { link.capabilities?.has(c) ?? true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                statusBar
                capabilityLine
                fileSection
                workoutSection
            }.padding()
        }.navigationTitle("Send to Watch")
        .onAppear { takePending() }
        .onChange(of: model.pendingFile) { _, _ in takePending() }
    }

    private func takePending() {
        guard let u = model.pendingFile else { return }
        model.pendingFile = nil
        load(u)
    }

    private var capabilityLine: some View {
        let caps: [WatchCapabilities.Capability] = [.courseDownload, .workoutDownload, .waypointTransfer, .segments, .connectIQApps, .agps]
        return HStack(spacing: 14) {
            ForEach(caps, id: \.rawValue) { c in
                Label(c.title, systemImage: can(c) ? "checkmark.circle.fill" : "xmark.circle").font(.caption)
                    .foregroundStyle(can(c) ? .green : .secondary)
            }
        }
    }

    // MARK: status

    @ViewBuilder private var statusBar: some View {
        if let p = link.uploadProgress {
            HStack { ProgressView(value: p); Text("\(Int(p * 100)) %").monospacedDigit() }
        }
        if let m = link.uploadMessage { Label(m, systemImage: m.hasPrefix("Upload failed") ? "exclamationmark.triangle.fill" : "info.circle").font(.callout)
            .foregroundStyle(m.hasPrefix("Upload failed") ? .orange : .secondary) }
        if link.state != .ready { Label("Connect with a full session to send files (Device tab).", systemImage: "antenna.radiowaves.left.and.right.slash").foregroundStyle(.secondary) }
    }

    // MARK: routes, locations and ready-made FIT files

    private var fileSection: some View {
        GroupBox("Routes, waypoints and FIT files") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button("Choose GPX or FIT file…") { choose() }
                    Text("or drop a file here").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(dropping ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5])).foregroundStyle(.secondary))
                .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                    providers.first?.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                        if let d = item as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { DispatchQueue.main.async { load(u) } }
                    }
                    return true
                }
                if let error { Text(error).foregroundStyle(.orange).font(.callout) }
                switch picked {
                case .gpx(let g, let name):
                    gpxPreview(g, name)
                case .fit(let bytes, let s, let name):
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name).font(.headline)
                        if let t = s.type {
                            Text("\(t.title)\(s.name.map { " “\($0)”" } ?? "") · \(bytes.count) bytes").foregroundStyle(.secondary)
                            Button("Send to watch") { link.upload(bytes, as: t, label: s.name ?? name) }.disabled(link.state != .ready || link.isUploading)
                        } else { Text("This FIT file is not a course, workout, location or segment file, so there's nowhere to put it.").foregroundStyle(.orange) }
                    }
                case nil: EmptyView()
                }
                Text("GPX tracks become courses; GPX waypoints become saved locations. Only FIT files of type course, workout, locations, segment or schedule can be sent.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(4)
        }
    }

    @ViewBuilder private func gpxPreview(_ g: GPXFile, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !g.track.isEmpty {
                let s = CourseBuilder.summary(g.track)
                HStack {
                    TextField("Course name (16 characters)", text: $courseName).frame(maxWidth: 260)
                    Text("\(String(format: "%.2f", s.distance / 1000)) km · ↑\(Int(s.ascent)) m ↓\(Int(s.descent)) m · \(s.points) points").foregroundStyle(.secondary)
                }
                let coords = g.track.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                Map { MapPolyline(coordinates: coords).stroke(.blue, lineWidth: 4) }.frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 10))
                Button("Send as course") {
                    if let bytes = CourseBuilder.fit(track: g.track, name: courseName.isEmpty ? name : courseName) { link.upload(bytes, as: .course, label: courseName) }
                    else { error = "This track is too short to make a course." }
                }.disabled(link.state != .ready || link.isUploading || !can(.courseDownload))
                if !can(.courseDownload) { Text("This watch does not advertise course support.").font(.caption).foregroundStyle(.orange) }
            }
            if !g.waypoints.isEmpty {
                Text("\(g.waypoints.count) waypoint\(g.waypoints.count == 1 ? "" : "s"): \(g.waypoints.prefix(4).compactMap(\.name).joined(separator: ", "))").foregroundStyle(.secondary)
                Button("Send waypoints as saved locations (experimental)") {
                    if let bytes = LocationsBuilder.fit(g.waypoints) { link.upload(bytes, as: .location, label: "locations") }
                }.disabled(link.state != .ready || link.isUploading || !can(.waypointTransfer))
                if !can(.waypointTransfer) { Text("This watch does not advertise waypoint transfer, so saved locations will most likely be refused.").font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "gpx"), UTType(filenameExtension: "fit")].compactMap { $0 }
        if panel.runModal() == .OK, let u = panel.url { load(u) }
    }

    private func load(_ url: URL) {
        error = nil; picked = nil
        guard let data = try? Data(contentsOf: url), data.count < 10_000_000 else { error = "Could not read that file (max 10 MB)."; return }
        let name = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "gpx":
            guard let g = GPXParser.parse(data) else { error = "No track or waypoints found in that GPX file."; return }
            courseName = String((g.name ?? name).prefix(16)); picked = .gpx(g, name: String(name.prefix(16)))
        case "fit":
            guard let s = FitFileSummary.inspect([UInt8](data)) else { error = "That doesn't look like a valid FIT file."; return }
            picked = .fit([UInt8](data), s, name: name)
        default: error = "Choose a .gpx or .fit file."
        }
    }

    // MARK: workout builder

    private var workoutSection: some View {
        GroupBox("Build a workout") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Name", text: $wName).frame(width: 180)
                    Picker("Sport", selection: $wSport) { Text("Running").tag(1); Text("Cycling").tag(2); Text("Other").tag(0) }.frame(width: 190)
                }
                Stepper("Warm-up: \(warmMin) min" + (warmMin == 0 ? " (none)" : ""), value: $warmMin, in: 0...60)
                Stepper("Repeat \(repeats) ×", value: $repeats, in: 1...30)
                HStack {
                    Picker("Work by", selection: $workByDistance) { Text("time").tag(false); Text("distance").tag(true) }.pickerStyle(.segmented).frame(width: 200)
                    Stepper(workByDistance ? "\(workValue * 100) m" : "\(workValue) min", value: $workValue, in: 1...60)
                }
                Picker("Target", selection: $workTarget) { Text("None").tag(0); Text("Heart rate").tag(1); Text("Pace").tag(2) }.pickerStyle(.segmented).frame(width: 320)
                if workTarget == 1 {
                    HStack { Stepper("from \(lowValue) bpm", value: $lowValue, in: 60...220); Stepper("to \(highValue) bpm", value: $highValue, in: 60...220) }
                } else if workTarget == 2 {
                    HStack {
                        Stepper("faster than \(pace(lowValue * 2))/km", value: $lowValue, in: 100...400, step: 5)
                        Stepper("slower than \(pace(highValue * 2))/km", value: $highValue, in: 100...450, step: 5)
                    }
                }
                Stepper("Rest between: \(restMin) min" + (restMin == 0 ? " (none)" : ""), value: $restMin, in: 0...15)
                Stepper("Cool-down: \(coolMin) min" + (coolMin == 0 ? " (none)" : ""), value: $coolMin, in: 0...60)
                Button("Send workout to watch") { sendWorkout() }.disabled(link.state != .ready || link.isUploading || !can(.workoutDownload))
                Text("Workouts appear on the watch under Training ▸ Workouts.").font(.caption).foregroundStyle(.secondary)
            }.padding(4)
        }
    }

    private func pace(_ secPerKm: Int) -> String { String(format: "%d:%02d", secPerKm / 60, secPerKm % 60) }

    private func sendWorkout() {
        let target: WorkoutStep.Target
        switch workTarget {
        case 1: target = .heartRate(low: min(lowValue, highValue), high: max(lowValue, highValue))
        case 2: target = .pace(fastSecPerKm: min(lowValue, highValue) * 2, slowSecPerKm: max(lowValue, highValue) * 2)
        default: target = .none
        }
        let work = WorkoutStep(name: "Work", intensity: .interval, duration: workByDistance ? .distance(meters: workValue * 100) : .time(seconds: workValue * 60), target: target)
        let rest = restMin > 0 ? WorkoutStep(name: "Rest", intensity: .recovery, duration: .time(seconds: restMin * 60)) : nil
        let plan = WorkoutPlan(name: wName, sport: wSport, warmup: warmMin > 0 ? .time(seconds: warmMin * 60) : nil, repeats: repeats,
                               work: work, rest: rest, cooldown: coolMin > 0 ? .time(seconds: coolMin * 60) : nil)
        if let bytes = WorkoutBuilder.fit(plan) { link.upload(bytes, as: .workout, label: wName) }
    }

    // MARK: what the watch accepts

    @ViewBuilder private var foldersSection: some View {
        if !link.supportedFolders.isEmpty {
            GroupBox("Data files this watch can send") {
                Text(link.supportedFolders.map { "\($0.type.title) (\($0.name))" }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).padding(4)
            }
        }
    }
}
