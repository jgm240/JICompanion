import Foundation

/// Writes FIT files (big-endian records, 14-byte header), the same layout Gadgetbridge sends to Garmin watches.
public struct FitWriter {
    public struct Field { public var num: UInt8; public var size: UInt8; public var base: UInt8
        public init(_ num: UInt8, _ size: UInt8, _ base: UInt8) { self.num = num; self.size = size; self.base = base } }

    // FIT base types
    public static let enum8: UInt8 = 0x00, sint8: UInt8 = 0x01, uint8: UInt8 = 0x02, sint16: UInt8 = 0x83, uint16: UInt8 = 0x84
    public static let sint32: UInt8 = 0x85, uint32: UInt8 = 0x86, string: UInt8 = 0x07, uint32z: UInt8 = 0x8C

    private var body: [UInt8] = []
    public init() {}

    public mutating func define(local: UInt8, global: UInt16, _ fields: [Field]) {
        body += [0x40 | local, 0, 1, UInt8(global >> 8), UInt8(global & 0xFF), UInt8(fields.count)]
        for f in fields { body += [f.num, f.size, f.base] }
    }
    public mutating func record(local: UInt8, _ values: [UInt8]...) { body.append(local); values.forEach { body += $0 } }

    // big-endian value encoders
    public static func u8(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v)] }
    public static func u16(_ v: Int) -> [UInt8] { let x = UInt16(truncatingIfNeeded: v); return [UInt8(x >> 8), UInt8(x & 0xFF)] }
    public static func u32(_ v: Int) -> [UInt8] { let x = UInt32(truncatingIfNeeded: v); return [UInt8(x >> 24), UInt8((x >> 16) & 0xFF), UInt8((x >> 8) & 0xFF), UInt8(x & 0xFF)] }
    public static func s32(_ v: Int) -> [UInt8] { u32(Int(UInt32(bitPattern: Int32(truncatingIfNeeded: v)))) }
    public static func str(_ s: String, size: Int) -> [UInt8] { var b = Array(s.utf8.prefix(size - 1)); b += [UInt8](repeating: 0, count: size - b.count); return b }
    public static func semicircles(_ degrees: Double) -> Int { Int((degrees * 2_147_483_648.0 / 180.0).rounded()) }

    /// Header + records + CRC. As in Gadgetbridge, the trailing CRC covers the data records.
    public func finish() -> [UInt8] {
        var h: [UInt8] = [14, 0x20, 0x54, 0x08]                     // size, protocol 2.0, profile 21.40 (LE)
        let n = UInt32(body.count)
        h += [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8(n >> 24)] + Array(".FIT".utf8)
        let hc = CRC16.compute(h)
        h += [UInt8(hc & 0xFF), UInt8(hc >> 8)]
        let c = CRC16.compute(body)
        return h + body + [UInt8(c & 0xFF), UInt8(c >> 8)]
    }
}
