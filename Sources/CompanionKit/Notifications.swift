import Foundation

/// Garmin notification messages (an ANCS-like protocol): the phone announces a notification (5033), the watch
/// asks for its attributes (5034), and the phone returns them in chunks (5035).
public enum NotificationCategory: UInt8 {
    case other = 0, incomingCall, missedCall, voicemail, social, schedule, email, news, health, business, location, entertainment, sms
}

public struct WatchNotification: Equatable {
    public var id: UInt32
    public var appID: String
    public var title: String
    public var subtitle: String
    public var body: String
    public var date: Date
    public var category: NotificationCategory
    public init(id: UInt32, appID: String, title: String, subtitle: String = "", body: String, date: Date = Date(), category: NotificationCategory = .other) {
        self.id = id; self.appID = appID; self.title = title; self.subtitle = subtitle; self.body = body; self.date = date; self.category = category
    }
}

public enum NotificationProtocol {
    public static let chunkSize = 300

    /// Watch → phone `NOTIFICATION_SUBSCRIPTION`: `enable u8, unknown u8`.
    public static func subscriptionEnabled(_ m: GFDIMessage) -> Bool { m.payload.first == 1 }
    public static func subscriptionReply(to m: GFDIMessage, enabled: Bool) -> GFDIMessage { m.ack(extra: [enabled ? 0 : 1, enabled ? 1 : 0, 0]) }

    public enum UpdateType: UInt8 { case add = 0, modify, remove }

    /// `NOTIFICATION_UPDATE`: `type, flags(FOREGROUND|ACTION_DECLINE), category, count, id u32, phoneFlags`.
    public static func update(_ type: UpdateType, _ n: WatchNotification, count: Int = 1) -> GFDIMessage {
        var w = ByteWriter()
        w.u8(type.rawValue); w.u8(0x12); w.u8(n.category.rawValue); w.u8(UInt8(min(count, 255))); w.u32(n.id); w.u8(0)
        return GFDIMessage(.notificationUpdate, w.bytes)
    }

    public enum Attribute: UInt8 {
        case appIdentifier = 0, title = 1, subtitle = 2, message = 3, messageSize = 4, date = 5, negativeActionLabel = 7, actions = 127, attachments = 128
        var hasLength: Bool { self == .title || self == .subtitle || self == .message }
    }

    public struct AttributeRequest: Equatable { public var id: UInt32; public var attributes: [(Attribute, Int)]
        public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.attributes.map { $0.0 } == b.attributes.map { $0.0 } } }

    /// Watch → phone `NOTIFICATION_CONTROL` with command 0 (get attributes): `0, id u32, (attr [, maxLen u16 [, u8]])*`.
    public static func parseControl(_ m: GFDIMessage) -> AttributeRequest? {
        var r = ByteReader(m.payload)
        guard m.payload.count >= 5, r.u8() == 0 else { return nil }
        let id = r.u32()
        var attrs: [(Attribute, Int)] = []
        while r.remaining > 0 {
            guard let a = Attribute(rawValue: r.u8()) else { return nil }
            var maxLen = 0
            if a.hasLength { maxLen = Int(r.u16()) } else if a == .actions { maxLen = Int(r.u16()); _ = r.u8() }
            attrs.append((a, maxLen))
        }
        return AttributeRequest(id: id, attributes: attrs)
    }

    /// ACK for a control message: `chunkStatus OK(0), statusCode NO_ERROR(0)`.
    public static func controlAck(for m: GFDIMessage) -> GFDIMessage { m.ack(extra: [0, 0]) }

    private static func text(_ a: Attribute, _ n: WatchNotification, maxLen: Int) -> [UInt8] {
        var s: String
        switch a {
        case .appIdentifier: s = n.appID
        case .title: s = n.title
        case .subtitle: s = n.subtitle
        case .message: s = n.body
        case .messageSize: s = String(n.body.count)
        case .date:
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd'T'HHmmss"
            s = f.string(from: n.date)
        case .actions: return [0, 0, 0, 0]
        case .negativeActionLabel, .attachments: s = ""
        }
        if maxLen > 0, s.count > maxLen { s = String(s.prefix(maxLen)) }
        return Array(s.utf8)
    }

    /// The complete attribute payload: `0, id u32, (attr u8, len u16, bytes)*` with MESSAGE_SIZE last.
    public static func attributePayload(_ req: AttributeRequest, _ n: WatchNotification) -> [UInt8] {
        var w = ByteWriter()
        w.u8(0); w.u32(req.id)
        let ordered = req.attributes.filter { $0.0 != .messageSize } + req.attributes.filter { $0.0 == .messageSize }
        for (a, maxLen) in ordered {
            let b = text(a, n, maxLen: maxLen)
            w.u8(a.rawValue); w.u16(UInt16(b.count)); w.raw(b)
        }
        return w.bytes
    }

    /// Splits a payload into `NOTIFICATION_DATA` chunks: `totalSize u16, runningCRC u16, offset u16, bytes`.
    public static func dataChunks(_ payload: [UInt8]) -> [GFDIMessage] {
        var out: [GFDIMessage] = [], crc: UInt16 = 0, off = 0
        while off < payload.count {
            let chunk = Array(payload[off..<min(off + chunkSize, payload.count)])
            crc = CRC16.compute(chunk, seed: crc)
            var w = ByteWriter(); w.u16(UInt16(payload.count)); w.u16(crc); w.u16(UInt16(off)); w.raw(chunk)
            out.append(GFDIMessage(.notificationData, w.bytes))
            off += chunk.count
        }
        return out
    }

    /// Picks a Garmin category from a macOS bundle identifier.
    public static func category(forBundleID id: String) -> NotificationCategory {
        let l = id.lowercased()
        if l.contains("mobilesms") || l.contains("messages") || l.contains("whatsapp") || l.contains("telegram") || l.contains("signal")
            || l.contains("slack") || l.contains("discord") || l.contains("teams") { return .sms }
        if l.contains("mail") || l.contains("outlook") || l.contains("spark") { return .email }
        if l.contains("ical") || l.contains("calendar") || l.contains("reminders") { return .schedule }
        if l.contains("facetime") || l.contains("phone") { return .incomingCall }
        if l.contains("twitter") || l.contains("instagram") || l.contains("facebook") || l.contains("linkedin") { return .social }
        return .other
    }
}
