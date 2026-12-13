import XCTest
@testable import CompanionKit

final class HexagonTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private var noon: Date { DateComponents(calendar: cal, year: 2026, month: 3, day: 4, hour: 12).date! }

    func testTraceLengthFollowsFraction() {
        let c = CGPoint(x: 0, y: 0)
        XCTAssertEqual(HexagonGeometry.trace(center: c, radius: 10, fraction: 0), [])
        XCTAssertEqual(HexagonGeometry.trace(center: c, radius: 10, fraction: 1).count, 7)
        XCTAssertEqual(HexagonGeometry.trace(center: c, radius: 10, fraction: 2.5).count, 7, "clamped to one lap")
        let half = HexagonGeometry.trace(center: c, radius: 10, fraction: 0.5)
        XCTAssertEqual(half.last!.x, 0, accuracy: 1e-9); XCTAssertEqual(half.last!.y, 10, accuracy: 1e-9)   // bottom corner
        let partial = HexagonGeometry.trace(center: c, radius: 10, fraction: 1.0 / 12)
        XCTAssertEqual(partial.count, 2); XCTAssertEqual(partial[0].y, -10, accuracy: 1e-9); XCTAssertGreaterThan(partial[1].x, 0)
    }

    func testDailyTotalsSumActivityTypes() {
        let m: [String: [ValueSample]] = [
            "steps.t1": [.init(date: noon, value: 300), .init(date: noon.addingTimeInterval(60), value: 500)],
            "steps.t6": [.init(date: noon, value: 4000)],
            "steps.t2": [.init(date: noon, value: 999)],                      // cycling strokes are not steps
            "calories.t6": [.init(date: noon, value: 80)], "calories.t8": [.init(date: noon, value: 20)],
            "moderateMinutes.t6": [.init(date: noon, value: 10)], "vigorousMinutes.t1": [.init(date: noon, value: 6)],
            "steps.t0": [.init(date: noon.addingTimeInterval(-86_400), value: 77)],
        ]
        let d = DailyTotals.fitnessDay(noon, metrics: m, stepGoal: 9000, minuteGoal: 30, calorieGoal: 400, calendar: cal)
        XCTAssertEqual(d.steps, 4500); XCTAssertEqual(d.calories, 100); XCTAssertEqual(d.activeMinutes, 22)
        XCTAssertEqual(d.progress[0], 0.5, accuracy: 1e-9); XCTAssertEqual(d.completed, 0)
        XCTAssertEqual(DailyTotals.fitnessDay(noon, metrics: m, stepGoal: 9000, minuteGoal: 20, calorieGoal: 400, liveSteps: 9500, calendar: cal).completed, 2)
    }

    func testOlderDataWithoutActivityTypes() {
        let m: [String: [ValueSample]] = ["calories": [.init(date: noon, value: 55), .init(date: noon.addingTimeInterval(9), value: 70)]]
        XCTAssertEqual(DailyTotals.total("calories", in: m, day: noon, calendar: cal), 70)
        XCTAssertEqual(DailyTotals.total("calories", in: [:], day: noon, calendar: cal), 0)
    }
}

final class LiveTraceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample(_ s: Double, _ bpm: Int = 70) -> HeartRateSample { .init(date: t0.addingTimeInterval(s), bpm: bpm) }

    func testWindowAndCapacity() {
        var t = LiveTrace()
        for s in 0..<900 { t.add(sample(Double(s))) }
        XCTAssertEqual(t.samples.first?.date, t0.addingTimeInterval(899 - LiveTrace.capacity), "old readings are dropped")
        XCTAssertEqual(t.window(30, now: t0.addingTimeInterval(899)).count, 31)
        XCTAssertEqual(t.window(30, now: t0.addingTimeInterval(1000)).count, 0, "nothing recent")
    }

    func testGapsSplitTheLine() {
        var t = LiveTrace()
        for s in [0.0, 1, 2, 12, 13, 30] { t.add(sample(s)) }
        XCTAssertEqual(t.segments(60, now: t0.addingTimeInterval(31)).map(\.count), [3, 2, 1])
        XCTAssertEqual(LiveTrace().segments(60, now: t0), [])
    }
}
