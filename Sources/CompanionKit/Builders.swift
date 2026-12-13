import Foundation

// MARK: - GPX

public struct GPXPoint: Equatable { public var lat: Double, lon: Double, ele: Double?, name: String?
    public init(lat: Double, lon: Double, ele: Double? = nil, name: String? = nil) { self.lat = lat; self.lon = lon; self.ele = ele; self.name = name } }

public struct GPXFile: Equatable {
    public var name: String?
    public var track: [GPXPoint] = []
    public var waypoints: [GPXPoint] = []
}

public enum GPXParser {
    private final class Delegate: NSObject, XMLParserDelegate {
        var file = GPXFile()
        private var stack: [String] = [], text = "", cur: GPXPoint?, trackName: String?, routePoints: [GPXPoint] = []
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            stack.append(e); text = ""
            if ["trkpt", "wpt", "rtept"].contains(e), let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init) { cur = GPXPoint(lat: la, lon: lo) }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let parent = stack.count >= 2 ? stack[stack.count - 2] : ""
            switch e {
            case "ele": cur?.ele = Double(t)
            case "name":
                if parent == "wpt" { cur?.name = t } else if parent == "trk" || parent == "rte" { if trackName == nil, !t.isEmpty { trackName = t } }
                else if parent == "metadata", file.name == nil, !t.isEmpty { file.name = t }
            case "trkpt": if let c = cur { file.track.append(c) }; cur = nil
            case "rtept": if let c = cur { routePoints.append(c) }; cur = nil
            case "wpt": if let c = cur { file.waypoints.append(c) }; cur = nil
            default: break
            }
            if !stack.isEmpty { stack.removeLast() }
            text = ""
        }
        func finish() -> GPXFile {
            if file.track.isEmpty { file.track = routePoints }
            if let n = trackName { file.name = n }
            return file
        }
    }
    public static func parse(_ data: Data) -> GPXFile? {
        let d = Delegate(); let p = XMLParser(data: data); p.delegate = d
        guard p.parse() else { return nil }
        let f = d.finish()
        return f.track.isEmpty && f.waypoints.isEmpty ? nil : f
    }
}

// MARK: - Course (route with turn-by-turn-less breadcrumb)

