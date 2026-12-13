import Foundation
import CompanionKit

/// Persists everything pulled from the watch as JSON in Application Support.
@MainActor
final class HealthStore: ObservableObject {
    @Published private(set) var batch = HealthBatch()
    @Published private(set) var activities: [Activity] = []
    private let activitiesURL: URL
    private var downloaded: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "downloadedFiles") ?? [])
    private let url: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("JICompanion")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("health.json")
        activitiesURL = dir.appendingPathComponent("activities.json")
        if let d = try? Data(contentsOf: activitiesURL), let a = try? JSONDecoder().decode([Activity].self, from: d) { activities = a }
        if let d = try? Data(contentsOf: url), let b = try? JSONDecoder().decode(HealthBatch.self, from: d) { batch = b }
    }

    private var lastSave = Date.distantPast

    /// Live samples arrive about once a second: keep them in memory, write the file at most every 30 s.
    func appendLive(_ sample: HeartRateSample) {
        if batch.heartRate.last?.date == sample.date { return }
        batch.heartRate.append(sample)
        if Date().timeIntervalSince(lastSave) > 30 { save() }
    }

    func appendMetric(_ key: String, _ value: Double) {
        batch.metrics[key, default: []].append(.init(date: Date(), value: value))
        if Date().timeIntervalSince(lastSave) > 30 { save() }
    }

    func save() {
        lastSave = Date()
        if let d = try? JSONEncoder().encode(batch) { try? d.write(to: url, options: .atomic) }
    }

    func merge(_ new: HealthBatch) {
        batch.heartRate = Self.union(batch.heartRate, new.heartRate)
        batch.sleep = Self.union(batch.sleep, new.sleep)
        batch.stress = Self.union(batch.stress, new.stress)
        batch.steps = Self.union(batch.steps, new.steps)
        batch.sleepScores.merge(new.sleepScores) { $1 }
        for (k, v) in new.metrics { batch.metrics[k] = Self.union(batch.metrics[k] ?? [], v) }
        if let d = try? JSONEncoder().encode(batch) { try? d.write(to: url, options: .atomic) }
    }

    private static func union<T: Identifiable>(_ a: [T], _ b: [T]) -> [T] where T.ID == Date {
        var m: [Date: T] = [:]
        for x in a + b { m[x.id] = x }
        return m.values.sorted { $0.id < $1.id }
    }

    private func key(_ e: DirectoryEntry) -> String { "\(e.index)-\(e.subType)-\(e.size)-\(Int(e.date.timeIntervalSince1970))" }
    func hasDownloaded(_ e: DirectoryEntry) -> Bool { downloaded.contains(key(e)) }
    func markDownloaded(_ e: DirectoryEntry) { downloaded.insert(key(e)); UserDefaults.standard.set(Array(downloaded), forKey: "downloadedFiles") }

    func addActivity(_ a: Activity) {
        activities.removeAll { $0.start == a.start }
        activities.append(a); activities.sort { $0.start > $1.start }
        if let d = try? JSONEncoder().encode(activities) { try? d.write(to: activitiesURL, options: .atomic) }
    }

    func series(_ metric: String, since: Date) -> [ValueSample] { (batch.metrics[metric] ?? []).filter { $0.date >= since } }

    /// Per-day maximum of a cumulative metric (steps-style counters that reset at midnight).
    func dailyMax(_ metric: String) -> [(day: Date, value: Double)] {
        let cal = Calendar.current
        return Dictionary(grouping: batch.metrics[metric] ?? [], by: { cal.startOfDay(for: $0.date) })
            .map { ($0.key, $0.value.map(\.value).max() ?? 0) }.sorted { $0.0 < $1.0 }
    }

    /// Imports `.fit` files (and folders / `.zip` archives, e.g. a Garmin Connect "export your data" download).
    @discardableResult
    func importFiles(_ urls: [URL]) -> (files: Int, workouts: Int) {
        var files = 0, workouts = 0
        func visit(_ url: URL) {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
            if isDir.boolValue {
                for u in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] { visit(u) }
            } else if url.pathExtension.lowercased() == "zip" {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("jicompanion-import-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                p.arguments = ["-qq", "-o", url.path, "-d", tmp.path]
                if (try? p.run()) != nil { p.waitUntilExit(); visit(tmp) }
            } else if url.pathExtension.lowercased() == "fit", let d = try? Data(contentsOf: url) {
                let msgs = FitParser.parse([UInt8](d))
                guard !msgs.isEmpty else { return }
                files += 1
                if let a = ActivityExtractor.extract(msgs) { addActivity(a); workouts += 1 } else { merge(HealthExtractor.extract(msgs)) }
            }
        }
        urls.forEach(visit)
        save()
        return (files, workouts)
    }

    // MARK: Derived

    var latestHR: HeartRateSample? { batch.heartRate.last }

    func heartRate(since: Date) -> [HeartRateSample] { batch.heartRate.filter { $0.date >= since } }

    struct DailySteps: Identifiable { let day: Date; let steps: Int; var id: Date { day } }
    var dailySteps: [DailySteps] {
        let cal = Calendar.current
        return Dictionary(grouping: batch.steps, by: { cal.startOfDay(for: $0.date) }).map { day, samples in
            let summed = Int(DailyTotals.total(Metric.steps, types: DailyTotals.stepTypes, in: batch.metrics, day: day))
            return DailySteps(day: day, steps: max(summed, samples.map(\.cumulative).max() ?? 0))
        }.sorted { $0.day < $1.day }
    }

    struct SleepSegment: Identifiable { let start: Date; let end: Date; let level: SleepLevel; var id: Date { start } }
    struct SleepNight: Identifiable {
        let segments: [SleepSegment]
        var id: Date { start }
        var start: Date { segments.first!.start }
        var end: Date { segments.last!.end }
        func minutes(_ l: SleepLevel) -> Int { Int(segments.filter { $0.level == l }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60) }
        var asleepMinutes: Int { minutes(.light) + minutes(.deep) + minutes(.rem) }
    }

    /// Groups level changes into nights (a gap > 3 h starts a new night).
    var nights: [SleepNight] {
        let s = batch.sleep
        guard s.count > 1 else { return [] }
        var nights: [[SleepSegment]] = [[]]
        for i in 0..<(s.count - 1) {
            let seg = SleepSegment(start: s[i].date, end: s[i + 1].date, level: s[i].level)
            if seg.end.timeIntervalSince(seg.start) > 3 * 3600 { if !nights[nights.count - 1].isEmpty { nights.append([]) }; continue }
            nights[nights.count - 1].append(seg)
        }
        return nights.filter { !$0.isEmpty }.map(SleepNight.init).reversed()
    }

    /// Resting heart rate for a night: the 10th-percentile reading while asleep (needs at least 5 samples).
    func restingHR(in night: SleepNight) -> Int? {
        let hr = batch.heartRate.filter { $0.date >= night.start && $0.date <= night.end }.map(\.bpm).sorted()
        return hr.count >= 5 ? hr[hr.count / 10] : nil
    }

    /// The most recent night, if it ended within the last 36 hours.
    var lastNight: SleepNight? {
        guard let n = nights.first, Date().timeIntervalSince(n.end) < 36 * 3600 else { return nil }
        return n
    }

    func readiness() -> Readiness? {
        let all = nights
        guard let night = all.first, Date().timeIntervalSince(night.end) < 36 * 3600 else { return nil }
        let earlier = all.dropFirst().prefix(14).compactMap { restingHR(in: $0) }.sorted()
        let baseline = earlier.count >= 3 ? earlier[earlier.count / 2] : nil
        let day = batch.stress.filter { $0.date > Date().addingTimeInterval(-86_400) }.map(\.value)
        return Readiness.compute(.init(
            asleepMinutes: night.asleepMinutes, deepMinutes: night.minutes(.deep), remMinutes: night.minutes(.rem),
            awakeMinutes: night.minutes(.awake), restingHR: restingHR(in: night), baselineRestingHR: baseline,
            averageStress: day.isEmpty ? nil : day.reduce(0, +) / day.count))
    }

    func score(for night: SleepNight) -> Int? {
        batch.sleepScores.first { abs($0.key.timeIntervalSince(night.end)) < 3 * 3600 }?.value
    }
}
