import Foundation

/// A simple, transparent readiness score (0–100). This is this app's own formula, not Garmin's
/// "Training Readiness" or "Body Battery". Missing inputs are skipped and the weights renormalised.
///
/// | component          | weight | scoring                                                        |
/// |--------------------|-------:|----------------------------------------------------------------|
/// | sleep duration     |   35 % | asleep / 8 h, capped at 100                                    |
/// | restorative sleep  |   20 % | (deep + REM) share of sleep / 40 %, capped at 100              |
/// | sleep efficiency   |   10 % | asleep / (asleep + awake): 75 % → 0, 95 % → 100                |
/// | resting heart rate |   25 % | vs your 14-night baseline: ≤ −2 bpm → 100, +10 bpm → 0        |
/// | stress             |   10 % | 100 − average stress over the last 24 h                        |
public struct Readiness: Equatable {
    public struct Input: Equatable {
        public var asleepMinutes: Int?, deepMinutes: Int?, remMinutes: Int?, awakeMinutes: Int?
        public var restingHR: Int?, baselineRestingHR: Int?, averageStress: Int?
        public init(asleepMinutes: Int? = nil, deepMinutes: Int? = nil, remMinutes: Int? = nil, awakeMinutes: Int? = nil,
                    restingHR: Int? = nil, baselineRestingHR: Int? = nil, averageStress: Int? = nil) {
            self.asleepMinutes = asleepMinutes; self.deepMinutes = deepMinutes; self.remMinutes = remMinutes
            self.awakeMinutes = awakeMinutes; self.restingHR = restingHR; self.baselineRestingHR = baselineRestingHR
            self.averageStress = averageStress
        }
    }
    public struct Component: Equatable { public var name: String; public var score: Int; public var weight: Double; public var detail: String }

    public var score: Int
    public var label: String
    public var components: [Component]

    private static func clamp(_ v: Double) -> Double { min(100, max(0, v)) }

    public static func compute(_ i: Input) -> Readiness? {
        var parts: [Component] = []
        if let asleep = i.asleepMinutes, asleep > 0 {
            parts.append(.init(name: "Sleep duration", score: Int(clamp(Double(asleep) / 480 * 100).rounded()), weight: 0.35,
                               detail: String(format: "%d h %02d min", asleep / 60, asleep % 60)))
            if let deep = i.deepMinutes, let rem = i.remMinutes {
                let share = Double(deep + rem) / Double(asleep)
                parts.append(.init(name: "Restorative sleep", score: Int(clamp(share / 0.40 * 100).rounded()), weight: 0.20,
                                   detail: "\(Int((share * 100).rounded())) % deep + REM"))
            }
            if let awake = i.awakeMinutes {
                let eff = Double(asleep) / Double(asleep + awake)
                parts.append(.init(name: "Sleep efficiency", score: Int(clamp((eff - 0.75) / 0.20 * 100).rounded()), weight: 0.10,
                                   detail: "\(Int((eff * 100).rounded())) % of time in bed asleep"))
            }
        }
        if let rhr = i.restingHR, let base = i.baselineRestingHR {
            let delta = Double(rhr - base)
            parts.append(.init(name: "Resting heart rate", score: Int(clamp(85 - 9 * delta).rounded()), weight: 0.25,
                               detail: "\(rhr) bpm (baseline \(base), \(rhr >= base ? "+" : "")\(rhr - base))"))
        }
        if let stress = i.averageStress {
            parts.append(.init(name: "Stress", score: Int(clamp(Double(100 - stress)).rounded()), weight: 0.10, detail: "average \(stress) / 100"))
        }
        guard !parts.isEmpty else { return nil }
        let total = parts.reduce(0) { $0 + $1.weight }
        let score = Int((parts.reduce(0.0) { $0 + Double($1.score) * $1.weight } / total).rounded())
        let label: String
        switch score {
        case 80...: label = "Primed"
        case 60..<80: label = "Good"
        case 40..<60: label = "Fair"
        default: label = "Take it easy"
        }
        return Readiness(score: score, label: label, components: parts)
    }
}