public enum CourseBuilder {
    public static func haversine(_ a: GPXPoint, _ b: GPXPoint) -> Double {
        let r = 6_371_000.0, dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    public struct Summary: Equatable { public var points: Int, distance: Double, ascent: Double, descent: Double }

    /// Keeps at most `maxPoints` points (first and last always kept) so the watch's memory isn't exceeded.
    public static func decimate(_ pts: [GPXPoint], maxPoints: Int = 4000) -> [GPXPoint] {
        guard pts.count > maxPoints, maxPoints > 2 else { return pts }
        let step = Double(pts.count - 1) / Double(maxPoints - 1)
        return (0..<maxPoints).map { pts[min(pts.count - 1, Int((Double($0) * step).rounded()))] }
    }

    public static func summary(_ track: [GPXPoint]) -> Summary {
        var d = 0.0, up = 0.0, down = 0.0
        for (a, b) in zip(track, track.dropFirst()) {
            d += haversine(a, b)
            if let ea = a.ele, let eb = b.ele { if eb > ea { up += eb - ea } else { down += ea - eb } }
        }
        return Summary(points: track.count, distance: d, ascent: up, descent: down)
    }

    /// FIT course file (file_id 6, course, lap, start/stop events, records) as Gadgetbridge builds it.
    public static func fit(track rawTrack: [GPXPoint], name: String, speed: Double = 1.4, sport: Int = 0, created: Date = Date()) -> [UInt8]? {
        let track = decimate(rawTrack)
        guard track.count >= 2 else { return nil }
        let t0 = Int(GarminTime.fromDate(created))
        let W = FitWriter.self
        var w = FitWriter()

        // 1. accumulate distance/time
        var cum = [Double](repeating: 0, count: track.count), ts = [Int](repeating: t0, count: track.count)
        var up = 0.0, down = 0.0
        for i in 1..<track.count {
            let seg = haversine(track[i - 1], track[i]); cum[i] = cum[i - 1] + seg
            ts[i] = t0 + Int((cum[i] / speed).rounded(.down))
            if let a = track[i - 1].ele, let b = track[i].ele { if b > a { up += b - a } else { down += a - b } }
        }
        let total = cum.last!, elapsed = ts.last! - t0

        w.define(local: 0, global: 0, [.init(0, 1, W.enum8), .init(1, 2, W.uint16), .init(2, 2, W.uint16), .init(3, 4, W.uint32z), .init(4, 4, W.uint32), .init(5, 2, W.uint16)])
        w.record(local: 0, W.u8(6), W.u16(1), W.u16(65534), W.u32(1), W.u32(t0), W.u16(1))
        w.define(local: 1, global: 49, [.init(0, 2, W.uint16)])
        w.record(local: 1, W.u16(1))
        w.define(local: 2, global: 31, [.init(4, 1, W.enum8), .init(5, 16, W.string)])
        w.record(local: 2, W.u8(sport), W.str(name, size: 16))
        w.define(local: 3, global: 19, [.init(3, 4, W.sint32), .init(4, 4, W.sint32), .init(5, 4, W.sint32), .init(6, 4, W.sint32),
                                        .init(7, 4, W.uint32), .init(8, 4, W.uint32), .init(9, 4, W.uint32), .init(21, 2, W.uint16), .init(22, 2, W.uint16), .init(253, 4, W.uint32)])
        let f = track.first!, l = track.last!
        w.record(local: 3, W.s32(W.semicircles(f.lat)), W.s32(W.semicircles(f.lon)), W.s32(W.semicircles(l.lat)), W.s32(W.semicircles(l.lon)),
                 W.u32(elapsed * 1000), W.u32(elapsed * 1000), W.u32(Int(total * 100)), W.u16(Int(up)), W.u16(Int(down)), W.u32(t0))
        w.define(local: 4, global: 21, [.init(0, 1, W.enum8), .init(1, 1, W.enum8), .init(4, 1, W.uint8), .init(253, 4, W.uint32)])
        w.record(local: 4, W.u8(0), W.u8(0), W.u8(0), W.u32(t0))                 // timer start
        w.record(local: 4, W.u8(0), W.u8(9), W.u8(0), W.u32(ts.last!))           // timer stop (all)
        w.define(local: 5, global: 20, [.init(0, 4, W.sint32), .init(1, 4, W.sint32), .init(2, 2, W.uint16), .init(5, 4, W.uint32), .init(253, 4, W.uint32)])
        for (i, p) in track.enumerated() {
            w.record(local: 5, W.s32(W.semicircles(p.lat)), W.s32(W.semicircles(p.lon)),
                     W.u16(Int(((p.ele ?? 0) + 500) * 5)), W.u32(Int(cum[i] * 100)), W.u32(ts[i]))
        }
        return w.finish()
    }
}

// MARK: - Saved locations (waypoints)

public enum LocationsBuilder {
    /// FIT "locations" file (file_id 8) with one `location` message (29) per waypoint. Experimental: the format is
    /// taken from the FIT profile, not from Gadgetbridge, which has no waypoint writer.
    public static func fit(_ points: [GPXPoint], created: Date = Date()) -> [UInt8]? {
        let pts = Array(points.prefix(100))
        guard !pts.isEmpty else { return nil }
        let t0 = Int(GarminTime.fromDate(created)); let W = FitWriter.self
        var w = FitWriter()
        w.define(local: 0, global: 0, [.init(0, 1, W.enum8), .init(1, 2, W.uint16), .init(2, 2, W.uint16), .init(3, 4, W.uint32z), .init(4, 4, W.uint32)])
        w.record(local: 0, W.u8(8), W.u16(1), W.u16(65534), W.u32(1), W.u32(t0))
        w.define(local: 1, global: 29, [.init(0, 16, W.string), .init(1, 4, W.sint32), .init(2, 4, W.sint32), .init(3, 1, W.enum8), .init(4, 2, W.uint16), .init(254, 2, W.uint16)])
        for (i, p) in pts.enumerated() {
            w.record(local: 1, W.str(p.name ?? "Point \(i + 1)", size: 16), W.s32(W.semicircles(p.lat)), W.s32(W.semicircles(p.lon)),
                     W.u8(0), W.u16(Int(((p.ele ?? 0) + 500) * 5)), W.u16(i))
        }
        return w.finish()
    }
}

// MARK: - Structured workouts

public struct WorkoutStep: Equatable, Identifiable {
    public enum Duration: Equatable { case time(seconds: Int), distance(meters: Int), open }
    public enum Target: Equatable { case none, heartRate(low: Int, high: Int), pace(fastSecPerKm: Int, slowSecPerKm: Int) }
    public enum Intensity: Int { case active = 0, rest, warmup, cooldown, recovery, interval }
    public var id = UUID()
    public var name: String
    public var intensity: Intensity
    public var duration: Duration
    public var target: Target
    public init(name: String, intensity: Intensity, duration: Duration, target: Target = .none) {
        self.name = name; self.intensity = intensity; self.duration = duration; self.target = target
    }
}

public struct WorkoutPlan: Equatable {
    public var name: String
    public var sport: Int                      // FIT sport: 1 running, 2 cycling, 0 generic…
    public var warmup: WorkoutStep.Duration?
    public var repeats: Int
    public var work: WorkoutStep?              // repeated
    public var rest: WorkoutStep?              // repeated, after each work step
    public var cooldown: WorkoutStep.Duration?
    public init(name: String, sport: Int = 1, warmup: WorkoutStep.Duration? = nil, repeats: Int = 1, work: WorkoutStep? = nil, rest: WorkoutStep? = nil, cooldown: WorkoutStep.Duration? = nil) {
        self.name = name; self.sport = sport; self.warmup = warmup; self.repeats = repeats; self.work = work; self.rest = rest; self.cooldown = cooldown
    }

