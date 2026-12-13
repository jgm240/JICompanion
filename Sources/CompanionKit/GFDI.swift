import Foundation

/// GFDI = Garmin Fitness Device Interface, the application protocol spoken over the BLE link.
public enum GFDIType: UInt16 {
    case response = 5000
    case downloadRequest = 5002
    case fileTransferData = 5004
    case setFileFlag = 5008
    case deviceInformation = 5024
    case systemEvent = 5030
    case supportedFileTypes = 5031
    case configuration = 5050
    case currentTimeRequest = 5052
    case syncRequest = 5037
    case protobufRequest = 5043
    case protobufResponse = 5044
    case authNegotiation = 5101
    case notificationUpdate = 5033, notificationControl = 5034, notificationData = 5035, notificationSubscription = 5036
    case findMyPhoneRequest = 5039, findMyPhoneCancel = 5040
    case fitDefinition = 5011, fitData = 5012, weatherRequest = 5014
    case musicControl = 5041, musicCapabilities = 5042, musicEntityUpdate = 5049
    case ltkReconnect = 5102, stkBegin = 5103, confirmNumber = 5104, stkRandom = 5105, stkStatus = 5106
    case ltkDistribution = 5107, sessionSKD = 5108, sessionVerification = 5109, secureSession = 5111, oobPasskey = 5112
}

public struct GFDIMessage: Equatable {
    public var type: UInt16
    public var payload: [UInt8]
    /// 5-bit transaction ID. When set, the frame uses Garmin's compact form (`type - 5000` in one byte,
    /// then `0x80 | txn`), which is how requests are matched with their ACKs.
    public var txn: UInt8?
    public init(type: UInt16, payload: [UInt8], txn: UInt8? = nil) { self.type = type; self.payload = payload; self.txn = txn }
    public init(_ t: GFDIType, _ payload: [UInt8], txn: UInt8? = nil) { self.init(type: t.rawValue, payload: payload, txn: txn) }

    /// `len(u16) type(u16) payload crc16(u16)`, length covers the whole packet.
    public func encode() -> [UInt8] {
        var w = ByteWriter()
        w.u16(UInt16(payload.count + 6))
        if let t = txn { w.u8(UInt8(truncatingIfNeeded: Int(type) - 5000)); w.u8(0x80 | (t & 0x1F)) } else { w.u16(type) }
        w.raw(payload)
        let crc = CRC16.compute(w.bytes)
        w.u16(crc)
        return w.bytes
    }

    public static func decode(_ packet: [UInt8]) -> GFDIMessage? {
        guard packet.count >= 6 else { return nil }
        var r = ByteReader(packet)
        let len = Int(r.u16())
        guard len == packet.count else { return nil }
        let body = Array(packet[4..<(packet.count - 2)])
        let crc = UInt16(packet[packet.count - 2]) | UInt16(packet[packet.count - 1]) << 8
        guard CRC16.compute(packet[0..<(packet.count - 2)]) == crc else { return nil }
        if packet[3] & 0x80 != 0 {
            return GFDIMessage(type: 5000 + UInt16(packet[2]), payload: body, txn: packet[3] & 0x1F)
        }
        return GFDIMessage(type: r.u16(), payload: body)
    }

    /// Generic ACK: `RESPONSE(original type, status 0, extra...)`.
    public static func response(to type: UInt16, status: UInt8 = 0, extra: [UInt8] = [], txn: UInt8? = nil) -> GFDIMessage {
        var w = ByteWriter()
        w.u16(type); w.u8(status); w.raw(extra)
        return GFDIMessage(.response, w.bytes, txn: txn)
    }

    /// ACK for `request`, mirroring its framing (ordinary or compact with the same transaction ID).
    public func ack(status: UInt8 = 0, extra: [UInt8] = []) -> GFDIMessage {
        GFDIMessage.response(to: type, status: status, extra: extra, txn: txn)
    }
}

// MARK: - Auth negotiation

public enum AuthNegotiation {
    /// Gadgetbridge's answer to AUTH_NEGOTIATION: `RESPONSE(5101, ACK, GUESS_OK, <unk byte>, <flags u32 echoed>)`.
    /// Incoming payload is `unk u8, flags u32`; only the low 8 flag bits are known and echoed back.
    public static func ack(payload: [UInt8]) -> GFDIMessage {
        var r = ByteReader(payload)
        let unk = r.u8(), flags = r.u32() & 0xFF
        var extra = ByteWriter()
        extra.u8(0)          // GUESS_OK
        extra.u8(unk); extra.u32(flags)
        return .response(to: GFDIType.authNegotiation.rawValue, extra: extra.bytes)
    }
}

// MARK: - Time

public enum GarminTime {
    /// Garmin epoch is 1989-12-31T00:00:00Z.
    public static let epochOffset: TimeInterval = 631_065_600
    public static func fromDate(_ d: Date) -> UInt32 { UInt32(max(0, d.timeIntervalSince1970 - epochOffset)) }
    public static func toDate(_ g: UInt32) -> Date { Date(timeIntervalSince1970: TimeInterval(g) + epochOffset) }
}

