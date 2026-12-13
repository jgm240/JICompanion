import Foundation

/// A description of a GPX or FIT file for Quick Look and similar previews.
public struct FilePreview: Equatable {
    public struct Coordinate: Equatable { public var lat: Double, lon: Double; public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon } }
    public var kind: String                 // "Course", "Run", "Workout", …
    public var title: String
    public var lines: [String]
    public var route: [Coordinate]
    public var markers: [Coordinate]

    public static func make(data: Data, fileExtension ext: String) -> FilePreview? {
        switch ext.lowercased() {
        case "gpx": return gpx(data)
        case "fit": return fit([UInt8](data))
        default: return nil
        }
    }

    private static func km(_ m: Double) -> String { String(format: "%.2f km", m / 1000) }
    private static func clock(_ s: Double) -> String {
        let t = Int(s); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    static func gpx(_ data: Data) -> FilePreview? {
        guard let g = GPXParser.parse(data) else { return nil }
        var lines: [String] = []
        if !g.track.isEmpty {
            let s = CourseBuilder.summary(g.track)
            lines.append("\(km(s.distance))  ·  ↑ \(Int(s.ascent)) m  ↓ \(Int(s.descent)) m  ·  \(s.points) points")
        }
        if !g.waypoints.isEmpty {
            lines.append("\(g.waypoints.count) waypoint\(g.waypoints.count == 1 ? "" : "s"): " + g.waypoints.prefix(4).compactMap(\.name).joined(separator: ", "))
        }
        return FilePreview(kind: g.track.isEmpty ? "Waypoints" : "Route", title: g.name ?? "GPX file", lines: lines,
                           route: g.track.map { .init(lat: $0.lat, lon: $0.lon) }, markers: g.waypoints.map { .init(lat: $0.lat, lon: $0.lon) })
    }

    static func fit(_ bytes: [UInt8]) -> FilePreview? {
        let msgs = FitParser.parse(bytes)
        guard let id = msgs.first(where: { $0.globalNumber == 0 }), let type = id.fields[0] else { return nil }
        func deg(_ v: Int64) -> Double { Double(v) * 180.0 / 2_147_483_648.0 }
        let name = msgs.first(where: { $0.globalNumber == 31 })?.text[5] ?? msgs.first(where: { $0.globalNumber == 26 })?.text[8]
        let route: [Coordinate] = msgs.filter { $0.globalNumber == 20 }.compactMap { m in
            guard let la = m.fields[0], let lo = m.fields[1] else { return nil }
            return Coordinate(lat: deg(la), lon: deg(lo))
        }
        switch type {
        case 4:
            guard let a = ActivityExtractor.extract(msgs) else { return FilePreview(kind: "Activity", title: name ?? "Activity", lines: [], route: route, markers: []) }
            var l = ["\(km(a.distanceMeters))  ·  \(clock(a.durationSeconds))"]
            var more: [String] = []
            if let p = a.paceSecondsPerKm, a.sport == 1 || a.sport == 11 || a.sport == 17 { more.append(String(format: "pace %d:%02d /km", Int(p) / 60, Int(p) % 60)) }
            if let h = a.avgHeartRate { more.append("avg \(h) bpm" + (a.maxHeartRate.map { ", max \($0)" } ?? "")) }
            if let up = a.ascent { more.append("↑ \(up) m") }
            if let c = a.calories { more.append("\(c) kcal") }
            if !more.isEmpty { l.append(more.joined(separator: "  ·  ")) }
            l.append(a.start.formatted(date: .complete, time: .shortened))
            return FilePreview(kind: a.sportName, title: a.name ?? a.sportName, lines: l, route: route, markers: [])
        case 6:
            var l: [String] = []
            if route.count > 1 {
                let pts = route.map { GPXPoint(lat: $0.lat, lon: $0.lon) }
                l.append("\(km(CourseBuilder.summary(pts).distance))  ·  \(route.count) points")
            }
            return FilePreview(kind: "Course", title: name ?? "Course", lines: l, route: route, markers: [])
        case 5:
            let steps = msgs.filter { $0.globalNumber == 27 }.count
            return FilePreview(kind: "Workout", title: name ?? "Workout", lines: ["\(steps) step\(steps == 1 ? "" : "s")"], route: [], markers: [])
        case 8:
            let marks: [Coordinate] = msgs.filter { $0.globalNumber == 29 }.compactMap { m in
                guard let la = m.fields[2], let lo = m.fields[3] else { return nil }
                return Coordinate(lat: deg(la), lon: deg(lo))
            }
            let names = msgs.filter { $0.globalNumber == 29 }.compactMap { $0.text[1] }
            return FilePreview(kind: "Locations", title: name ?? "Saved locations",
                               lines: ["\(marks.count) location\(marks.count == 1 ? "" : "s")" + (names.isEmpty ? "" : ": " + names.prefix(4).joined(separator: ", "))],
                               route: [], markers: marks)
        case 32: return FilePreview(kind: "Monitoring", title: "Daily health data", lines: ["\(msgs.count) records"], route: [], markers: [])
        case 49: return FilePreview(kind: "Sleep", title: "Sleep data", lines: ["\(msgs.count) records"], route: [], markers: [])
        default: return FilePreview(kind: "FIT file", title: name ?? "FIT file", lines: ["\(msgs.count) records, file type \(type)"], route: [], markers: [])
        }
    }
}
