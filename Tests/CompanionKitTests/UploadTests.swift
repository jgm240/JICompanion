import XCTest
@testable import CompanionKit

final class UploadTests: XCTestCase {
    private let gpx = """
    <?xml version="1.0"?><gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
    <wpt lat="47.2700" lon="11.2000"><ele>600</ele><name>Hut</name></wpt>
    <trk><name>Morning loop</name><trkseg>
    <trkpt lat="47.2692" lon="11.2000"><ele>600</ele></trkpt>
    <trkpt lat="47.2702" lon="11.2000"><ele>610</ele></trkpt>
    <trkpt lat="47.2712" lon="11.2010"><ele>605</ele></trkpt>
    </trkseg></trk></gpx>
    """

    func testGPXParsing() {
        let f = GPXParser.parse(Data(gpx.utf8))!
        XCTAssertEqual(f.name, "Morning loop"); XCTAssertEqual(f.track.count, 3); XCTAssertEqual(f.waypoints.first?.name, "Hut")
        XCTAssertEqual(f.track[1].ele, 610); XCTAssertEqual(f.track[2].lon, 11.2010, accuracy: 1e-9)
        XCTAssertNil(GPXParser.parse(Data("<gpx></gpx>".utf8)))
        let s = CourseBuilder.summary(f.track)
        XCTAssertEqual(s.distance, 111 + 125, accuracy: 15); XCTAssertEqual(s.ascent, 10, accuracy: 0.01); XCTAssertEqual(s.descent, 5, accuracy: 0.01)
    }

