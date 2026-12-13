import Foundation

/// XXTEA (Corrected Block TEA) with 32-bit little-endian words and a 16-byte key, as used by Garmin's
/// GFDI authentication. Data length must be a multiple of 4 and at least 8 bytes.
public enum XXTEA {
    private static let delta: UInt32 = 0x9E37_79B9

    private static func words(_ b: [UInt8]) -> [UInt32] {
        stride(from: 0, to: b.count - b.count % 4, by: 4).map {
            UInt32(b[$0]) | UInt32(b[$0 + 1]) << 8 | UInt32(b[$0 + 2]) << 16 | UInt32(b[$0 + 3]) << 24
        }
    }
    private static func bytes(_ w: [UInt32]) -> [UInt8] {
        w.flatMap { [UInt8($0 & 0xFF), UInt8(($0 >> 8) & 0xFF), UInt8(($0 >> 16) & 0xFF), UInt8($0 >> 24)] }
    }
    @inline(__always)
    private static func mx(_ sum: UInt32, _ y: UInt32, _ z: UInt32, _ p: Int, _ e: Int, _ k: [UInt32]) -> UInt32 {
        (((z >> 5) ^ (y << 2)) &+ ((y >> 3) ^ (z << 4))) ^ ((sum ^ y) &+ (k[(p & 3) ^ e] ^ z))
    }

    public static func encrypt(_ data: [UInt8], key: [UInt8]) -> [UInt8] {
        precondition(key.count == 16 && data.count % 4 == 0 && data.count >= 8, "bad XXTEA input")
        var v = words(data); let k = words(key); let n = v.count
        var rounds = 6 + 52 / n, sum: UInt32 = 0, z = v[n - 1], y: UInt32
        while rounds > 0 {
            sum = sum &+ delta
            let e = Int((sum >> 2) & 3)
            for p in 0..<(n - 1) { y = v[p + 1]; v[p] = v[p] &+ mx(sum, y, z, p, e, k); z = v[p] }
            y = v[0]; v[n - 1] = v[n - 1] &+ mx(sum, y, z, n - 1, e, k); z = v[n - 1]
            rounds -= 1
        }
        return bytes(v)
    }

    public static func decrypt(_ data: [UInt8], key: [UInt8]) -> [UInt8] {
        precondition(key.count == 16 && data.count % 4 == 0 && data.count >= 8, "bad XXTEA input")
        var v = words(data); let k = words(key); let n = v.count
        let rounds = 6 + 52 / n
        var sum = UInt32(truncatingIfNeeded: UInt64(rounds) &* UInt64(delta)), y = v[0], z: UInt32
        while sum != 0 {
            let e = Int((sum >> 2) & 3)
            for p in stride(from: n - 1, to: 0, by: -1) { z = v[p - 1]; v[p] = v[p] &- mx(sum, y, z, p, e, k); y = v[p] }
            z = v[n - 1]; v[0] = v[0] &- mx(sum, y, z, 0, e, k); y = v[0]
            sum = sum &- delta
        }
        return bytes(v)
    }
}
