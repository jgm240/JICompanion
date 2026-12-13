import Foundation

/// Outer encryption used after the 5111 handshake step.
///  outbound: `len u16 | XXTEA(counter u32 | hostIV 4B | inner GFDI frame | zero pad to 4)`, then COBS
///  inbound:  the same with the device IV; the inner frame length sits at decrypted offset 8.
public final class SecureSession {
    public let key: [UInt8]
    public let hostIV: [UInt8]
    public let deviceIV: [UInt8]
    private var counter: UInt32 = 0
    private var lastInbound: UInt32 = 0
    private var seenInbound = false

    public init(key: [UInt8], hostIV: [UInt8], deviceIV: [UInt8]) { self.key = key; self.hostIV = hostIV; self.deviceIV = deviceIV }

    public func wrap(_ inner: [UInt8]) -> [UInt8] {
        var w = ByteWriter()
        w.u32(counter); counter &+= 1
        w.raw(hostIV); w.raw(inner)
        w.raw([UInt8](repeating: 0, count: 4 - (w.bytes.count % 4)))   // always pads, even when aligned
        let cipher = XXTEA.encrypt(w.bytes, key: key)
        var out = ByteWriter(); out.u16(UInt16(cipher.count + 2)); out.raw(cipher)
        return out.bytes
    }

    public func unwrap(_ outer: [UInt8]) -> [UInt8]? {
        guard outer.count >= 10, Int(outer[0]) | Int(outer[1]) << 8 == outer.count else { return nil }
        let cipher = Array(outer[2...])
        guard cipher.count % 4 == 0 else { return nil }
        let body = XXTEA.decrypt(cipher, key: key)
        guard body.count >= 14 else { return nil }
        var r = ByteReader(body)
        let ctr = r.u32()
        if seenInbound, ctr < lastInbound { return nil }
        guard Array(body[4..<8]) == deviceIV else { return nil }
        let innerLen = Int(body[8]) | Int(body[9]) << 8
        guard innerLen >= 6, 8 + innerLen <= body.count else { return nil }
        lastInbound = ctr; seenInbound = true
        return Array(body[8..<(8 + innerLen)])
    }
}
