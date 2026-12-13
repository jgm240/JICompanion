import SwiftUI

public enum HexagonStyle {
    /// Outermost first: steps, active minutes, calories.
    public static let colors: [Color] = [Color(red: 0.98, green: 0.66, blue: 0.10), Color(red: 0.05, green: 0.68, blue: 0.62), Color(red: 0.55, green: 0.42, blue: 0.93)]
    public static let symbols = ["figure.walk", "timer", "flame.fill"]
    public static let names = ["Steps", "Active minutes", "Calories"]
}

struct HexagonTrace: Shape {
    var fraction: Double
    var inset: CGFloat
    var animatableData: Double { get { fraction } set { fraction = newValue } }

    func path(in rect: CGRect) -> Path {
        let points = HexagonGeometry.trace(center: CGPoint(x: rect.midX, y: rect.midY), radius: max(min(rect.width, rect.height) / 2 - inset, 1), fraction: fraction)
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: first)
        points.dropFirst().forEach { p.addLine(to: $0) }
        if fraction >= 1 { p.closeSubpath() }
        return p
    }
}

/// Three nested hexagons that fill clockwise as the day's goals are reached.
public struct HexagonsView: View {
    public var day: FitnessDay
    public init(day: FitnessDay) { self.day = day }

    public var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let line = side * 0.095, step = line * 1.45
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let inset = line / 2 + CGFloat(i) * step
                    let value = day.progress[i], color = HexagonStyle.colors[i]
                    let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
                    HexagonTrace(fraction: 1, inset: inset).stroke(color.opacity(0.18), style: style)
                    HexagonTrace(fraction: value, inset: inset).stroke(color, style: style)
                    if value > 1 {      // a second, lighter lap once the goal is passed
                        HexagonTrace(fraction: value - 1, inset: inset).stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: line * 0.4, lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Steps \(day.steps) of \(day.stepGoal), active minutes \(day.activeMinutes) of \(day.minuteGoal), calories \(day.calories) of \(day.calorieGoal)")
    }
}

/// The three values next to the hexagons.
public struct HexagonLegend: View {
    public var day: FitnessDay
    public var compact: Bool
    public init(day: FitnessDay, compact: Bool = false) { self.day = day; self.compact = compact }

    public var body: some View {
        let values = [("\(day.steps)", "\(day.stepGoal)"), ("\(day.activeMinutes)", "\(day.minuteGoal) min"), ("\(day.calories)", "\(day.calorieGoal) kcal")]
        VStack(alignment: .leading, spacing: compact ? 2 : 6) {
            ForEach(0..<3, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    if !compact { Text(HexagonStyle.names[i]).font(.caption).foregroundStyle(.secondary) }
                    HStack(spacing: 4) {
                        Image(systemName: HexagonStyle.symbols[i]).font(.caption).foregroundStyle(HexagonStyle.colors[i]).frame(width: 14)
                        Text(values[i].0).font(.system(compact ? .caption : .body, design: .rounded).weight(.semibold)).monospacedDigit()
                        Text("/ \(values[i].1)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
