import Foundation

/// Consistent Overhead Byte Stuffing. Garmin's V2 BLE link frames each GFDI packet as
/// `00 <cobs(packet)> 00`.
public enum COBS {
    public static func encode(_ input: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0]
        var codeIndex = 0
        var code: UInt8 = 1
        for b in input {
            if b == 0 {
                out[codeIndex] = code
                codeIndex = out.count
                out.append(0)
                code = 1
            } else {
                out.append(b)
                code += 1
                if code == 0xFF {
                    out[codeIndex] = code
                    codeIndex = out.count
                    out.append(0)
                    code = 1
                }
            }
        }
        out[codeIndex] = code
        return out
    }

    public static func decode(_ input: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = []
        var i = 0
        while i < input.count {
            let code = Int(input[i])
            if code == 0 { return nil }
            i += 1
            let end = i + code - 1
            if end > input.count { return nil }
            out.append(contentsOf: input[i..<end])
            i = end
            if code < 0xFF && i < input.count { out.append(0) }
        }
        return out
    }
}
