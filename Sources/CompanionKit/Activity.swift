import Foundation

/// A recorded workout: the FIT `session` summary plus the GPS/heart-rate track from its `record` messages.
public struct Activity: Codable, Hashable, Identifiable {
    public struct Point: Codable, Hashable {
        public var date: Date
        public var lat: Double?, lon: Double?, altitude: Double?
        public var heartRate: Int?, speed: Double?, distance: Double?, cadence: Int?
        public init(date: Date, lat: Double? = nil, lon: Double? = nil, altitude: Double? = nil,
                    heartRate: Int? = nil, speed: Double? = nil, distance: Double? = nil, cadence: Int? = nil) {
            self.date = date; self.lat = lat; self.lon = lon; self.altitude = altitude
            self.heartRate = heartRate; self.speed = speed; self.distance = distance; self.cadence = cadence
        }
    }
    public var id: Date { start }
    public var start: Date
    public var sport: Int
    public var subSport: Int
    public var durationSeconds: Double       // timer time (without pauses)
    public var elapsedSeconds: Double
    public var distanceMeters: Double
    public var calories: Int?
    public var avgHeartRate: Int?, maxHeartRate: Int?
    public var ascent: Int?, descent: Int?
    public var avgSpeed: Double?              // m/s
    public var steps: Int?
    public var avgCadence: Int?
    public var name: String?
    public var points: [Point]

    public init(start: Date, sport: Int, subSport: Int = 0, durationSeconds: Double, elapsedSeconds: Double, distanceMeters: Double,
                calories: Int? = nil, avgHeartRate: Int? = nil, maxHeartRate: Int? = nil, ascent: Int? = nil, descent: Int? = nil,
                avgSpeed: Double? = nil, steps: Int? = nil, avgCadence: Int? = nil, name: String? = nil, points: [Point] = []) {
        self.start = start; self.sport = sport; self.subSport = subSport; self.durationSeconds = durationSeconds
        self.elapsedSeconds = elapsedSeconds; self.distanceMeters = distanceMeters; self.calories = calories
        self.avgHeartRate = avgHeartRate; self.maxHeartRate = maxHeartRate; self.ascent = ascent; self.descent = descent
        self.avgSpeed = avgSpeed; self.steps = steps; self.avgCadence = avgCadence; self.name = name; self.points = points
    }

    public var sportName: String {
        if let n = name, !n.isEmpty { return n }
        switch sport {
        case 1: return "Run"; case 2: return "Ride"; case 4: return "Fitness"; case 5: return "Swim"; case 10: return "Training"
        case 11: return "Walk"; case 12: return "Cross-country ski"; case 13: return "Alpine ski"; case 14: return "Snowboard"
        case 15: return "Row"; case 16: return "Mountaineering"; case 17: return "Hike"; case 19: return "Paddle"; case 20: return "Climb"
        default: return "Workout"
        }
    }
    public var sportSymbol: String {
        switch sport {
        case 1: "figure.run"; case 2: "figure.outdoor.cycle"; case 5: "figure.pool.swim"; case 11: "figure.walk"; case 17: "figure.hiking"
        case 12, 13, 14: "figure.skiing.downhill"; case 15: "figure.rower"; case 4, 10: "figure.strengthtraining.traditional"
        case 16: "mountain.2.fill"; default: "figure.mixed.cardio"
        }
    }
    public var paceSecondsPerKm: Double? { distanceMeters > 100 && durationSeconds > 0 ? durationSeconds / (distanceMeters / 1000) : nil }
    public var route: [Point] { points.filter { $0.lat != nil && $0.lon != nil } }
}

public enum ActivityExtractor {
    private static func degrees(_ semicircles: Int64) -> Double { Double(semicircles) * 180.0 / 2_147_483_648.0 }

    /// Reads the `session` and `record` messages of one activity FIT file.
    public static func extract(_ messages: [FitMessage]) -> Activity? {
        guard let s = messages.first(where: { $0.globalNumber == 18 }) else { return nil }
        let f = s.fields
        guard let startRaw = f[2] ?? f[253] else { return nil }
        let points: [Activity.Point] = messages.filter { $0.globalNumber == 20 }.compactMap { m in
            guard let ts = m.fields[253] else { return nil }
            let alt: Double? = (m.fields[78] ?? m.fields[2]).map { Double($0) / 5.0 - 500.0 }
            let spd: Double? = (m.fields[73] ?? m.fields[6]).map { Double($0) / 1000.0 }
            return Activity.Point(date: GarminTime.toDate(UInt32(truncatingIfNeeded: ts)),
                                  lat: m.fields[0].map(degrees), lon: m.fields[1].map(degrees), altitude: alt,
                                  heartRate: (m.fields[3] ?? m.fields[136]).map { Int($0) }, speed: spd,
                                  distance: m.fields[5].map { Double($0) / 100.0 }, cadence: m.fields[4].map { Int($0) })
        }
        return Activity(
            start: GarminTime.toDate(UInt32(truncatingIfNeeded: startRaw)),
            sport: Int(f[5] ?? 0), subSport: Int(f[6] ?? 0),
            durationSeconds: Double(f[8] ?? f[7] ?? 0) / 1000.0, elapsedSeconds: Double(f[7] ?? 0) / 1000.0,
            distanceMeters: Double(f[9] ?? 0) / 100.0, calories: f[11].map { Int($0) },
            avgHeartRate: f[16].map { Int($0) }, maxHeartRate: f[17].map { Int($0) },
            ascent: f[22].map { Int($0) }, descent: f[23].map { Int($0) },
            avgSpeed: (f[124] ?? f[14]).map { Double($0) / 1000.0 }, steps: f[10].map { Int($0) }, avgCadence: f[18].map { Int($0) },
            points: points)
    }

    /// GPX 1.1 with heart rate in the Garmin TrackPointExtension.
    public static func gpx(_ a: Activity) -> String {
        let iso = ISO8601DateFormatter()
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        var x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="JICompanion" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
        <metadata><time>\(iso.string(from: a.start))</time></metadata>
        <trk><name>\(esc(a.sportName)) \(iso.string(from: a.start))</name><trkseg>

        """
        for p in a.route {
            x += "<trkpt lat=\"\(String(format: "%.7f", p.lat!))\" lon=\"\(String(format: "%.7f", p.lon!))\">"
            if let e = p.altitude { x += "<ele>\(String(format: "%.1f", e))</ele>" }
            x += "<time>\(iso.string(from: p.date))</time>"
            if let h = p.heartRate { x += "<extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>\(h)</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>" }
            x += "</trkpt>\n"
        }
        return x + "</trkseg></trk></gpx>\n"
    }
}
