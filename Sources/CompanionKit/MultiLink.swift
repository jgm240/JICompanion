import Foundation

/// Garmin "Multi-Link" framing on the V2 BLE service (6A4E2800-…), as implemented by Gadgetbridge's
/// `CommunicatorV2`. Every BLE write/notification starts with a one-byte handle. Handle 0 is the
/// management channel; registered services get their own handle. GFDI packets travel on the GFDI handle
/// as `00 cobs(packet) 00`, split across writes of at most `maxWrite - 1` bytes.
public enum MultiLink {
    /// Arbitrary client identifier; the watch echoes it back in every management reply.
    public static let clientID: UInt64 = 2
    public static let mgmtHandle: UInt8 = 0

    public enum Cmd: UInt8 {
        case registerReq = 0, registerResp, closeHandleReq, closeHandleResp, unknownHandle,
             closeAllReq, closeAllResp, unkReq, unkResp
    }
    public enum Service: UInt16 {
        case gfdi = 1, nfc = 2, healthSDK = 3, registration = 4, connext = 5
        case realtimeHR = 6, realtimeSteps = 7, realtimeCalories = 8, realtimeFloors = 9, realtimeIntensity = 10
        case realtimeHRV = 12, realtimeStress = 13, realtimeAccelerometer = 16, realtimeSpO2 = 19
        case realtimeBodyBattery = 20, realtimeRespiration = 21, realtimeActiveTime = 26
    }

    /// `00 00 <clientID u64> <service u16> <reliable u8>` (13 bytes)
    public static func registerRequest(_ service: Service, reliable: Bool = false) -> [UInt8] {
        var w = ByteWriter()
        w.u8(mgmtHandle); w.u8(Cmd.registerReq.rawValue); w.u64(clientID)
        w.u16(service.rawValue); w.u8(reliable ? 2 : 0)
        return w.bytes
    }

    /// `00 05 <clientID u64> <u16 0>` (13 bytes with padding)
    public static func closeAllRequest() -> [UInt8] {
        var w = ByteWriter()
        w.u8(mgmtHandle); w.u8(Cmd.closeAllReq.rawValue); w.u64(clientID); w.u16(0); w.u8(0) // padded to 13 bytes like Gadgetbridge
        return w.bytes
    }

    /// `00 02 <clientID> <service u16> <handle u8>` (13 bytes)
    public static func closeHandleRequest(service: UInt16, handle: UInt8) -> [UInt8] {
        var w = ByteWriter()
        w.u8(mgmtHandle); w.u8(Cmd.closeHandleReq.rawValue); w.u64(clientID); w.u16(service); w.u8(handle)
        return w.bytes
    }

    public enum Management: Equatable {
        case registered(service: UInt16, status: UInt8, handle: UInt8, reliable: UInt8)
        case closedHandle(service: UInt16, handle: UInt8, status: UInt8)
        case closedAll
        case unknownHandle
        case other(UInt8)
    }

    /// Parses a notification on handle 0. Returns nil when it isn't addressed to our client ID.
    public static func parseManagement(_ data: [UInt8]) -> Management? {
        var r = ByteReader(data)
        guard data.count >= 10, r.u8() == mgmtHandle else { return nil }
        let type = r.u8()
        guard r.u64() == clientID else { return nil }
        switch Cmd(rawValue: type) {
        case .registerResp:
            let service = r.u16(), status = r.u8(), handle = r.u8()
            let reliable = r.remaining > 0 ? r.u8() : 0
            return .registered(service: service, status: status, handle: handle, reliable: reliable)
        case .closeHandleResp:
            let service = r.u16(), handle = r.u8(), status = r.u8()
            return .closedHandle(service: service, handle: handle, status: status)
        case .closeAllResp: return .closedAll
        case .unknownHandle: return .unknownHandle
        default: return .other(type)
        }
    }

    /// Wraps a GFDI packet for the wire: COBS + delimiters, split into writes of at most `maxWrite`
    /// bytes, each prefixed with the handle.
    public static func frames(for packet: [UInt8], handle: UInt8, maxWrite: Int) -> [[UInt8]] {
        let wire = [0] + COBS.encode(packet) + [0]
        let chunk = max(1, maxWrite - 1)
        return stride(from: 0, to: wire.count, by: chunk).map { [handle] + wire[$0..<min($0 + chunk, wire.count)] }
    }
}

/// Reassembles COBS-framed GFDI packets from a notification stream.
public struct GFDIStreamDecoder {
    private var buffer: [UInt8] = []
    private var inFrame = false
    public init() {}

    public mutating func feed(_ bytes: [UInt8]) -> [GFDIMessage] {
        feedPackets(bytes).compactMap { GFDIMessage.decode($0) }
    }

    /// COBS-decoded packets, before any secure-session decryption or GFDI parsing.
    public mutating func feedPackets(_ bytes: [UInt8]) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for b in bytes {
            if b == 0 {
                if inFrame, !buffer.isEmpty, let raw = COBS.decode(buffer) { out.append(raw) }
                buffer.removeAll(); inFrame = true
            } else if inFrame {
                buffer.append(b)
            }
        }
        return out
    }
}
