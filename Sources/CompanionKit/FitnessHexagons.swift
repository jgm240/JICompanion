import Foundation
import CoreGraphics

/// The three daily goals shown as nested hexagons: steps, active minutes and active calories.
public struct FitnessDay: Codable, Equatable, Identifiable {
    public var day: Date
    public var steps: Int, stepGoal: Int
    public var activeMinutes: Int, minuteGoal: Int
    public var calories: Int, calorieGoal: Int
    public var id: Date { day }

    public static let defaultStepGoal = 10_000, defaultMinuteGoal = 30, defaultCalorieGoal = 400

    public init(day: Date, steps: Int = 0, stepGoal: Int = FitnessDay.defaultStepGoal, activeMinutes: Int = 0,
                minuteGoal: Int = FitnessDay.defaultMinuteGoal, calories: Int = 0, calorieGoal: Int = FitnessDay.defaultCalorieGoal) {
        self.day = day; self.steps = steps; self.stepGoal = stepGoal; self.activeMinutes = activeMinutes
        self.minuteGoal = minuteGoal; self.calories = calories; self.calorieGoal = calorieGoal
    }

    /// Progress toward each goal, outermost first. 1 is the goal; more than 1 means it was passed.
    public var progress: [Double] {
        [(steps, stepGoal), (activeMinutes, minuteGoal), (calories, calorieGoal)].map { $0.1 > 0 ? Double($0.0) / Double($0.1) : 0 }
    }
    public var completed: Int { progress.filter { $0 >= 1 }.count }
}

/// Daily totals from the watch's monitoring records. The watch keeps a separate running counter for each activity type
/// (walking, running, resting …), so a day's total is the sum over types of each counter's highest value.
public enum DailyTotals {
    public static func total(_ name: String, types: Set<Int>? = nil, in metrics: [String: [ValueSample]], day: Date, calendar: Calendar = .current) -> Double {
        var sum = 0.0, typed = false
        for (key, samples) in metrics where key.hasPrefix(name + ".t") {
            guard let type = Int(key.dropFirst(name.count + 2)), types?.contains(type) ?? true else { continue }
            if let top = samples.lazy.filter({ calendar.isDate($0.date, inSameDayAs: day) }).map(\.value).max() { sum += top; typed = true }
        }
        if typed { return sum }
        // Data saved before activity types were recorded.
        return metrics[name]?.lazy.filter { calendar.isDate($0.date, inSameDayAs: day) }.map(\.value).max() ?? 0
    }

    /// Activity types whose `cycles` counter means steps: generic, running, walking.
    public static let stepTypes: Set<Int> = [0, 1, 6]

    public static func fitnessDay(_ day: Date, metrics: [String: [ValueSample]], stepGoal: Int, minuteGoal: Int, calorieGoal: Int,
                                  liveSteps: Int? = nil, calendar: Calendar = .current) -> FitnessDay {
        let steps = Int(total(Metric.steps, types: stepTypes, in: metrics, day: day, calendar: calendar))
        // Vigorous minutes count double, as in the WHO activity guideline (150 moderate or 75 vigorous minutes a week).
        let minutes = total(Metric.moderateMinutes, in: metrics, day: day, calendar: calendar)
            + 2 * total(Metric.vigorousMinutes, in: metrics, day: day, calendar: calendar)
        return FitnessDay(day: calendar.startOfDay(for: day), steps: max(steps, liveSteps ?? 0), stepGoal: stepGoal,
                          activeMinutes: Int(minutes), minuteGoal: minuteGoal,
                          calories: Int(total(Metric.calories, in: metrics, day: day, calendar: calendar)), calorieGoal: calorieGoal)
    }
}

public enum HexagonGeometry {
    /// Corners of a pointy-topped hexagon, clockwise from the top (y grows downward, as on screen).
    public static func corners(center c: CGPoint, radius r: CGFloat) -> [CGPoint] {
        (0..<6).map { k in
            let a = (CGFloat(k) * 60 - 90) * .pi / 180
            return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
        }
    }

    /// The part of the outline covered by `fraction` (0…1) of its length, starting at the top and going clockwise.
    public static func trace(center: CGPoint, radius: CGFloat, fraction: Double) -> [CGPoint] {
        let f = min(max(fraction, 0), 1)
        guard f > 0 else { return [] }
        let v = corners(center: center, radius: radius)
        let edges = f * 6
        let whole = Int(edges)
        var points = (0...min(whole, 6)).map { v[$0 % 6] }
        let part = CGFloat(edges - Double(whole))
        if whole < 6, part > 0 {
            let a = v[whole], b = v[(whole + 1) % 6]
            points.append(CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
        }
        return points
    }
}
