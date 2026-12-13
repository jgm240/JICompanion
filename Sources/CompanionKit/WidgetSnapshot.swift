import Foundation

/// What the widgets show. The app writes this file; the sandboxed widget extension only reads it.
public struct WidgetSnapshot: Codable, Equatable {
    public var updated: Date
    public var connected: Bool
    public var heartRate: Int?
    public var restingHeartRate: Int?
    public var steps: Int?
    public var stepGoal: Int?
    public var readinessScore: Int?
    public var readinessLabel: String?
    public var sleepMinutes: Int?
    public var deepMinutes: Int?
    public var remMinutes: Int?
    public var batteryPercent: Int?
    public var temperatureC: Int?
    public var weatherSymbol: String?
    public var weatherTitle: String?
    public var place: String?
    public var nextEventTitle: String?
    public var nextEventStart: Date?
    public var lastWorkout: String?
    public var heartRateTrend: [Int]            // recent readings, oldest first, for a sparkline
    public var fitness: FitnessDay?             // today's three hexagons

    public init(updated: Date = Date(), connected: Bool = false, heartRate: Int? = nil, restingHeartRate: Int? = nil, steps: Int? = nil,
                stepGoal: Int? = nil, readinessScore: Int? = nil, readinessLabel: String? = nil, sleepMinutes: Int? = nil,
                deepMinutes: Int? = nil, remMinutes: Int? = nil, batteryPercent: Int? = nil, temperatureC: Int? = nil,
                weatherSymbol: String? = nil, weatherTitle: String? = nil, place: String? = nil, nextEventTitle: String? = nil,
                nextEventStart: Date? = nil, lastWorkout: String? = nil, heartRateTrend: [Int] = [], fitness: FitnessDay? = nil) {
        self.fitness = fitness
        self.updated = updated; self.connected = connected; self.heartRate = heartRate; self.restingHeartRate = restingHeartRate
        self.steps = steps; self.stepGoal = stepGoal; self.readinessScore = readinessScore; self.readinessLabel = readinessLabel
        self.sleepMinutes = sleepMinutes; self.deepMinutes = deepMinutes; self.remMinutes = remMinutes; self.batteryPercent = batteryPercent
        self.temperatureC = temperatureC; self.weatherSymbol = weatherSymbol; self.weatherTitle = weatherTitle; self.place = place
        self.nextEventTitle = nextEventTitle; self.nextEventStart = nextEventStart; self.lastWorkout = lastWorkout; self.heartRateTrend = heartRateTrend
    }

    /// The real home directory, even inside an app sandbox (where `NSHomeDirectory()` is the container).
    public static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return URL(fileURLWithPath: String(cString: dir)) }
        return URL(fileURLWithPath: NSHomeDirectory())
    }
    public static var fileURL: URL { realHome.appendingPathComponent("Library/Application Support/JICompanion/widget.json") }

    public static func load() -> WidgetSnapshot? {
        guard let d = try? Data(contentsOf: fileURL) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(WidgetSnapshot.self, from: d)
    }

    public func write() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: Self.fileURL, options: .atomic)
    }

    /// Placeholder shown in the widget gallery.
    public static let sample = WidgetSnapshot(connected: true, heartRate: 68, restingHeartRate: 54, steps: 6240, stepGoal: 10000, readinessScore: 82,
        readinessLabel: "Primed", sleepMinutes: 440, deepMinutes: 75, remMinutes: 95, batteryPercent: 78, temperatureC: 12,
        weatherSymbol: "cloud.sun.fill", weatherTitle: "Partly cloudy", place: "Home", nextEventTitle: "Team stand-up",
        nextEventStart: Date().addingTimeInterval(3600), lastWorkout: "Run 8.2 km",
        heartRateTrend: [62, 64, 70, 88, 96, 84, 72, 66, 63, 68, 74, 70, 68],
        fitness: FitnessDay(day: Date(), steps: 7420, activeMinutes: 24, calories: 310))
}
