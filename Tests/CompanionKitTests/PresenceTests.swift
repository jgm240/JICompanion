import XCTest
@testable import CompanionKit

final class PresenceTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testNeverAwayBeforeSeenNear() {
        var p = PresenceEngine(config: .init(awayAfter: 30))
        // Watch never connected since launch: must not report away.
        for s in stride(from: 0.0, through: 300, by: 3) { XCTAssertNil(p.update(connected: false, rssi: nil, now: at(s))) }
    }

    func testAwayAfterDelayThenReturn() {
        var p = PresenceEngine(config: .init(awayAfter: 30, returnAfter: 3))
        XCTAssertNil(p.update(connected: true, rssi: -50, now: at(0)))
        XCTAssertNil(p.update(connected: false, rssi: nil, now: at(3)))
        XCTAssertNil(p.update(connected: false, rssi: nil, now: at(20)))
        XCTAssertEqual(p.update(connected: false, rssi: nil, now: at(34)), .becameAway)
        XCTAssertNil(p.update(connected: false, rssi: nil, now: at(60)), "fires once")
        XCTAssertNil(p.update(connected: true, rssi: -50, now: at(61)))
        XCTAssertEqual(p.update(connected: true, rssi: -50, now: at(65)), .returned)
    }

    func testShortDropoutIsIgnored() {
        var p = PresenceEngine(config: .init(awayAfter: 30))
        _ = p.update(connected: true, rssi: -50, now: at(0))
        _ = p.update(connected: false, rssi: nil, now: at(3))
        XCTAssertNil(p.update(connected: true, rssi: -55, now: at(15)))
        XCTAssertNil(p.update(connected: false, rssi: nil, now: at(18)))
        XCTAssertNil(p.update(connected: false, rssi: nil, now: at(40)), "the 30 s window restarted at the second drop")
    }

    func testDoesNotRelockWithoutComingBack() {
        var p = PresenceEngine(config: .init(awayAfter: 10))
        _ = p.update(connected: true, rssi: -50, now: at(0))
        XCTAssertEqual(p.update(connected: false, rssi: nil, now: at(2)), nil)
        XCTAssertEqual(p.update(connected: false, rssi: nil, now: at(13)), .becameAway)
        // Unlocked again at the desk but the watch stays away (e.g. on the charger): no second event.
        for s in stride(from: 14.0, to: 1000, by: 3) { XCTAssertNil(p.update(connected: false, rssi: nil, now: at(s))) }
    }

    func testWeakSignalCountsAsAway() {
        var p = PresenceEngine(config: .init(awayAfter: 10, weakSignal: -85))
        for s in stride(from: 0.0, to: 20, by: 3) { XCTAssertNil(p.update(connected: true, rssi: -60, now: at(s))) }
        var event: PresenceEngine.Event?
        for s in stride(from: 21.0, to: 60, by: 3) { if let e = p.update(connected: true, rssi: -92, now: at(s)) { event = e } }
        XCTAssertEqual(event, .becameAway)
        // A reading just above the limit is not enough to come back (6 dB hysteresis) …
        var back: PresenceEngine.Event?
        for s in stride(from: 61.0, to: 90, by: 3) { if let e = p.update(connected: true, rssi: -83, now: at(s)) { back = e } }
        XCTAssertNil(back)
        // … a clearly strong one is.
        for s in stride(from: 91.0, to: 140, by: 3) { if let e = p.update(connected: true, rssi: -55, now: at(s)) { back = e } }
        XCTAssertEqual(back, .returned)
    }

    func testSittingNudgeAndMovement() {
        var s = SittingTracker(limit: 50 * 60)
        var fired = 0
        for m in 0..<120 { if s.update(idle: 1, steps: 100, now: at(Double(m) * 60)) { fired += 1 } }
        XCTAssertEqual(fired, 2, "nudges at 50 and 100 minutes")

        var walker = SittingTracker(limit: 50 * 60)
        var steps = 0, walked = 0
        for m in 0..<120 { steps += 5 * (m % 30 == 29 ? 40 : 1); if walker.update(idle: 1, steps: steps, now: at(Double(m) * 60)) { walked += 1 } }
        XCTAssertEqual(walked, 0, "walking resets the stretch")

        var away = SittingTracker(limit: 50 * 60)
        var n = 0
        for m in 0..<200 { if away.update(idle: m % 40 > 30 ? 900 : 1, steps: nil, now: at(Double(m) * 60)) { n += 1 } }
        XCTAssertEqual(n, 0, "regular breaks reset the stretch")
    }

    func testOnceAndLowLevel() {
        var o = OnceFilter()
        XCTAssertTrue(o.firstTime("a")); XCTAssertFalse(o.firstTime("a")); XCTAssertTrue(o.firstTime("b"))
        var w = LowLevelWarning(limit: 15, rearmAt: 30)
        XCTAssertFalse(w.update(40)); XCTAssertTrue(w.update(15)); XCTAssertFalse(w.update(12))
        XCTAssertFalse(w.update(25)); XCTAssertFalse(w.update(14), "not re-armed yet")
        XCTAssertFalse(w.update(35)); XCTAssertTrue(w.update(10))
        XCTAssertFalse(w.update(nil)); XCTAssertFalse(w.update(5, charging: true))
    }

    func testMorningBrief() {
        let cal = Calendar(identifier: .gregorian)
        let morning = DateComponents(calendar: cal, year: 2026, month: 3, day: 4, hour: 8).date!
        XCTAssertTrue(MorningBrief.isDue(now: morning, lastShown: nil, calendar: cal))
        XCTAssertFalse(MorningBrief.isDue(now: morning, lastShown: morning.addingTimeInterval(-600), calendar: cal))
        XCTAssertTrue(MorningBrief.isDue(now: morning, lastShown: morning.addingTimeInterval(-86400), calendar: cal))
        XCTAssertFalse(MorningBrief.isDue(now: DateComponents(calendar: cal, year: 2026, month: 3, day: 4, hour: 15).date!, lastShown: nil, calendar: cal))
        XCTAssertFalse(MorningBrief.isDue(now: DateComponents(calendar: cal, year: 2026, month: 3, day: 4, hour: 2).date!, lastShown: nil, calendar: cal))

        let i = MorningBrief.Input(readinessScore: 82, readinessLabel: "Ready", sleepMinutes: 450, deepMinutes: 70, remMinutes: 95, restingHR: 52,
                                   temperatureC: 14, weather: "Cloudy", nextEventTitle: "Standup", nextEventStart: morning, batteryPercent: 20)
        let fmt: (Date) -> String = { _ in "09:30" }
        let lines = MorningBrief.lines(i, timeFormat: fmt)
        XCTAssertEqual(lines.first, "Slept 7 h 30 min (deep 1 h 10 min, REM 1 h 35 min)")
        XCTAssertTrue(lines.contains("Next: Standup at 09:30"))
        XCTAssertTrue(lines.last!.contains("charge"))
        XCTAssertEqual(MorningBrief.watchText(i, timeFormat: fmt), "Sleep 7h30 · Ready 82 · 14°\n09:30 Standup")
        XCTAssertEqual(MorningBrief.lines(.init(), timeFormat: fmt), [])
    }
}

