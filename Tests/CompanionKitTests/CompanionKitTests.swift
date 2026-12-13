import XCTest
@testable import CompanionKit

final class CompanionKitTests: XCTestCase {
    func testCRC() { XCTAssertEqual(CRC16.compute(Array("123456789".utf8)), 0xBB3D) }

    func testCOBSRoundTrip() {
        for input in [[], [0], [1, 2, 3], [0, 0, 1, 0], Array(repeating: 7, count: 300), [0x11, 0, 0x22]] as [[UInt8]] {
            XCTAssertEqual(COBS.decode(COBS.encode(input)), input)
        }
        XCTAssertEqual(COBS.encode([0x11, 0x22, 0x00, 0x33]), [3, 0x11, 0x22, 2, 0x33])
    }

    func testGFDIRoundTripAndStream() {
        let msg = GFDIMessage(.currentTimeRequest, [1, 2, 3, 4])
        XCTAssertEqual(GFDIMessage.decode(msg.encode()), msg)
        var dec = GFDIStreamDecoder()
        let frames = MultiLink.frames(for: msg.encode(), handle: 2, maxWrite: 5)
        var got: [GFDIMessage] = []
        for f in frames { XCTAssertEqual(f[0], 2); got += dec.feed(Array(f.dropFirst())) }
        XCTAssertEqual(got, [msg])
    }

    func testTimeResponseLayout() {
        let now = Date(timeIntervalSince1970: GarminTime.epochOffset + 1000)
        let r = TimeSync.response(referenceID: 9, now: now, zone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(r.type, 5000)
        var rd = ByteReader(r.payload)
        XCTAssertEqual(rd.u16(), 5052); XCTAssertEqual(rd.u8(), 0)
        XCTAssertEqual(rd.u32(), 9); XCTAssertEqual(rd.u32(), 1000); XCTAssertEqual(rd.i32(), 0)
    }

    func testFitParsesHeartRate() {
        var body: [UInt8] = [0x40, 0, 0, 55, 0, 0x02, 253, 4, 0x86, 27, 1, 0x02] // def: ts u32, hr u8
        body += [0x00, 0x10, 0, 0, 0, 72]                                       // data
        var f: [UInt8] = [12, 0x20, 0, 0, UInt8(body.count), 0, 0, 0] + Array(".FIT".utf8)
        f += body + [0, 0]
        let batch = HealthExtractor.extract(FitParser.parse(f))
        XCTAssertEqual(batch.heartRate.map(\.bpm), [72])
    }

    func testMultiLinkMatchesGadgetbridge() {
        XCTAssertEqual(MultiLink.registerRequest(.gfdi), [0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0])
        XCTAssertEqual(MultiLink.closeAllRequest(), [0, 5, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(MultiLink.parseManagement([0, 1, 2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 5, 0]),
                       .registered(service: 1, status: 0, handle: 5, reliable: 0))
        XCTAssertNil(MultiLink.parseManagement([0, 1, 9, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 5, 0]))
    }

    func testAuthAck() {
        XCTAssertEqual(AuthNegotiation.ack(payload: [1, 1, 0, 0, 0]).payload, [0xED, 0x13, 0, 0, 1, 1, 0, 0, 0])
    }

    func testDirectoryParse() {
        var w = ByteWriter(); w.u16(3); w.u8(128); w.u8(49); w.u16(1); w.u8(0); w.u8(0); w.u32(500); w.u32(1000)
        let e = DirectoryEntry.parse(w.bytes)
        XCTAssertEqual(e.first?.subType, 49); XCTAssertEqual(e.first?.size, 500)
    }
}
