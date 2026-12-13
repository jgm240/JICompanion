import SwiftUI
import CompanionKit

/// Heart rate over the last N seconds, scrolling continuously as readings arrive from the watch.
///
/// Readings come about once a second. The view runs `delay` seconds behind them, so each new one is already in place
/// when it slides in from the right edge, instead of the line jumping forward every second.
struct LiveHeartChart: View {
    @EnvironmentObject var link: GarminLink
    @AppStorage("liveChartSeconds") private var seconds = 60
    @State private var axis = EasedRange()

    private static let delay: TimeInterval = 1.5
    private static let maxGap: TimeInterval = 8

    private var connected: Bool { link.state == .ready || link.state == .live }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Text("Live").font(.headline)
                Spacer()
                Picker("Window", selection: $seconds) {
                    ForEach([30, 60, 120, 300], id: \.self) { Text($0 < 60 ? "\($0) s" : "\($0 / 60) min").tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Stepper("\(seconds) s", value: $seconds, in: 10...Int(LiveTrace.capacity), step: 10).monospacedDigit().fixedSize()
            }
            stats
            // Redrawn 30 times a second; paused while there is nothing to show.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: link.liveTrace.samples.isEmpty)) { context in
                Canvas { canvas, size in draw(canvas, size: size, now: context.date) }
            }
            .frame(height: 220)
            .overlay {
                if link.liveTrace.window(TimeInterval(seconds), now: Date()).isEmpty {
                    Text(connected ? "Waiting for a heartbeat. Wear the watch snugly." : "Connect your watch on the Device tab.")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Live heart rate over the last \(seconds) seconds")
        }
    }

    private var stats: some View {
        let values = link.liveTrace.window(TimeInterval(seconds), now: Date()).map(\.bpm)
        return HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(connected ? (link.liveHeartRate.map { "\($0)" } ?? "–") : "–")
                .font(.system(size: 40, weight: .semibold, design: .rounded)).foregroundStyle(.red).monospacedDigit()
                .contentTransition(.numericText()).animation(.default, value: link.liveHeartRate)
            Text("bpm").foregroundStyle(.secondary)
            Spacer()
            Stat("Min", values.min().map { "\($0)" } ?? "–")
            Stat("Avg", values.isEmpty ? "–" : "\(values.reduce(0, +) / values.count)")
            Stat("Max", values.max().map { "\($0)" } ?? "–")
        }
    }

    private func draw(_ canvas: GraphicsContext, size: CGSize, now: Date) {
        let end = now.addingTimeInterval(-Self.delay), span = TimeInterval(seconds)
        let plot = CGRect(x: 0, y: 4, width: max(size.width - 36, 1), height: max(size.height - 26, 1))
        // A little more than the window on both sides, so the line runs off both edges; the clip trims it.
        let segments = link.liveTrace.segments(span + Self.maxGap + Self.delay, now: now, maxGap: Self.maxGap)

        // The vertical range follows the data, gliding rather than jumping when it changes.
        let values = segments.joined().map(\.bpm)
        let targetLow = Double(max(((values.min() ?? 70) - 8) / 10 * 10, 30))
        let targetHigh = max(Double(((values.max() ?? 90) + 17) / 10 * 10), targetLow + 40)
        let (low, high) = axis.step(toward: targetLow, targetHigh, at: now)

        func x(_ date: Date) -> CGFloat { plot.maxX - plot.width * CGFloat(end.timeIntervalSince(date) / span) }
        func y(_ bpm: Double) -> CGFloat { plot.maxY - plot.height * CGFloat((bpm - low) / (high - low)) }
        let grid = Color.secondary.opacity(0.22)

        for value in stride(from: (low / 10).rounded(.up) * 10, through: high, by: 10) {
            canvas.stroke(Path { $0.move(to: CGPoint(x: plot.minX, y: y(value))); $0.addLine(to: CGPoint(x: plot.maxX, y: y(value))) }, with: .color(grid), lineWidth: 1)
            canvas.draw(Text("\(Int(value))").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: plot.maxX + 8, y: y(value)), anchor: .leading)
        }
        for k in 0...6 {
            let px = plot.minX + plot.width * CGFloat(k) / 6, ago = seconds * (6 - k) / 6
            canvas.stroke(Path { $0.move(to: CGPoint(x: px, y: plot.minY)); $0.addLine(to: CGPoint(x: px, y: plot.maxY)) }, with: .color(grid),
                          style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            canvas.draw(Text(k == 6 ? "now" : "-\(ago) s").font(.caption2).foregroundStyle(.secondary),
                        at: CGPoint(x: px, y: plot.maxY + 12), anchor: k == 0 ? .leading : k == 6 ? .trailing : .center)
        }

        var clipped = canvas
        clipped.clip(to: Path(plot))
        for segment in segments {
            let points = segment.map { CGPoint(x: x($0.date), y: y(Double($0.bpm))) }
            guard let first = points.first else { continue }
            if points.count == 1 {
                clipped.fill(Path(ellipseIn: CGRect(x: first.x - 2, y: first.y - 2, width: 4, height: 4)), with: .color(.red))
                continue
            }
            var line = Path()
            line.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {     // flat tangents: smooth, and never overshoots a reading
                let third = (b.x - a.x) / 3
                line.addCurve(to: b, control1: CGPoint(x: a.x + third, y: a.y), control2: CGPoint(x: b.x - third, y: b.y))
            }
            clipped.stroke(line, with: .color(.red), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Moves the axis limits a fraction of the way to their targets on every frame.
private final class EasedRange {
    private var low: Double?, high = 0.0, last = Date.distantPast

    func step(toward targetLow: Double, _ targetHigh: Double, at now: Date) -> (Double, Double) {
        let k = 1 - exp(-min(max(now.timeIntervalSince(last), 0), 1) * 6)
        last = now
        if let current = low { low = current + (targetLow - current) * k; high += (targetHigh - high) * k }
        else { low = targetLow; high = targetHigh }
        return (low!, high)
    }
}
