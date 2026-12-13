import Foundation

/// Decides whether the wearer is near the Mac, from the Bluetooth link to the watch.
///
/// Pure logic (no Bluetooth, no clock of its own) so it can be unit-tested. Feed it a sample every few seconds.
/// - It only reports `.away` after the watch has been seen near during this arming period, so starting the app
///   while the watch is in a drawer never locks the Mac.
/// - After it reports `.away` it disarms until the watch is near again, so it cannot lock you out in a loop.
public struct PresenceEngine {
    public struct Config: Equatable {
        /// How long the watch must be gone (or weak) before counting as away.
        public var awayAfter: TimeInterval = 60
        /// Signal strength (dBm) at or below which the watch counts as far away; nil = only a lost connection counts.
        public var weakSignal: Int? = nil
        /// How long the watch must be back before counting as returned (avoids flapping).
        public var returnAfter: TimeInterval = 3
        public init(awayAfter: TimeInterval = 60, weakSignal: Int? = nil, returnAfter: TimeInterval = 3) {
            self.awayAfter = awayAfter; self.weakSignal = weakSignal; self.returnAfter = returnAfter
        }
    }

    public enum Event: Equatable { case becameAway, returned }

    public private(set) var isNear = true
    public private(set) var armed = false
    public var config: Config

    private var farSince: Date?
    private var nearSince: Date?
    private var smoothed: Double?

    public init(config: Config = Config()) { self.config = config }

    /// Smoothed signal strength, for display.
    public var smoothedRSSI: Int? { smoothed.map { Int($0.rounded()) } }

    /// Forget the signal history (after the Mac wakes or the link was rebuilt).
    public mutating func reset() { smoothed = nil; farSince = nil; nearSince = nil }

    /// `connected`: the watch link is up. `rssi`: latest signal reading while connected, if any.
    public mutating func update(connected: Bool, rssi: Int?, now: Date) -> Event? {
        if let r = rssi, connected { smoothed = smoothed.map { $0 * 0.7 + Double(r) * 0.3 } ?? Double(r) } else if !connected { smoothed = nil }

        let weak: Bool
        if let limit = config.weakSignal, let s = smoothed { weak = s <= Double(limit) } else { weak = false }
        // Hysteresis: once weak, the signal must recover by 6 dB before counting as near again.
        let recovered: Bool
        if let limit = config.weakSignal, let s = smoothed { recovered = s > Double(limit) + 6 } else { recovered = true }
        let nearNow = connected && (isNear ? !weak : recovered)

        if nearNow {
            farSince = nil
            if nearSince == nil { nearSince = now }
            if !isNear, now.timeIntervalSince(nearSince!) >= config.returnAfter {
                isNear = true; armed = true; return .returned
            }
            if isNear { armed = true }
            return nil
        } else {
            nearSince = nil
            if farSince == nil { farSince = now }
            if isNear, armed, now.timeIntervalSince(farSince!) >= config.awayAfter {
                isNear = false; armed = false; return .becameAway
            }
            return nil
        }
    }
}

/// Notices long stretches at the Mac without moving.
public struct SittingTracker {
    public var limit: TimeInterval
    /// Idle longer than this ends a stretch of sitting (you left the desk).
    public var breakAfterIdle: TimeInterval = 5 * 60
    /// Steps gained during a stretch that count as having moved.
    public var movedSteps = 120

    private var stretchStart: Date?
    private var stepsAtStart: Int?
    private var lastNudge = Date.distantPast

    public init(limit: TimeInterval = 50 * 60) { self.limit = limit }

    /// Returns true when it is time to suggest standing up.
    public mutating func update(idle: TimeInterval, steps: Int?, now: Date) -> Bool {
        if idle >= breakAfterIdle { stretchStart = nil; stepsAtStart = nil; return false }
        if stretchStart == nil { stretchStart = now; stepsAtStart = steps }
        if let s = steps, let s0 = stepsAtStart {
            if s < s0 { stepsAtStart = s }                                   // daily reset
            else if s - s0 >= movedSteps { stretchStart = now; stepsAtStart = s; return false }
        }
        guard let start = stretchStart, now.timeIntervalSince(start) >= limit, now.timeIntervalSince(lastNudge) >= limit else { return false }
        lastNudge = now
        return true
    }
}

