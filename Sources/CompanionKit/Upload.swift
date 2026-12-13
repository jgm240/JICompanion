import Foundation

/// A destination folder on the watch, as (data type, sub type).
public struct WatchFileType: Hashable, Codable {
    public var dataType: UInt8, subType: UInt8
    public init(_ d: UInt8, _ s: UInt8) { dataType = d; subType = s }
    public static let workout = WatchFileType(128, 5), course = WatchFileType(128, 6), schedule = WatchFileType(128, 7)
    public static let location = WatchFileType(128, 8), segment = WatchFileType(128, 34), segmentList = WatchFileType(128, 35)
    public static let paceBands = WatchFileType(128, 56)

    public var title: String {
        switch self {
        case .workout: "Workout"; case .course: "Course"; case .schedule: "Workout schedule"; case .location: "Saved locations"
        case .segment: "Segment"; case .segmentList: "Segment list"; case .paceBands: "Pace bands"
        default: "File \(dataType)/\(subType)"
        }
    }
    /// FIT `file_id.type` values → destination (4 activity… 5 workout, 6 course, 7 schedule, 8 locations, 34 segment, …).
    public static func fromFitFileType(_ t: Int) -> WatchFileType? {
        switch t { case 5: .workout; case 6: .course; case 7: .schedule; case 8: .location; case 34: .segment; case 35: .segmentList; case 56: .paceBands; default: nil }
    }
}

/// Reads what kind of FIT file this is (from `file_id`) and a display name.
public struct FitFileSummary: Equatable {
    public var type: WatchFileType?
    public var name: String?
    public var recordCount: Int
    public static func inspect(_ bytes: [UInt8]) -> FitFileSummary? {
        let msgs = FitParser.parse(bytes)
        guard let id = msgs.first(where: { $0.globalNumber == 0 }), let t = id.fields[0] else { return nil }
        let name = msgs.first(where: { $0.globalNumber == 31 })?.text[5] ?? msgs.first(where: { $0.globalNumber == 26 })?.text[8]
        return FitFileSummary(type: WatchFileType.fromFitFileType(Int(t)), name: name, recordCount: msgs.count)
    }
}

/// GFDI messages of the upload exchange (CREATE_FILE 5005, UPLOAD_REQUEST 5003, FILE_TRANSFER_DATA 5004).
public enum UploadProtocol {
    public static let chunkSize = 487            // 500-byte block minus 13 bytes of message framing, as Gadgetbridge

    public static func createFile(size: Int, type: WatchFileType, random: UInt64 = UInt64.random(in: 0...UInt64.max)) -> GFDIMessage {
        var w = ByteWriter()
        w.u32(UInt32(size)); w.u8(type.dataType); w.u8(type.subType)
        w.u16(0); w.u8(0); w.u8(0); w.u16(0xFFFF); w.u16(0); w.u64(random)
        return GFDIMessage(type: 5005, payload: w.bytes)
    }
    public static func uploadRequest(fileIndex: UInt16, size: Int) -> GFDIMessage {
        var w = ByteWriter(); w.u16(fileIndex); w.u32(UInt32(size)); w.u32(0); w.u16(0)
        return GFDIMessage(type: 5003, payload: w.bytes)
    }
    public static func dataChunk(offset: Int, crc: UInt16, bytes: [UInt8]) -> GFDIMessage {
        var w = ByteWriter(); w.u8(0); w.u16(crc); w.u32(UInt32(offset)); w.raw(bytes)
        return GFDIMessage(.fileTransferData, w.bytes)
    }

    public enum CreateStatus: UInt8 { case ok = 0, duplicate, noSpace, unsupported, noSlots, noSpaceForType
        public var text: String { ["ok", "this file already exists on the watch", "not enough space on the watch", "the watch does not accept this file type",
                                   "no free slots for this file type", "no space for this file type"][Int(rawValue)] } }
    public enum UploadStatus: UInt8 { case ok = 0, indexUnknown, indexNotWritable, noSpace, invalid, notReady, crcIncorrect
        public var text: String { ["ok", "unknown file index", "file is not writable", "no space left", "invalid request", "the watch is not ready", "CRC mismatch"][Int(rawValue)] } }

    /// `RESPONSE(5031)`: `count u8, (dataType u8, subType u8, name string)*`.
    public static func parseSupportedTypes(_ payload: [UInt8]) -> [(type: WatchFileType, name: String)] {
        var r = ByteReader(payload); _ = r.u16()
        guard r.u8() == 0 else { return [] }
        let n = Int(r.u8()); var out: [(WatchFileType, String)] = []
        for _ in 0..<n where r.remaining >= 3 { let d = r.u8(), s = r.u8(); out.append((WatchFileType(d, s), r.string())) }
        return out
    }

