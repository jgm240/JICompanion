import Foundation

/// CRC-16/ARC (nibble-table variant used by Garmin GFDI and FIT).
public enum CRC16 {
    private static let table: [UInt16] = [
        0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
        0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400,
    ]

    public static func compute<S: Sequence>(_ bytes: S, seed: UInt16 = 0) -> UInt16 where S.Element == UInt8 {
        var crc = seed
        for b in bytes {
            var tmp = table[Int(crc & 0xF)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ table[Int(b & 0xF)]
            tmp = table[Int(crc & 0xF)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ table[Int((b >> 4) & 0xF)]
        }
        return crc
    }
}
