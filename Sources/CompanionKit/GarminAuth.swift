import Foundation

public struct PairingRecord: Equatable {
    public var ltk: [UInt8], ediv: [UInt8], rand: [UInt8]
    public init(ltk: [UInt8], ediv: [UInt8], rand: [UInt8]) { self.ltk = ltk; self.ediv = ediv; self.rand = rand }
    public var serialized: [UInt8] { ltk + ediv + rand }
    public init?(serialized b: [UInt8]) {
        guard b.count == 26 else { return nil }
        ltk = Array(b[0..<16]); ediv = Array(b[16..<18]); rand = Array(b[18..<26])
    }
}

/// Garmin's proprietary authentication (GFDI 5101–5111), used when the link is not Bluetooth-bonded.
/// Pure state machine: feed it incoming messages, send what it outputs. Byte layouts follow the
/// independent reverse-engineering in garmin-proto-lab (not yet validated against every watch).
public final class GarminAuth {
    public enum Output {
        case send(GFDIMessage)
        case needPasskey(timeoutSeconds: Int)
        case saveRecord(PairingRecord)
        case established(SecureSession)
        case failed(String)
        case log(String)
    }

    public static let authTypes: Set<UInt16> = [5101, 5103, 5107, 5108, 5109, 5111, 5112]
    private static let requestTypes: Set<UInt16> = [5101, 5102, 5104, 5105, 5106]
    private let justWorks = [UInt8](repeating: 0, count: 16)

    private var mac: String?
    private var record: PairingRecord?
    private let random: (Int) -> [UInt8]
    /// Request types awaiting an ACK. Older firmware (e.g. 19.10) does not understand compact transaction
    /// frames, so requests use ordinary frames and ACKs are matched by the original message type.
    private var pending: Set<UInt16> = []

    private var passkey: [UInt8]?
    private var hostRandom: [UInt8] = []
    private var deviceConfirm: [UInt8] = []
    private var stk: [UInt8]?
    private var sessionKey: [UInt8]?

    public private(set) var isEstablished = false

    public init(mac: String?, record: PairingRecord?,
                random: @escaping (Int) -> [UInt8] = { n in (0..<n).map { _ in UInt8.random(in: 0...255) } }) {
        self.mac = mac; self.record = record; self.random = random
    }

    private var waitingForMAC = false

    /// Supplies the watch's Bluetooth address; resumes a key exchange that was waiting for it.
    public func setMAC(_ m: String?) -> [Output] {
        mac = m
        if waitingForMAC, m != nil { waitingForMAC = false; return startExchange() }
        return []
    }

    /// True for messages this engine consumes (watch requests, or ACKs to our auth requests).
    public func handles(_ m: GFDIMessage) -> Bool {
        if m.type == 5000, m.payload.count >= 2 { return pending.contains(UInt16(m.payload[0]) | UInt16(m.payload[1]) << 8) }
        return Self.authTypes.contains(m.type)
    }

    // MARK: helpers

    private func request(_ type: UInt16, _ payload: [UInt8]) -> Output {
        pending.insert(type)
        return .send(GFDIMessage(type: type, payload: payload))
    }

    private func fail(_ why: String) -> [Output] { [.failed(why)] }

