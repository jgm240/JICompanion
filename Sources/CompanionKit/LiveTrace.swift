import Foundation

/// The most recent live heart-rate readings, for the scrolling chart.
public struct LiveTrace {
    public private(set) var samples: [HeartRateSample] = []
    /// How much history is kept, and so the longest window that can be shown.
    public static let capacity: TimeInterval = 600

    public init() {}

    public mutating func add(_ sample: HeartRateSample) {
        samples.append(sample)
        let cutoff = sample.date.addingTimeInterval(-Self.capacity)
        if let keep = samples.firstIndex(where: { $0.date >= cutoff }), keep > 0 { samples.removeFirst(keep) }
    }

    /// Readings from the last `seconds` before `now`.
    public func window(_ seconds: TimeInterval, now: Date) -> [HeartRateSample] {
        let cutoff = now.addingTimeInterval(-seconds)
        return samples.filter { $0.date >= cutoff && $0.date <= now }
    }

    /// The window split wherever readings stopped for more than `maxGap` seconds, so a chart does not draw
    /// a straight line across time when nothing was measured.
    public func segments(_ seconds: TimeInterval, now: Date, maxGap: TimeInterval = 5) -> [[HeartRateSample]] {
        var out: [[HeartRateSample]] = []
        for s in window(seconds, now: now) {
            if let last = out.last?.last, s.date.timeIntervalSince(last.date) <= maxGap { out[out.count - 1].append(s) }
            else { out.append([s]) }
        }
        return out
    }
}
