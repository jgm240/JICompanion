import Foundation

/// Little-endian byte writer.
public struct ByteWriter {
    public private(set) var bytes: [UInt8] = []
    public init() {}
    public mutating func u8(_ v: UInt8) { bytes.append(v) }
    public mutating func u16(_ v: UInt16) { bytes += [UInt8(v & 0xFF), UInt8(v >> 8)] }
    public mutating func u32(_ v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
    public mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
    public mutating func u64(_ v: UInt64) { for s in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8((v >> UInt64(s)) & 0xFF)) } }
    public mutating func raw(_ b: [UInt8]) { bytes += b }
    /// Length-prefixed UTF-8 string (u8 length).
    public mutating func string(_ s: String) { let d = Array(s.utf8.prefix(255)); u8(UInt8(d.count)); bytes += d }
}

/// Little-endian byte reader; returns nil/zero past the end instead of trapping.
public struct ByteReader {
    public let bytes: [UInt8]
    public private(set) var pos = 0
    public init(_ b: [UInt8]) { bytes = b }
    public var remaining: Int { bytes.count - pos }
    public mutating func u8() -> UInt8 { guard pos < bytes.count else { return 0 }; defer { pos += 1 }; return bytes[pos] }
    public mutating func u16() -> UInt16 { UInt16(u8()) | UInt16(u8()) << 8 }
    public mutating func u32() -> UInt32 { UInt32(u16()) | UInt32(u16()) << 16 }
    public mutating func i32() -> Int32 { Int32(bitPattern: u32()) }
    public mutating func u64() -> UInt64 { UInt64(u32()) | UInt64(u32()) << 32 }
    public mutating func take(_ n: Int) -> [UInt8] {
        let e = min(bytes.count, pos + n); defer { pos = e }; return Array(bytes[pos..<e])
    }
    public mutating func string() -> String { let n = Int(u8()); return String(decoding: take(n), as: UTF8.self) }
    public mutating func rest() -> [UInt8] { take(remaining) }
}