    public static func macBlock(_ mac: String) -> [UInt8]? {
        let parts = mac.split(separator: ":")
        guard parts.count == 6 else { return nil }
        let bytes = parts.compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return nil }
        return Array(bytes.reversed()) + [UInt8](repeating: 0, count: 10)
    }

    public static func confirm(mac: String, passkey: [UInt8], random: [UInt8]) -> [UInt8]? {
        guard let m = macBlock(mac) else { return nil }
        let first = XXTEA.encrypt(random, key: passkey)
        let mixed = (0..<16).map { first[$0] ^ m[$0] ^ random[$0] }
        return XXTEA.encrypt(mixed, key: passkey)
    }

    public static func shortTermKey(passkey: [UInt8], hostRandom: [UInt8], deviceRandom: [UInt8]) -> [UInt8] {
        XXTEA.encrypt(Array(hostRandom[0..<8]) + Array(deviceRandom[0..<8]), key: passkey)
    }

    /// Visible-passkey mode: decimal integer as signed 32-bit little-endian, zero padded to 16 bytes.
    public static func passkey(fromDecimal s: String) -> [UInt8]? {
        guard let v = Int32(s.trimmingCharacters(in: .whitespaces)) else { return nil }
        return withUnsafeBytes(of: v.littleEndian) { Array($0) } + [UInt8](repeating: 0, count: 12)
    }

    // MARK: input

    public func receive(_ m: GFDIMessage) -> [Output] {
        if m.type == 5000 { return receiveAck(m) }
        switch m.type {
        case 5101: return onNegotiation(m)
        case 5103: return onStkBegin(m)
        case 5107: return onLtk(m)
        case 5108: return onSKD(m)
        case 5109: return onVerification(m)
        case 5111: return onSecureSession(m)
        case 5112: return [.send(m.ack(extra: [1])), .log("5112 out-of-band passkey ignored")]
        default: return []
        }
    }

    private func onNegotiation(_ m: GFDIMessage) -> [Output] {
        guard m.payload.count >= 5 else { return [.send(m.ack(status: 5)), .log("5101 too short")] }
        var r = ByteReader(m.payload); _ = r.u8()
        let peerMask = r.u32()
        let common = peerMask & 1 != 0
        let have = record != nil
        var out: [Output] = [
            .send(m.ack(extra: [common ? 0 : 1, have ? 1 : 0] + [1, 0, 0, 0])),
            .log("5101 negotiation: peer mask \(peerMask), \(have ? "reconnect with saved key" : "fresh pairing")"),
        ]
        if !common { return out + fail("no common authentication algorithm") }
        if let rec = record { out.append(request(5102, rec.ediv + rec.rand)) }
        return out
    }

    private func onStkBegin(_ m: GFDIMessage) -> [Output] {
        guard m.payload.count >= 6 else { return [.send(m.ack(status: 5)), .log("5103 too short")] }
        var r = ByteReader(m.payload); _ = r.u8()
        let timeout = Int(r.u16()); _ = r.u16()
        let mode = r.u8()
        let ack: Output = .send(m.ack(extra: [0, [0, 1, 2].contains(mode) ? 0xFF : mode]))
        switch mode {
        case 1:
            passkey = justWorks
            return [ack, .log("5103 STK begin: just-works")] + startExchange()
        case 0:
            return [ack, .log("5103 STK begin: passkey shown on the watch"), .needPasskey(timeoutSeconds: timeout == 0 ? 30 : timeout)]
        default:
            return [ack] + fail("unsupported passkey mode \(mode)")
        }
    }

    /// Called by the UI with the number the watch displays (visible-passkey mode).
    public func providePasskey(_ decimal: String) -> [Output] {
        guard let pk = Self.passkey(fromDecimal: decimal) else { return fail("passkey must be a number") }
        passkey = pk
        return startExchange()
    }

    private func startExchange() -> [Output] {
        guard let pk = passkey else { return fail("no passkey") }
        guard let mac else { waitingForMAC = true; return [.log("waiting for the watch's Bluetooth address…")] }
        hostRandom = random(16)
        guard let c = Self.confirm(mac: mac, passkey: pk, random: hostRandom) else { return fail("bad Bluetooth address \(mac)") }
        return [request(5104, c), .log("sent confirm (5104)")]
    }

    private func receiveAck(_ m: GFDIMessage) -> [Output] {
        guard m.payload.count >= 3 else { return [] }
        let orig = UInt16(m.payload[0]) | UInt16(m.payload[1]) << 8
        guard pending.remove(orig) != nil else { return [] }
        let status = m.payload[2]
        let data = Array(m.payload.dropFirst(3))
        guard status == 0 else { return fail("watch rejected \(orig) with status \(status)") }
        switch orig {
        case 5104:
            guard data.count >= 17, data[0] == 0 else { return fail("5104 reply invalid") }
            deviceConfirm = Array(data[1..<17])
            return [request(5105, hostRandom), .log("got watch confirm; sent random (5105)")]
        case 5105:
            guard let pk = passkey, let mac else { return fail("lost passkey") }
            if data.first == 2 { return [.log("watch rejected our confirm (wrong address or passkey?)")] + fail("confirm rejected by watch") }
            guard data.count >= 17, data[0] == 0 else { return fail("5105 reply invalid") }
            let devRandom = Array(data[1..<17])
            let ok = Self.confirm(mac: mac, passkey: pk, random: devRandom) == deviceConfirm
            if ok { stk = Self.shortTermKey(passkey: pk, hostRandom: hostRandom, deviceRandom: devRandom) }
            var out: [Output] = [request(5106, [ok ? 0 : 1]), .log(ok ? "watch confirm verified; STK derived" : "watch confirm MISMATCH")]
            if !ok { out += fail("watch confirm mismatch") }
            return out
        case 5106: return [.log("STK status acknowledged")]
        case 5102:
            if data.first == 0 { return [.log("5102 key reconnect accepted")] }
            record = nil
            return [.log("5102 rejected; restarting fresh authentication"), request(5101, [0, 1, 0, 0, 0])]
        case 5101:
            return [.log("5101 restart acknowledged")]
        default: return []
        }
    }

    private func onLtk(_ m: GFDIMessage) -> [Output] {
        guard let stk, m.payload.count >= 33 else { return [.send(m.ack(extra: [1])), .log("5107 without STK")] + fail("5107 unexpected") }
        let plain = XXTEA.decrypt(Array(m.payload[1..<33]), key: stk)
        let rec = PairingRecord(ltk: Array(plain[0..<16]), ediv: Array(plain[16..<18]), rand: Array(plain[18..<26]))
        record = rec
        return [.send(m.ack(extra: [0])), .saveRecord(rec), .log("5107 long-term key received and saved")]
    }

    private func onSKD(_ m: GFDIMessage) -> [Output] {
        guard let rec = record, m.payload.count >= 8 else { return [.send(m.ack(extra: [1])), .log("5108 without LTK")] + fail("5108 unexpected") }
        let dev = Array(m.payload[0..<8]), host = random(8)
        sessionKey = XXTEA.encrypt(dev + host, key: rec.ltk)
        return [.send(m.ack(extra: [0] + host)), .log("5108 session key derived")]
    }

    private func onVerification(_ m: GFDIMessage) -> [Output] {
        guard let key = sessionKey else { return [.send(m.ack(extra: [1])), .log("5109 without session key")] + fail("5109 unexpected") }
        guard m.payload.count >= 25 else { return [.send(m.ack(extra: [2])), .log("5109 too short")] + fail("5109 too short") }
        let plain = XXTEA.decrypt(Array(m.payload[1..<25]), key: key)
        let ok = Array(plain[0..<16]) == key
        var out: [Output] = [.send(m.ack(extra: [ok ? 0 : 2])), .log("5109 session verification \(ok ? "matched" : "MISMATCH")")]
        if !ok { out += fail("session verification mismatch") }
        return out
    }

    private func onSecureSession(_ m: GFDIMessage) -> [Output] {
        guard let key = sessionKey, m.payload.count >= 16 else { return [.send(m.ack(status: 5))] + fail("5111 unexpected") }
        let plain = XXTEA.decrypt(Array(m.payload[0..<16]), key: key)
        let deviceIV = Array(plain[8..<12])
        let hostIV = random(4)
        var reply = [UInt8](repeating: 0, count: 16)
        reply[0] = plain[0]
        reply.replaceSubrange(8..<12, with: hostIV)
        reply.replaceSubrange(12..<16, with: random(4))
        let ack = m.ack(extra: XXTEA.encrypt(reply, key: key))
        isEstablished = true
        return [.send(ack), .established(SecureSession(key: key, hostIV: hostIV, deviceIV: deviceIV)), .log("5111 secure session established")]
    }
}