final class FilePreviewTests: XCTestCase {
    func testGPXPreview() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Samples/test-loop.gpx")
        let p = try XCTUnwrap(FilePreview.make(data: Data(contentsOf: url), fileExtension: "gpx"))
        XCTAssertEqual(p.kind, "Route")
        XCTAssertGreaterThan(p.route.count, 10)
        XCTAssertTrue(p.lines.first?.contains("km") ?? false)
    }

    func testCourseAndWorkoutFIT() throws {
        let pts = (0..<60).map { GPXPoint(lat: 48.2 + Double($0) * 0.0005, lon: 16.37 + sin(Double($0) / 8) * 0.001, ele: 180) }
        let course = try XCTUnwrap(CourseBuilder.fit(track: pts, name: "Loop"))
        let pc = try XCTUnwrap(FilePreview.make(data: Data(course), fileExtension: "fit"))
        XCTAssertEqual(pc.kind, "Course"); XCTAssertEqual(pc.title, "Loop"); XCTAssertGreaterThan(pc.route.count, 10)
        XCTAssertEqual(pc.route.first!.lat, 48.2, accuracy: 0.001)

        let plan = WorkoutPlan(name: "Intervals", sport: 1, warmup: .time(seconds: 600), repeats: 4,
                               work: WorkoutStep(name: "Work", intensity: .interval, duration: .time(seconds: 180), target: .none),
                               rest: WorkoutStep(name: "Rest", intensity: .recovery, duration: .time(seconds: 120)), cooldown: nil)
        let pw = try XCTUnwrap(FilePreview.make(data: Data(try XCTUnwrap(WorkoutBuilder.fit(plan))), fileExtension: "fit"))
        XCTAssertEqual(pw.kind, "Workout"); XCTAssertEqual(pw.title, "Intervals")
        XCTAssertNil(FilePreview.make(data: Data([1, 2, 3]), fileExtension: "fit"))
    }
}

final class CommandInboxTests: XCTestCase {
    func testPostAndDrain() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(CommandInbox.post("sync-time", in: dir))
        XCTAssertTrue(CommandInbox.post("find-watch", in: dir))
        XCTAssertFalse(CommandInbox.post("rm -rf /", in: dir), "unknown commands are refused")
        try Data("evil".utf8).write(to: dir.appendingPathComponent("0-x.cmd"))
        let got = CommandInbox.drain(in: dir)
        XCTAssertEqual(Set(got), ["sync-time", "find-watch"])
        XCTAssertEqual(got.count, 2)
    }

    func testOrderAndStale() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("sync-time".utf8).write(to: dir.appendingPathComponent("1-sync-time.cmd"))
        try Data("find-watch".utf8).write(to: dir.appendingPathComponent("2-find-watch.cmd"))
        try Data("garbage".utf8).write(to: dir.appendingPathComponent("3-garbage.cmd"))
        XCTAssertEqual(CommandInbox.drain(in: dir), ["sync-time", "find-watch"])
        XCTAssertEqual(CommandInbox.drain(in: dir), [], "files are removed once read")
        try Data("sync-now".utf8).write(to: dir.appendingPathComponent("4-sync-now.cmd"))
        XCTAssertEqual(CommandInbox.drain(in: dir, now: Date().addingTimeInterval(120)), [], "stale commands are dropped")
    }
}