public enum TimeSync {
    /// Answer to CURRENT_TIME_REQUEST. Also used for the manual "Sync Time" button.
    public static func response(referenceID: UInt32, now: Date = Date(), zone: TimeZone = .current) -> GFDIMessage {
        var extra = ByteWriter()
        extra.u32(referenceID)
        extra.u32(GarminTime.fromDate(now))
        extra.i32(Int32(zone.secondsFromGMT(for: now)))
        // Gadgetbridge writes the *second* upcoming offset transition first, then the first one.
        if let first = zone.nextDaylightSavingTimeTransition(after: now) {
            let second = zone.nextDaylightSavingTimeTransition(after: first.addingTimeInterval(1))
            extra.u32(second.map(GarminTime.fromDate) ?? 0)
            extra.u32(GarminTime.fromDate(first))
        } else {
            extra.u32(0); extra.u32(0)
        }
        return .response(to: GFDIType.currentTimeRequest.rawValue, extra: extra.bytes)
    }
}

// MARK: - Device information

public struct DeviceInformation: Equatable {
    public var protocolVersion: UInt16 = 0
    public var productNumber: UInt16 = 0
    public var unitNumber: UInt32 = 0
    public var softwareVersion: UInt16 = 0
    public var maxPacketSize: UInt16 = 0
    public var bluetoothName = ""
    public var deviceName = ""
    public var deviceModel = ""

    public init() {}
    public init(payload: [UInt8]) {
        var r = ByteReader(payload)
        protocolVersion = r.u16(); productNumber = r.u16(); unitNumber = r.u32()
        softwareVersion = r.u16(); maxPacketSize = r.u16()
        bluetoothName = r.string(); deviceName = r.string(); deviceModel = r.string()
    }

    /// Reply to the watch's DEVICE_INFORMATION, exactly as Gadgetbridge builds it.
    public static func hostReply(watchProtocolVersion: UInt16, bluetoothName: String, manufacturer: String = "Apple", device: String = "Mac") -> GFDIMessage {
        var extra = ByteWriter()
        extra.u8(0)                       // status: ACK (part of RESPONSE)
        extra.u16(150)                    // our protocol version
        extra.u16(0xFFFF)                 // product number (-1)
        extra.u32(0xFFFF_FFFF)            // unit number (-1)
        extra.u16(7791)                   // software version
        extra.u16(0xFFFF)                 // max packet size (-1)
        extra.string(bluetoothName); extra.string(manufacturer); extra.string(device)
        extra.u8(watchProtocolVersion / 100 == 1 ? 1 : 0)   // protocol flags
        var w = ByteWriter(); w.u16(GFDIType.deviceInformation.rawValue); w.raw(extra.bytes)
        return GFDIMessage(.response, w.bytes)
    }
}

// MARK: - Configuration / system events

public enum Capabilities {
    /// Gadgetbridge advertises every known capability bit (104 of them).
    public static let all = [UInt8](repeating: 0xFF, count: 13)
    public static func message() -> GFDIMessage {
        var w = ByteWriter(); w.u8(UInt8(all.count)); w.raw(all)
        return GFDIMessage(.configuration, w.bytes)
    }
}

public enum SystemEvent: UInt8 {
    case syncComplete = 0, syncFail, factoryReset, pairStart, pairComplete, pairFail,
         hostDidEnterForeground, hostDidEnterBackground, syncReady, newDownloadAvailable,
         deviceSoftwareUpdate, deviceDisconnect, tutorialComplete, setupWizardStart,
         setupWizardComplete, setupWizardSkipped, timeUpdated

    /// `eventType u8, value u8`
    public func message(value: UInt8 = 0) -> GFDIMessage { GFDIMessage(.systemEvent, [rawValue, value]) }
}

// MARK: - File transfer

public struct DirectoryEntry: Equatable, Identifiable {
    public var id: UInt16 { index }
    public var index: UInt16
    public var dataType: UInt8
    public var subType: UInt8
    public var number: UInt16
    public var size: UInt32
    public var date: Date

    public static let fitDataType: UInt8 = 128
    public enum FitSubType: UInt8 { case activity = 4, monitoring = 32, sleep = 49, hrvStatus = 68 }

    public static func parse(_ data: [UInt8]) -> [DirectoryEntry] {
        var r = ByteReader(data)
        var out: [DirectoryEntry] = []
        while r.remaining >= 16 {
            let idx = r.u16(), dt = r.u8(), st = r.u8(), num = r.u16()
            _ = r.u8(); _ = r.u8()
            let size = r.u32(), date = r.u32()
            out.append(.init(index: idx, dataType: dt, subType: st, number: num, size: size, date: GarminTime.toDate(date)))
        }
        return out
    }
}

public enum FileTransfer {
    public static func downloadRequest(index: UInt16, offset: UInt32 = 0, size: UInt32 = 0) -> GFDIMessage {
        var w = ByteWriter()
        w.u16(index); w.u32(offset); w.u8(1) /* new transfer */; w.u16(0) /* crc seed */; w.u32(size)
        return GFDIMessage(.downloadRequest, w.bytes)
    }
    /// ACK for a received chunk: `RESPONSE(5004, ACK, transferStatus, offset)`; status 0 = OK, 3 = CRC mismatch.
    /// Gadgetbridge echoes the chunk's own start offset.
    public static func ackChunk(offset: UInt32, status: UInt8 = 0) -> GFDIMessage {
        var w = ByteWriter(); w.u8(status); w.u32(offset)
        return .response(to: GFDIType.fileTransferData.rawValue, extra: w.bytes)
    }
}
