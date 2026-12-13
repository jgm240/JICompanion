import XCTest
@testable import CompanionKit

/// Minimal FIT file builder for tests (little-endian).
private enum Fit {
    static func def(_ local: UInt8, _ global: UInt16, _ fields: [(UInt8, UInt8, UInt8)]) -> [UInt8] {
        [0x40 | local, 0, 0, UInt8(global & 0xFF), UInt8(global >> 8), UInt8(fields.count)] + fields.flatMap { [$0.0, $0.1, $0.2] }
    }
    static func u32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
    static func u16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    static func file(_ body: [UInt8]) -> [UInt8] { [12, 0x20, 0, 0] + u32(UInt32(body.count)) + Array(".FIT".utf8) + body + [0, 0] }
    static func semi(_ deg: Double) -> UInt32 { UInt32(bitPattern: Int32(deg * 2_147_483_648.0 / 180.0)) }
}

final class ActivityTests: XCTestCase {
    func testActivityExtractionAndGPX() {
        let t0: UInt32 = 1_100_000_000
        var b: [UInt8] = []
        b += Fit.def(0, 20, [(253, 4, 0x86), (0, 4, 0x85), (1, 4, 0x85), (3, 1, 0x02), (6, 2, 0x84), (5, 4, 0x86), (2, 2, 0x84)])
        for i in 0..<3 {
            b += [0x00] + Fit.u32(t0 + UInt32(i * 10)) + Fit.u32(Fit.semi(47.2692 + Double(i) * 0.001)) + Fit.u32(Fit.semi(11.2 + Double(i) * 0.001))
                + [UInt8(120 + i)] + Fit.u16(2500) + Fit.u32(UInt32(i * 2500)) + Fit.u16(UInt16(2500 + i * 5))
        }
        b += Fit.def(1, 18, [(2, 4, 0x86), (5, 1, 0x00), (7, 4, 0x86), (8, 4, 0x86), (9, 4, 0x86), (11, 2, 0x84), (16, 1, 0x02), (17, 1, 0x02), (22, 2, 0x84), (253, 4, 0x86)])
        b += [0x01] + Fit.u32(t0) + [1] + Fit.u32(1_900_000) + Fit.u32(1_800_000) + Fit.u32(520_000) + Fit.u16(310) + [150, 178] + Fit.u16(42) + Fit.u32(t0 + 1900)
        let a = ActivityExtractor.extract(FitParser.parse(Fit.file(b)))!
        XCTAssertEqual(a.sport, 1); XCTAssertEqual(a.sportName, "Run")
        XCTAssertEqual(a.durationSeconds, 1800, accuracy: 0.01); XCTAssertEqual(a.distanceMeters, 5200, accuracy: 0.01)
        XCTAssertEqual(a.calories, 310); XCTAssertEqual(a.avgHeartRate, 150); XCTAssertEqual(a.maxHeartRate, 178); XCTAssertEqual(a.ascent, 42)
        XCTAssertEqual(a.points.count, 3); XCTAssertEqual(a.points[1].heartRate, 121)
        XCTAssertEqual(a.points[0].lat!, 47.2692, accuracy: 1e-6); XCTAssertEqual(a.points[2].lon!, 11.202, accuracy: 1e-6)
        XCTAssertEqual(a.points[1].speed!, 2.5, accuracy: 0.001); XCTAssertEqual(a.points[2].distance!, 50, accuracy: 0.01)
        XCTAssertEqual(a.points[0].altitude!, 0, accuracy: 0.3)           // raw 2500 → 2500/5 − 500
        XCTAssertEqual(a.paceSecondsPerKm!, 1800 / 5.2, accuracy: 0.01)
        let g = ActivityExtractor.gpx(a)
        XCTAssertTrue(g.contains("lat=\"47.2692000\"")); XCTAssertTrue(g.contains("<gpxtpx:hr>120</gpxtpx:hr>")); XCTAssertEqual(g.components(separatedBy: "<trkpt").count - 1, 3)
        XCTAssertNil(ActivityExtractor.extract(FitParser.parse(Fit.file([]))))
    }

    func testExtraHealthMetrics() {
        let t: UInt32 = 1_100_000_000
        var b: [UInt8] = []
        b += Fit.def(0, 227, [(0, 2, 0x83), (1, 4, 0x86), (3, 1, 0x01)])           // stress + body energy
        b += [0x00] + [35, 0] + Fit.u32(t) + [80]
        b += Fit.def(1, 269, [(0, 1, 0x02), (253, 4, 0x86)]); b += [0x01, 96] + Fit.u32(t + 60)            // SpO2
        b += Fit.def(2, 297, [(0, 2, 0x83), (253, 4, 0x86)]); b += [0x02] + Fit.u16(1450) + Fit.u32(t + 120) // 14.5 breaths/min
        b += Fit.def(3, 371, [(0, 2, 0x84), (253, 4, 0x86)]); b += [0x03] + Fit.u16(6400) + Fit.u32(t + 180) // 50 ms
        b += Fit.def(4, 55, [(2, 4, 0x86), (19, 2, 0x84), (253, 4, 0x86)]); b += [0x04] + Fit.u32(123_400) + Fit.u16(210) + Fit.u32(t + 240)
        let batch = HealthExtractor.extract(FitParser.parse(Fit.file(b)))
        XCTAssertEqual(batch.stress.first?.value, 35)
        XCTAssertEqual(batch.metrics[Metric.bodyBattery]?.first?.value, 80)
        XCTAssertEqual(batch.metrics[Metric.spo2]?.first?.value, 96)
        XCTAssertEqual(batch.metrics[Metric.respiration]?.first?.value ?? 0, 14.5, accuracy: 0.001)
        XCTAssertEqual(batch.metrics[Metric.hrv]?.first?.value, 50)
        XCTAssertEqual(batch.metrics[Metric.distance]?.first?.value ?? 0, 1234, accuracy: 0.001)
        XCTAssertEqual(batch.metrics[Metric.calories]?.first?.value, 210)
    }

    func testOldHealthFileStillDecodes() throws {
        let old = #"{"heartRate":[],"sleep":[],"stress":[],"steps":[],"sleepScores":[]}"#
        XCTAssertNoThrow(try JSONDecoder().decode(HealthBatch.self, from: Data(old.utf8)))
    }
}
