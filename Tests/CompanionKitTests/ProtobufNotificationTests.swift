import XCTest
@testable import CompanionKit

final class ProtobufNotificationTests: XCTestCase {
    func testFindWatchBytes() {
        XCTAssertEqual(SmartProto.findWatch(timeoutSeconds: 30), [0x62, 0x04, 0x0A, 0x02, 0x08, 0x1E])
        XCTAssertEqual(SmartProto.cancelFindWatch(), [0x62, 0x02, 0x1A, 0x00])
    }

    func testVarintAndParse() {
        var w = PB.Writer(); w.uint(1, 300); w.string(2, "hi")
        XCTAssertEqual(w.bytes, [0x08, 0xAC, 0x02, 0x12, 0x02, 0x68, 0x69])
        let f = PB.parse(w.bytes)
        XCTAssertEqual(f[0].varint, 300); XCTAssertEqual(f[1].data, [0x68, 0x69])
    }

    func testCalendarRequestAndResponse() {
        var smart = PB.Writer()
        smart.message(1) { svc in svc.message(1) { r in
            r.uint(1, 100); r.uint(2, 200); r.bool(9, true); r.uint(11, 30); r.uint(12, 20); r.uint(14, 5) } }
        let req = SmartProto.parseCalendarRequest(smart.bytes)!
        XCTAssertEqual(req.begin, 100); XCTAssertEqual(req.end, 200); XCTAssertTrue(req.includeAllDay)
        XCTAssertEqual(req.maxTitle, 30); XCTAssertEqual(req.maxEvents, 5); XCTAssertTrue(req.includeTitle)
        XCTAssertNil(SmartProto.parseCalendarRequest(SmartProto.findWatch(timeoutSeconds: 5)))

        let resp = SmartProto.calendarResponse([WatchCalendarEvent(title: "Standup", location: "Room 1", start: 1000, end: 2000)])
        let svc = PB.parse(PB.parse(resp)[0].data!)[0]           // calendar_service → calendar_response
        XCTAssertEqual(svc.number, 2)
        let fields = PB.parse(svc.data!)
        XCTAssertEqual(fields[0].varint, 1)                       // status OK
        let ev = PB.parse(fields[1].data!)
        XCTAssertEqual(String(decoding: ev.first { $0.number == 2 }!.data!, as: UTF8.self), "Standup")
        XCTAssertEqual(ev.first { $0.number == 5 }!.varint, 1000)
    }

    func testProtobufChunking() {
        let big = [UInt8](repeating: 7, count: 800)
        let first = ProtobufTransport.chunk(type: .protobufResponse, requestId: 5, bytes: big)
        let i = ProtobufTransport.parse(first)!
        XCTAssertEqual(i.total, 800); XCTAssertEqual(i.chunk.count, 375); XCTAssertFalse(i.isComplete)
        let last = ProtobufTransport.parse(ProtobufTransport.chunk(type: .protobufResponse, requestId: 5, bytes: big, offset: 750))!
        XCTAssertEqual(last.chunk.count, 50)
        let small = ProtobufTransport.parse(ProtobufTransport.chunk(type: .protobufResponse, requestId: 1, bytes: [1, 2, 3]))!
        XCTAssertTrue(small.isComplete)
        let ack = ProtobufTransport.parseChunkAck([0xD3, 0x13, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(ack?.requestId, 5); XCTAssertEqual(ack?.ok, true)
    }

    func testBatteryAndLiveServiceMessages() {
        XCTAssertEqual(SmartProto.batteryRequest(), [0x42, 0x02, 0x12, 0x00])                    // Smart.8 { 2 {} }
        var resp = PB.Writer()
        resp.message(8) { svc in svc.message(3) { r in r.uint(1, 1); r.uint(2, 87) } }
        XCTAssertEqual(SmartProto.parseDeviceStatus(resp.bytes), .battery(87))
        var changed = PB.Writer(); changed.message(8) { $0.message(1) { _ in } }
        XCTAssertEqual(SmartProto.parseDeviceStatus(changed.bytes), .batteryChanged)
        XCTAssertNil(SmartProto.parseDeviceStatus(SmartProto.findWatch(timeoutSeconds: 3)))
        XCTAssertEqual(MultiLink.closeHandleRequest(service: 19, handle: 7), [0, 2, 2, 0, 0, 0, 0, 0, 0, 0, 19, 0, 7])
        XCTAssertEqual(MusicProtocol.volumeText(percent: 55), "0.55")
        XCTAssertEqual(MultiLink.registerRequest(.realtimeSpO2)[10], 19)
    }

    func testNotificationFlow() {
        let n = WatchNotification(id: 7, appID: "com.apple.MobileSMS", title: "Anna", body: "Lunch at 12?",
                                  date: Date(timeIntervalSince1970: 1_800_000_000), category: .sms)
        XCTAssertEqual(NotificationProtocol.update(.add, n).payload, [0, 0x12, 12, 1, 7, 0, 0, 0, 0])
        var w = ByteWriter(); w.u8(0); w.u32(7); w.u8(1); w.u16(32); w.u8(3); w.u16(64); w.u8(4); w.u8(5)
        let req = NotificationProtocol.parseControl(GFDIMessage(.notificationControl, w.bytes))!
        XCTAssertEqual(req.id, 7); XCTAssertEqual(req.attributes.count, 4)
        let payload = NotificationProtocol.attributePayload(req, n)
        XCTAssertEqual(Array(payload.prefix(5)), [0, 7, 0, 0, 0])
        XCTAssertEqual(payload[5], 1)                                       // title is requested first
        let tail: [UInt8] = [4, 2, 0, 0x31, 0x32]                           // MESSAGE_SIZE ("12") is always last
        XCTAssertEqual(Array(payload.suffix(5)), tail)
        // chunking with a running CRC
        let big = [UInt8](repeating: 9, count: 650)
        let chunks = NotificationProtocol.dataChunks(big)
        XCTAssertEqual(chunks.count, 3)
        let part = [UInt8](repeating: 9, count: 300)
        let firstCRC = CRC16.compute(part)
        var r = ByteReader(chunks[1].payload)
        XCTAssertEqual(r.u16(), 650)
        XCTAssertEqual(r.u16(), CRC16.compute(part, seed: firstCRC))
        XCTAssertEqual(r.u16(), 300)
        XCTAssertEqual(NotificationProtocol.category(forBundleID: "com.apple.MobileSMS"), .sms)
        XCTAssertEqual(NotificationProtocol.category(forBundleID: "com.apple.mail"), .email)
    }
}
