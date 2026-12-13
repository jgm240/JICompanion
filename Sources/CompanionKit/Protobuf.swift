import Foundation

/// A tiny protobuf wire-format encoder/decoder: enough for Garmin's "Smart" messages.
public enum PB {
    public struct Writer {
        public private(set) var bytes: [UInt8] = []
        public init() {}
        public mutating func varint(_ v: UInt64) {
            var x = v
            while x >= 0x80 { bytes.append(UInt8(x & 0x7F) | 0x80); x >>= 7 }
            bytes.append(UInt8(x))
        }
        private mutating func key(_ field: Int, _ wire: Int) { varint(UInt64(field << 3 | wire)) }
        public mutating func uint(_ field: Int, _ v: UInt64) { key(field, 0); varint(v) }
        public mutating func bool(_ field: Int, _ v: Bool) { uint(field, v ? 1 : 0) }
        public mutating func string(_ field: Int, _ s: String) { data(field, Array(s.utf8)) }
        public mutating func data(_ field: Int, _ b: [UInt8]) { key(field, 2); varint(UInt64(b.count)); bytes += b }
        public mutating func message(_ field: Int, _ build: (inout Writer) -> Void) {
            var w = Writer(); build(&w); data(field, w.bytes)
        }
    }

    public struct Field {
        public var number: Int
        public var varint: UInt64?
        public var data: [UInt8]?
    }