    func testCourseFileRoundTrip() throws {
        let f = GPXParser.parse(Data(gpx.utf8))!
        let bytes = try XCTUnwrap(CourseBuilder.fit(track: f.track, name: f.name!, created: Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertEqual(bytes[0], 14); XCTAssertEqual(Array(bytes[8..<12]), Array(".FIT".utf8))
        let size = Int(bytes[4]) | Int(bytes[5]) << 8 | Int(bytes[6]) << 16 | Int(bytes[7]) << 24
        XCTAssertEqual(bytes.count, 14 + size + 2)
        XCTAssertEqual(CRC16.compute(bytes[0..<12]), UInt16(bytes[12]) | UInt16(bytes[13]) << 8)           // header CRC
        XCTAssertEqual(CRC16.compute(bytes[14..<(14 + size)]), UInt16(bytes[bytes.count - 2]) | UInt16(bytes[bytes.count - 1]) << 8)
        let sum = try XCTUnwrap(FitFileSummary.inspect(bytes))
        XCTAssertEqual(sum.type, .course); XCTAssertEqual(sum.name, "Morning loop")
        let msgs = FitParser.parse(bytes)
        let recs = msgs.filter { $0.globalNumber == 20 }
        XCTAssertEqual(recs.count, 3)
        XCTAssertEqual(Double(recs[0].fields[0]!) * 180 / 2_147_483_648, 47.2692, accuracy: 1e-6)
        XCTAssertEqual(Double(recs[0].fields[2]!) / 5 - 500, 600, accuracy: 0.2)                           // altitude
        XCTAssertEqual(recs[0].fields[5], 0); XCTAssertGreaterThan(recs[2].fields[5]!, 20_000)              // cumulative distance (cm)
        let lap = msgs.first { $0.globalNumber == 19 }!
        XCTAssertEqual(lap.fields[9]!, recs[2].fields[5]!)                                                  // lap distance = last record
        XCTAssertEqual(msgs.filter { $0.globalNumber == 21 }.count, 2)                                      // start + stop events
        XCTAssertNil(CourseBuilder.fit(track: [f.track[0]], name: "x"))
        // decimation keeps ends
        let many = (0..<10_000).map { GPXPoint(lat: 47 + Double($0) * 1e-5, lon: 11) }
        let d = CourseBuilder.decimate(many, maxPoints: 4000)
        XCTAssertEqual(d.count, 4000); XCTAssertEqual(d.first, many.first); XCTAssertEqual(d.last, many.last)
    }

    func testLocationsAndWorkoutFiles() throws {
        let f = GPXParser.parse(Data(gpx.utf8))!
        let loc = try XCTUnwrap(LocationsBuilder.fit(f.waypoints))
        XCTAssertEqual(FitFileSummary.inspect(loc)?.type, .location)
        let m = FitParser.parse(loc).first { $0.globalNumber == 29 }!
        XCTAssertEqual(m.text[0], "Hut"); XCTAssertEqual(Double(m.fields[1]!) * 180 / 2_147_483_648, 47.27, accuracy: 1e-6)

        let plan = WorkoutPlan(name: "Intervals", sport: 1, warmup: .time(seconds: 600), repeats: 5,
                               work: WorkoutStep(name: "Fast", intensity: .interval, duration: .time(seconds: 180), target: .heartRate(low: 165, high: 178)),
                               rest: WorkoutStep(name: "Easy", intensity: .recovery, duration: .distance(meters: 200)),
                               cooldown: .time(seconds: 300))
        let w = try XCTUnwrap(WorkoutBuilder.fit(plan))
        let s = try XCTUnwrap(FitFileSummary.inspect(w)); XCTAssertEqual(s.type, .workout); XCTAssertEqual(s.name, "Intervals")
        let steps = FitParser.parse(w).filter { $0.globalNumber == 27 }
        XCTAssertEqual(steps.count, 5)                                                                       // warmup, work, rest, repeat, cooldown
        XCTAssertEqual(steps[0].fields[7], 2); XCTAssertEqual(steps[0].fields[2], 600_000)                  // warmup, 10 min in ms
        XCTAssertEqual(steps[1].fields[3], 1); XCTAssertEqual(steps[1].fields[5], 265); XCTAssertEqual(steps[1].fields[6], 278) // HR target, bpm + 100
        XCTAssertEqual(steps[2].fields[1], 1); XCTAssertEqual(steps[2].fields[2], 20_000)                   // 200 m in cm
        XCTAssertEqual(steps[3].fields[1], 6); XCTAssertEqual(steps[3].fields[2], 1); XCTAssertEqual(steps[3].fields[4], 5)   // repeat from step 1, 5 times
        XCTAssertEqual(FitParser.parse(w).first { $0.globalNumber == 26 }?.fields[6], 5)                     // num_valid_steps
        XCTAssertNil(WorkoutBuilder.fit(WorkoutPlan(name: "empty")))
    }

    func testCapabilitiesOfThisWatch() {
        // CONFIGURATION payload logged from a first-generation solar watch (fw 19.10)
        let payload: [UInt8] = [12, 0xF9, 0x07, 0xC6, 0x24, 0x72, 0xDC, 0x1A, 0x0C, 0xB2, 0x30, 0x02, 0x09]
        let c = WatchCapabilities(configurationPayload: payload)
        XCTAssertTrue(c.has(.courseDownload)); XCTAssertTrue(c.has(.workoutDownload)); XCTAssertTrue(c.has(.calendar)); XCTAssertTrue(c.has(.weather))
        XCTAssertTrue(c.has(.findMyWatch)); XCTAssertTrue(c.has(.cannedText))
        XCTAssertFalse(c.has(.waypointTransfer)); XCTAssertFalse(c.has(.segments)); XCTAssertFalse(c.has(.connectIQApps)); XCTAssertFalse(c.has(.agps)); XCTAssertFalse(c.has(.contacts))
        XCTAssertEqual(UploadProtocol.parseSupportedTypes([0xA7, 0x13, 0, 1, 128, 4, 3, 0x41, 0x42, 0x43]).first?.name, "ABC")
    }

    func testUploadMessagesAndStateMachine() throws {
        let file = (0..<1200).map { UInt8($0 % 251) }
        let up = FileUploader(bytes: file, type: .course)
        var out = up.start()
        guard case .send(let create) = out[0] else { return XCTFail() }
        XCTAssertEqual(create.type, 5005); XCTAssertEqual(Array(create.payload[0..<6]), [0xB0, 0x04, 0, 0, 128, 6])      // size 1200 LE, type 128/6
        // watch: create OK, file index 3
        out = up.receive(original: 5005, payload: [0xBD, 0x13, 0, 0, 3, 0, 128, 6, 9, 0])
        guard case .send(let req) = out[0] else { return XCTFail() }
        XCTAssertEqual(req.type, 5003); XCTAssertEqual(Array(req.payload[0..<6]), [3, 0, 0xB0, 0x04, 0, 0])
        // watch: upload OK, offset 0, max size, crc seed 0
        out = up.receive(original: 5003, payload: [0xBB, 0x13, 0, 0, 0, 0, 0, 0, 0x00, 0x00, 0x10, 0, 0, 0, 0])
        var received: [UInt8] = [], expectedCRC: UInt16 = 0, chunks = 0
        var finished = false
        func take(_ outs: [FileUploader.Output]) -> Int? {
            var next: Int?
            for o in outs {
                switch o {
                case .send(let m) where m.type == 5004:
                    var r = ByteReader(m.payload); _ = r.u8(); let crc = r.u16(); let off = Int(r.u32()); let data = r.rest()
                    XCTAssertEqual(off, received.count); XCTAssertLessThanOrEqual(data.count, 487)
                    expectedCRC = CRC16.compute(data, seed: expectedCRC); XCTAssertEqual(crc, expectedCRC)
                    received += data; chunks += 1; next = received.count
                case .finished: finished = true
                case .failed(let why): XCTFail(why)
                default: break
                }
            }
            return next
        }
        var next = take(out)
        while let n = next {
            var w = ByteWriter(); w.u16(5004); w.u8(0); w.u8(0); w.u32(UInt32(n))                                   // RESPONSE payload: orig, ACK, OK, offset
            next = take(up.receive(original: 5004, payload: w.bytes))
        }
        XCTAssertTrue(finished); XCTAssertEqual(chunks, 3); XCTAssertEqual(received, file)

        let bad = FileUploader(bytes: [1, 2, 3], type: .workout); _ = bad.start()
        let r = bad.receive(original: 5005, payload: [0xBD, 0x13, 0, 1, 0, 0, 128, 5, 0, 0])                      // DUPLICATE
        guard case .failed(let why) = r[0] else { return XCTFail() }
        XCTAssertTrue(why.contains("already exists"))
    }
}