    /// Flattens to FIT steps; a repeat step refers back to the first repeated step's index.
    func steps() -> [(step: WorkoutStep?, repeatFrom: Int?, count: Int?)] {
        var out: [(WorkoutStep?, Int?, Int?)] = []
        if let w = warmup { out.append((WorkoutStep(name: "Warm up", intensity: .warmup, duration: w), nil, nil)) }
        if let work {
            let first = out.count
            out.append((work, nil, nil))
            if let rest { out.append((rest, nil, nil)) }
            if repeats > 1 { out.append((nil, first, repeats)) }
        }
        if let c = cooldown { out.append((WorkoutStep(name: "Cool down", intensity: .cooldown, duration: c), nil, nil)) }
        return out
    }
}

public enum WorkoutBuilder {
    /// FIT workout file: file_id (5), workout (26), workout_step (27)*.
    public static func fit(_ plan: WorkoutPlan, created: Date = Date()) -> [UInt8]? {
        let list = plan.steps()
        guard !list.isEmpty else { return nil }
        let t0 = Int(GarminTime.fromDate(created)); let W = FitWriter.self
        var w = FitWriter()
        w.define(local: 0, global: 0, [.init(0, 1, W.enum8), .init(1, 2, W.uint16), .init(2, 2, W.uint16), .init(3, 4, W.uint32z), .init(4, 4, W.uint32)])
        w.record(local: 0, W.u8(5), W.u16(1), W.u16(65534), W.u32(1), W.u32(t0))
        w.define(local: 1, global: 26, [.init(4, 1, W.enum8), .init(6, 2, W.uint16), .init(8, 16, W.string)])
        w.record(local: 1, W.u8(plan.sport), W.u16(list.count), W.str(plan.name, size: 16))
        w.define(local: 2, global: 27, [.init(254, 2, W.uint16), .init(0, 16, W.string), .init(1, 1, W.enum8), .init(2, 4, W.uint32),
                                        .init(3, 1, W.enum8), .init(4, 4, W.uint32), .init(5, 4, W.uint32), .init(6, 4, W.uint32), .init(7, 1, W.enum8)])
        for (i, e) in list.enumerated() {
            if let from = e.repeatFrom, let n = e.count {   // repeat step
                w.record(local: 2, W.u16(i), W.str("Repeat", size: 16), W.u8(6), W.u32(from), W.u8(2), W.u32(n), W.u32(0), W.u32(0), W.u8(0))
                continue
            }
            let s = e.step!
            var dType = 5, dVal = 0
            switch s.duration {
            case .time(let sec): dType = 0; dVal = sec * 1000
            case .distance(let m): dType = 1; dVal = m * 100
            case .open: dType = 5
            }
            var tType = 2, tVal = 0, lo = 0, hi = 0
            switch s.target {
            case .none: break
            case .heartRate(let low, let high): tType = 1; lo = low + 100; hi = high + 100          // FIT: bpm + 100
            case .pace(let fast, let slow):                                                         // speed in mm/s
                tType = 0; lo = Int(1_000_000.0 / Double(max(slow, 1))); hi = Int(1_000_000.0 / Double(max(fast, 1)))
            }
            w.record(local: 2, W.u16(i), W.str(s.name, size: 16), W.u8(dType), W.u32(dVal), W.u8(tType), W.u32(tVal), W.u32(lo), W.u32(hi), W.u8(s.intensity.rawValue))
        }
        return w.finish()
    }
}