    public static func parse(_ b: [UInt8]) -> [Field] {
        var out: [Field] = [], i = 0
        func readVarint() -> UInt64? {
            var result: UInt64 = 0, shift: UInt64 = 0
            while i < b.count, shift < 64 {
                let byte = b[i]; i += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        while i < b.count {
            guard let k = readVarint() else { break }
            let number = Int(k >> 3), wire = Int(k & 7)
            switch wire {
            case 0: guard let v = readVarint() else { return out }; out.append(Field(number: number, varint: v, data: nil))
            case 1: guard i + 8 <= b.count else { return out }; out.append(Field(number: number, varint: nil, data: Array(b[i..<(i + 8)]))); i += 8
            case 2:
                guard let n = readVarint(), i + Int(n) <= b.count else { return out }
                out.append(Field(number: number, varint: nil, data: Array(b[i..<(i + Int(n))]))); i += Int(n)
            case 5: guard i + 4 <= b.count else { return out }; out.append(Field(number: number, varint: nil, data: Array(b[i..<(i + 4)]))); i += 4
            default: return out
            }
        }
        return out
    }
}

// MARK: - Garmin "Smart" protobuf messages used by the companion

public struct CalendarRequest: Equatable {
    public var begin: UInt32 = 0, end: UInt32 = 0
    public var includeTitle = true, includeLocation = true, includeDescription = false, includeAllDay = false
    public var maxTitle = 0, maxLocation = 0, maxDescription = 0, maxEvents = 0
    public init(begin: UInt32 = 0, end: UInt32 = 0, includeAllDay: Bool = false, maxTitle: Int = 0, maxLocation: Int = 0, maxEvents: Int = 0) {
        self.begin = begin; self.end = end; self.includeAllDay = includeAllDay
        self.maxTitle = maxTitle; self.maxLocation = maxLocation; self.maxEvents = maxEvents
    }
}

public struct WatchCalendarEvent: Equatable {
    public var title: String, location: String, start: UInt32, end: UInt32, allDay: Bool
    public init(title: String, location: String = "", start: UInt32, end: UInt32, allDay: Bool = false) {
        self.title = title; self.location = location; self.start = start; self.end = end; self.allDay = allDay
    }
}

public enum SmartProto {
    /// `Smart.calendar_service(1).calendar_request(1)`, or nil if this is some other request.
    public static func parseCalendarRequest(_ bytes: [UInt8]) -> CalendarRequest? {
        guard let svc = PB.parse(bytes).first(where: { $0.number == 1 })?.data,
              let req = PB.parse(svc).first(where: { $0.number == 1 })?.data else { return nil }
        var r = CalendarRequest()
        for f in PB.parse(req) {
            guard let v = f.varint else { continue }
            switch f.number {
            case 1: r.begin = UInt32(truncatingIfNeeded: v)
            case 2: r.end = UInt32(truncatingIfNeeded: v)
            case 4: r.includeTitle = v != 0
            case 5: r.includeLocation = v != 0
            case 6: r.includeDescription = v != 0
            case 9: r.includeAllDay = v != 0
            case 11: r.maxTitle = Int(v)
            case 12: r.maxLocation = Int(v)
            case 13: r.maxDescription = Int(v)
            case 14: r.maxEvents = Int(v)
            default: break
            }
        }
        return r
    }

    /// `Smart.calendar_service(1).calendar_response(2) { status = OK(1); calendar_event(2)* }`
    public static func calendarResponse(_ events: [WatchCalendarEvent]) -> [UInt8] {
        var smart = PB.Writer()
        smart.message(1) { svc in
            svc.message(2) { resp in
                resp.uint(1, 1)
                for e in events {
                    resp.message(2) { ev in
                        ev.string(2, e.title)
                        if !e.location.isEmpty { ev.string(3, e.location) }
                        ev.uint(5, UInt64(e.start)); ev.uint(6, UInt64(e.end)); ev.bool(7, e.allDay)
                    }
                }
            }
        }
        return smart.bytes
    }

    /// `Smart.find_my_watch_service(12).find_request(1) { timeout(1) }`
    public static func findWatch(timeoutSeconds: Int) -> [UInt8] {
        var smart = PB.Writer()
        smart.message(12) { svc in svc.message(1) { $0.uint(1, UInt64(timeoutSeconds)) } }
        return smart.bytes
    }

    /// `Smart.device_status_service(8).remote_device_battery_status_request(2) {}`
    public static func batteryRequest() -> [UInt8] {
        var smart = PB.Writer()
        smart.message(8) { $0.message(2) { _ in } }
        return smart.bytes
    }

    public enum DeviceStatus: Equatable { case battery(Int), batteryChanged, other }

    /// Reads `device_status_service(8)`: a battery response (3 → current_battery_level 2) or a change notification (1).
    public static func parseDeviceStatus(_ bytes: [UInt8]) -> DeviceStatus? {
        guard let svc = PB.parse(bytes).first(where: { $0.number == 8 })?.data else { return nil }
        for f in PB.parse(svc) {
            if f.number == 3, let d = f.data, let lvl = PB.parse(d).first(where: { $0.number == 2 })?.varint { return .battery(Int(lvl)) }
            if f.number == 1 { return .batteryChanged }
        }
        return .other
    }

    /// `Smart.find_my_watch_service(12).cancel_request(3) {}`
    public static func cancelFindWatch() -> [UInt8] {
        var smart = PB.Writer()
        smart.message(12) { $0.message(3) { _ in } }
        return smart.bytes
    }
}

/// GFDI protobuf transport (types 5043 request / 5044 response):
/// `requestId u16 | offset u32 | totalLength u32 | chunkLength u32 | bytes`, chunks of at most 375 bytes.
public enum ProtobufTransport {
    public static let maxChunk = 375

    public struct Incoming { public var requestId: UInt16, offset: Int, total: Int, chunk: [UInt8]
        public var isComplete: Bool { offset == 0 && chunk.count == total } }

    public static func parse(_ m: GFDIMessage) -> Incoming? {
        guard m.payload.count >= 14 else { return nil }
        var r = ByteReader(m.payload)
        let id = r.u16(), off = Int(r.u32()), total = Int(r.u32()), n = Int(r.u32())
        return Incoming(requestId: id, offset: off, total: total, chunk: r.take(n))
    }

    public static func chunk(type: GFDIType, requestId: UInt16, bytes: [UInt8], offset: Int = 0) -> GFDIMessage {
        let end = min(bytes.count, offset + maxChunk)
        var w = ByteWriter()
        w.u16(requestId); w.u32(UInt32(offset)); w.u32(UInt32(bytes.count)); w.u32(UInt32(end - offset))
        w.raw(Array(bytes[offset..<end]))
        return GFDIMessage(type, w.bytes)
    }

    /// ACK for a received partial chunk: `requestId, offset, KEPT(0), NO_ERROR(0)`.
    public static func chunkAck(for m: GFDIMessage, _ i: Incoming) -> GFDIMessage {
        var w = ByteWriter(); w.u16(i.requestId); w.u32(UInt32(i.offset)); w.u8(0); w.u8(0)
        return m.ack(extra: w.bytes)
    }

    /// The watch's ACK of one of our chunks: `(requestId, offset, ok)`.
    public static func parseChunkAck(_ responsePayload: [UInt8]) -> (requestId: UInt16, offset: Int, ok: Bool)? {
        var r = ByteReader(responsePayload)
        _ = r.u16(); let status = r.u8()
        guard r.remaining >= 8 else { return nil }
        let id = r.u16(), off = Int(r.u32()), chunkStatus = r.u8(), code = r.u8()
        return (id, off, status == 0 && chunkStatus == 0 && code == 0)
    }
}