/// Keeps a "send this once" memory for things such as meetings and battery warnings.
public struct OnceFilter {
    private var seen: Set<String> = []
    public init() {}
    public mutating func firstTime(_ key: String) -> Bool { seen.insert(key).inserted }
    public mutating func forget(_ key: String) { seen.remove(key) }
}

/// A warning that fires when a value falls to a limit and re-arms only after it recovers.
public struct LowLevelWarning {
    public var limit: Int, rearmAt: Int
    private var warned = false
    public init(limit: Int, rearmAt: Int) { self.limit = limit; self.rearmAt = rearmAt }
    public mutating func update(_ level: Int?, charging: Bool = false) -> Bool {
        guard let l = level else { return false }
        if charging || l >= rearmAt { warned = false; return false }
        if l <= limit, !warned { warned = true; return true }
        return false
    }
}

/// The text of the good-morning summary.
public enum MorningBrief {
    public struct Input {
        public var readinessScore: Int?, readinessLabel: String?
        public var sleepMinutes: Int?, deepMinutes: Int?, remMinutes: Int?
        public var restingHR: Int?
        public var temperatureC: Int?, weather: String?
        public var nextEventTitle: String?, nextEventStart: Date?
        public var batteryPercent: Int?
        public init(readinessScore: Int? = nil, readinessLabel: String? = nil, sleepMinutes: Int? = nil, deepMinutes: Int? = nil,
                    remMinutes: Int? = nil, restingHR: Int? = nil, temperatureC: Int? = nil, weather: String? = nil,
                    nextEventTitle: String? = nil, nextEventStart: Date? = nil, batteryPercent: Int? = nil) {
            self.readinessScore = readinessScore; self.readinessLabel = readinessLabel; self.sleepMinutes = sleepMinutes
            self.deepMinutes = deepMinutes; self.remMinutes = remMinutes; self.restingHR = restingHR
            self.temperatureC = temperatureC; self.weather = weather; self.nextEventTitle = nextEventTitle
            self.nextEventStart = nextEventStart; self.batteryPercent = batteryPercent
        }
    }

    public static func duration(_ minutes: Int) -> String { "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) min" }

    /// Lines for the Mac notification / panel.
    public static func lines(_ i: Input, timeFormat: (Date) -> String) -> [String] {
        var out: [String] = []
        if let m = i.sleepMinutes {
            var s = "Slept \(duration(m))"
            if let d = i.deepMinutes, let r = i.remMinutes { s += " (deep \(duration(d)), REM \(duration(r)))" }
            out.append(s)
        }
        if let r = i.readinessScore { out.append("Readiness \(r)" + (i.readinessLabel.map { " – \($0)" } ?? "")) }
        if let r = i.restingHR { out.append("Resting heart rate \(r) bpm") }
        if let t = i.temperatureC { out.append("Weather \(t)°" + (i.weather.map { ", \($0)" } ?? "")) }
        if let e = i.nextEventTitle, let s = i.nextEventStart { out.append("Next: \(e) at \(timeFormat(s))") }
        if let b = i.batteryPercent, b <= 25 { out.append("Watch battery \(b)% – charge it today") }
        return out
    }

    /// Short text that fits the watch screen.
    public static func watchText(_ i: Input, timeFormat: (Date) -> String) -> String {
        var parts: [String] = []
        if let m = i.sleepMinutes { parts.append("Sleep \(m / 60)h\(String(format: "%02d", m % 60))") }
        if let r = i.readinessScore { parts.append("Ready \(r)") }
        if let t = i.temperatureC { parts.append("\(t)°") }
        var s = parts.joined(separator: " · ")
        if let e = i.nextEventTitle, let st = i.nextEventStart { s += (s.isEmpty ? "" : "\n") + "\(timeFormat(st)) \(e)" }
        return s
    }

    /// True when a brief is due: it is morning, nothing was shown yet today, and the person is at the Mac.
    public static func isDue(now: Date, lastShown: Date?, calendar: Calendar = .current, earliestHour: Int = 4, latestHour: Int = 12) -> Bool {
        let h = calendar.component(.hour, from: now)
        guard h >= earliestHour, h < latestHour else { return false }
        if let l = lastShown, calendar.isDate(l, inSameDayAs: now) { return false }
        return true
    }
}