    /// `RESPONSE(5005)` payload after `[orig u16][status]`: `createStatus, fileIndex u16, dataType, subType, fileNumber u16`.
    public static func parseCreateStatus(_ payload: [UInt8]) -> (status: CreateStatus?, fileIndex: UInt16)? {
        var r = ByteReader(payload); _ = r.u16()
        guard r.u8() == 0, r.remaining >= 3 else { return nil }
        let s = r.u8(); let idx = r.u16()
        return (CreateStatus(rawValue: s), idx)
    }
    /// `RESPONSE(5003)`: `uploadStatus, dataOffset u32, maxFileSize u32, crcSeed u16`.
    public static func parseUploadStatus(_ payload: [UInt8]) -> (status: UploadStatus?, offset: Int, crcSeed: UInt16)? {
        var r = ByteReader(payload); _ = r.u16()
        guard r.u8() == 0, r.remaining >= 11 else { return nil }
        let s = r.u8(); let off = Int(r.u32()); _ = r.u32(); let seed = r.u16()
        return (UploadStatus(rawValue: s), off, seed)
    }
    /// `RESPONSE(5004)` to one of our chunks: `transferStatus (0 ok), nextOffset u32`.
    public static func parseDataStatus(_ payload: [UInt8]) -> (ok: Bool, offset: Int)? {
        var r = ByteReader(payload); _ = r.u16()
        guard r.u8() == 0, r.remaining >= 5 else { return nil }
        let s = r.u8(); return (s == 0, Int(r.u32()))
    }
}

/// Drives one upload: create → request → chunks → done. Pure; feed it the watch's responses.
public final class FileUploader {
    public enum Output { case send(GFDIMessage), progress(Double), finished, failed(String) }

    private let bytes: [UInt8]
    private let type: WatchFileType
    private var crc: UInt16 = 0
    private var sent = 0
    private var fileIndex: UInt16 = 0
    public private(set) var done = false

    public init(bytes: [UInt8], type: WatchFileType) { self.bytes = bytes; self.type = type }

    public func start() -> [Output] { [.send(UploadProtocol.createFile(size: bytes.count, type: type))] }

    public func receive(original: UInt16, payload: [UInt8]) -> [Output] {
        guard !done else { return [] }
        switch original {
        case 5005:
            guard let c = UploadProtocol.parseCreateStatus(payload) else { return fail("the watch rejected the file") }
            guard c.status == .ok else { return fail(c.status?.text ?? "the watch refused to create the file") }
            fileIndex = c.fileIndex
            return [.send(UploadProtocol.uploadRequest(fileIndex: fileIndex, size: bytes.count))]
        case 5003:
            guard let u = UploadProtocol.parseUploadStatus(payload) else { return fail("the watch rejected the upload") }
            guard u.status == .ok else { return fail(u.status?.text ?? "upload refused") }
            sent = u.offset; crc = u.crcSeed
            return [nextChunk(), .progress(Double(sent) / Double(max(bytes.count, 1)))].compactMap { $0 }
        case 5004:
            guard let d = UploadProtocol.parseDataStatus(payload) else { return fail("the watch rejected a data block") }
            guard d.ok else { return fail("the watch reported a transfer error") }
            guard d.offset == sent else { return fail("the watch and app disagree about the offset (\(d.offset) vs \(sent))") }
            if sent >= bytes.count { done = true; return [.progress(1), .send(SystemEvent.syncComplete.message()), .finished] }
            return [nextChunk(), .progress(Double(sent) / Double(bytes.count))].compactMap { $0 }
        default: return []
        }
    }

    private func nextChunk() -> Output? {
        guard sent < bytes.count else { return nil }
        let end = min(bytes.count, sent + UploadProtocol.chunkSize)
        let chunk = Array(bytes[sent..<end])
        crc = CRC16.compute(chunk, seed: crc)
        let m = UploadProtocol.dataChunk(offset: sent, crc: crc, bytes: chunk)
        sent = end
        return .send(m)
    }

    private func fail(_ why: String) -> [Output] { done = true; return [.failed(why)] }
}

/// What the watch says it supports: the bitmap in its CONFIGURATION message (bit n = capability n).
public struct WatchCapabilities: Equatable {
    public enum Capability: Int, CaseIterable {
        case findMyPhone = 8, findMyWatch = 9, connectIQApps = 12, connectIQWatchFaces = 14, connectIQDataFields = 15
        case courseDownload = 17, workoutDownload = 18, weather = 26, agps = 28, segments = 35, calendar = 49
        case smsNotifications = 51, locationUpdate = 65, cannedText = 68, contacts = 72, waypointTransfer = 75

        public var title: String {
            switch self {
            case .findMyPhone: "Find my phone"; case .findMyWatch: "Find my watch"; case .connectIQApps: "Connect IQ apps"
            case .connectIQWatchFaces: "Watch faces"; case .connectIQDataFields: "Data fields"; case .courseDownload: "Courses"
            case .workoutDownload: "Workouts"; case .weather: "Weather"; case .agps: "AGPS satellite data"; case .segments: "Segments"
            case .calendar: "Calendar"; case .smsNotifications: "Message notifications"; case .locationUpdate: "Phone location"
            case .cannedText: "Canned replies"; case .contacts: "Contacts"; case .waypointTransfer: "Waypoints"
            }
        }
    }
    public let bits: [UInt8]
    /// `CONFIGURATION` payload: `count u8, bytes…`.
    public init(configurationPayload p: [UInt8]) { bits = p.isEmpty ? [] : Array(p.dropFirst().prefix(Int(p[0]))) }
    public func has(_ c: Capability) -> Bool { let i = c.rawValue / 8; return i < bits.count && bits[i] >> (c.rawValue % 8) & 1 == 1 }
}
