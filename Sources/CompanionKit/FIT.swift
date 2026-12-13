import Foundation

public struct FitMessage {
    public var globalNumber: UInt16
    public var fields: [UInt8: Int64]
    public var text: [UInt8: String] = [:]
}

/// Minimal FIT decoder: handles definition/data/compressed-timestamp records, integer fields only.
public enum FitParser {
    private struct FieldDef { var num: UInt8; var size: Int; var base: UInt8 }
    private struct Def { var global: UInt16; var bigEndian: Bool; var fields: [FieldDef]; var devBytes: Int }

    public static func parse(_ data: [UInt8]) -> [FitMessage] {
        guard data.count >= 12 else { return [] }
        let headerSize = Int(data[0])
        guard headerSize >= 12, data.count >= headerSize, Array(data[8..<12]) == Array(".FIT".utf8) else { return [] }
        let dataSize = Int(UInt32(data[4]) | UInt32(data[5]) << 8 | UInt32(data[6]) << 16 | UInt32(data[7]) << 24)
        let end = min(data.count, headerSize + dataSize)
        var pos = headerSize
        var defs: [UInt8: Def] = [:]
        var out: [FitMessage] = []
        var lastTimestamp: UInt32 = 0

        while pos < end {
            let h = data[pos]; pos += 1
            if h & 0x80 != 0 { // compressed timestamp header, data message
                let local = (h >> 5) & 0x03
                let offset = UInt32(h & 0x1F)
                guard let d = defs[local], pos + d.fields.reduce(0, { $0 + $1.size }) + d.devBytes <= end else { break }
                lastTimestamp = (lastTimestamp & ~0x1F) + offset + (offset < (lastTimestamp & 0x1F) ? 0x20 : 0)
                var m = readData(d, data, &pos)
                m.fields[253] = Int64(lastTimestamp)
                out.append(m)
            } else if h & 0x40 != 0 { // definition
                let local = h & 0x0F
                guard pos + 5 <= end else { break }
                pos += 1
                let big = data[pos] == 1; pos += 1
                let g = big ? UInt16(data[pos]) << 8 | UInt16(data[pos + 1]) : UInt16(data[pos + 1]) << 8 | UInt16(data[pos])
                pos += 2
                let n = Int(data[pos]); pos += 1
                guard pos + n * 3 <= end else { break }
                var fs: [FieldDef] = []
                for _ in 0..<n { fs.append(.init(num: data[pos], size: Int(data[pos + 1]), base: data[pos + 2])); pos += 3 }
                var dev = 0
                if h & 0x20 != 0 {
                    guard pos < end else { break }
                    let dn = Int(data[pos]); pos += 1
                    guard pos + dn * 3 <= end else { break }
                    for i in 0..<dn { dev += Int(data[pos + i * 3 + 1]) }
                    pos += dn * 3
                }
                defs[local] = Def(global: g, bigEndian: big, fields: fs, devBytes: dev)
            } else { // normal data
                guard let d = defs[h & 0x0F], pos + d.fields.reduce(0, { $0 + $1.size }) + d.devBytes <= end else { break }
                let m = readData(d, data, &pos)
                if let ts = m.fields[253] { lastTimestamp = UInt32(truncatingIfNeeded: ts) }
                out.append(m)
            }
        }
        return out
    }

    private static func readData(_ d: Def, _ data: [UInt8], _ pos: inout Int) -> FitMessage {
        var fields: [UInt8: Int64] = [:]
        var text: [UInt8: String] = [:]
        for f in d.fields {
            let raw = Array(data[pos..<(pos + f.size)]); pos += f.size
            if f.base & 0x1F == 7 { // string: NUL-terminated UTF-8
                let bytes = raw.prefix { $0 != 0 }
                if !bytes.isEmpty { text[f.num] = String(decoding: bytes, as: UTF8.self) }
                continue
            }
            let elem = elementSize(f.base) ?? f.size
            guard elem <= 8, f.size >= elem, [1, 2, 4, 8].contains(elem) else { continue }
            let b = d.bigEndian ? Array(raw[0..<elem]) : Array(raw[0..<elem].reversed())
            var v: UInt64 = 0
            for x in b { v = v << 8 | UInt64(x) }
            let signed = [0x01, 0x83, 0x85, 0x8E].contains(f.base)
            // FIT "invalid" sentinels: all ones for unsigned/enum types, 0x7F… for signed types.
            let allOnes: UInt64 = elem == 8 ? UInt64.max : (UInt64(1) << UInt64(elem * 8)) - 1
            if v == (signed ? allOnes >> 1 : allOnes) { continue }
            if signed {
                let shift = UInt64(64 - elem * 8)
                fields[f.num] = Int64(bitPattern: v << shift) >> Int64(shift)
            } else { fields[f.num] = Int64(truncatingIfNeeded: v) }
        }
        pos += d.devBytes
        return FitMessage(globalNumber: d.global, fields: fields, text: text)
    }

    private static func elementSize(_ base: UInt8) -> Int? {
        switch base & 0x1F {
        case 0, 1, 2, 10, 13: return 1
        case 3, 4, 11: return 2
        case 5, 6, 12, 8: return 4
        case 14, 15, 16, 9: return 8
        default: return nil // string
        }
    }
}

// MARK: - Health extraction

public struct HeartRateSample: Codable, Hashable, Identifiable { public var id: Date { date }; public var date: Date; public var bpm: Int
    public init(date: Date, bpm: Int) { self.date = date; self.bpm = bpm } }
public enum SleepLevel: Int, Codable { case unmeasurable = 0, awake, light, deep, rem
    public var label: String { ["Unmeasurable", "Awake", "Light", "Deep", "REM"][rawValue] } }
public struct SleepSample: Codable, Hashable, Identifiable { public var id: Date { date }; public var date: Date; public var level: SleepLevel
    public init(date: Date, level: SleepLevel) { self.date = date; self.level = level } }
public struct StressSample: Codable, Hashable, Identifiable { public var id: Date { date }; public var date: Date; public var value: Int
    public init(date: Date, value: Int) { self.date = date; self.value = value } }
public struct StepSample: Codable, Hashable, Identifiable { public var id: Date { date }; public var date: Date; public var cumulative: Int
    public init(date: Date, cumulative: Int) { self.date = date; self.cumulative = cumulative } }

public struct ValueSample: Codable, Hashable, Identifiable {
    public var id: Date { date }
    public var date: Date
    public var value: Double
    public init(date: Date, value: Double) { self.date = date; self.value = value }
}

/// Names of the extra metric series in `HealthBatch.metrics`.
public enum Metric {
    public static let spo2 = "spo2", respiration = "respiration", hrv = "hrv", bodyBattery = "bodyBattery"
    public static let steps = "steps", calories = "calories", distance = "distance", moderateMinutes = "moderateMinutes", vigorousMinutes = "vigorousMinutes"
}

public struct HealthBatch: Codable {
    public var heartRate: [HeartRateSample] = []
    public var sleep: [SleepSample] = []
    public var stress: [StressSample] = []
    public var steps: [StepSample] = []
    public var sleepScores: [Date: Int] = [:]
    /// SpO2 %, respiration breaths/min, HRV ms, body battery 0–100, and cumulative-per-day calories / distance (m) / intensity minutes.
    public var metrics: [String: [ValueSample]] = [:]
    public init() {}

    private enum CodingKeys: String, CodingKey { case heartRate, sleep, stress, steps, sleepScores, metrics }
    public init(from d: Decoder) throws {   // tolerant: files written by older versions lack newer keys
        let c = try d.container(keyedBy: CodingKeys.self)
        heartRate = try c.decodeIfPresent([HeartRateSample].self, forKey: .heartRate) ?? []
        sleep = try c.decodeIfPresent([SleepSample].self, forKey: .sleep) ?? []
        stress = try c.decodeIfPresent([StressSample].self, forKey: .stress) ?? []
        steps = try c.decodeIfPresent([StepSample].self, forKey: .steps) ?? []
        sleepScores = try c.decodeIfPresent([Date: Int].self, forKey: .sleepScores) ?? [:]
        metrics = try c.decodeIfPresent([String: [ValueSample]].self, forKey: .metrics) ?? [:]
    }
}

public enum HealthExtractor {
    public static func extract(_ messages: [FitMessage]) -> HealthBatch {
        var batch = HealthBatch()
        var lastFull: UInt32 = 0
        for m in messages {
            switch m.globalNumber {
            case 55: // monitoring
                if let ts = m.fields[253] { lastFull = UInt32(ts) }
                var ts: UInt32? = m.fields[253].map { UInt32($0) }
                if ts == nil, let t16 = m.fields[26], lastFull != 0 {
                    let delta = (UInt32(t16) &- (lastFull & 0xFFFF)) & 0xFFFF
                    ts = lastFull &+ delta; lastFull = ts!
                }
                guard let t = ts else { continue }
                let when = GarminTime.toDate(t)
                if let hr = m.fields[27], hr > 0, hr < 255 { batch.heartRate.append(.init(date: when, bpm: Int(hr))) }
                if let s = m.fields[3] { batch.steps.append(.init(date: when, cumulative: Int(s))) }
                func add(_ key: String, _ field: UInt8, scale: Double = 1) {
                    if let v = m.fields[field] { batch.metrics[key, default: []].append(.init(date: when, value: Double(v) / scale)) }
                }
                add(Metric.distance, 2, scale: 100); add(Metric.calories, 19)
                add(Metric.moderateMinutes, 33); add(Metric.vigorousMinutes, 34)
                // The same counters again, kept apart by activity type so a day's total can be summed (see DailyTotals).
                let type = Int(m.fields[5] ?? m.fields[24].map { $0 & 0x1F } ?? 255)
                for (key, field) in [(Metric.steps, UInt8(3)), (Metric.calories, 19), (Metric.moderateMinutes, 33), (Metric.vigorousMinutes, 34)] {
                    add("\(key).t\(type)", field)
                }
            case 227: // stress_level (+ body energy / body battery)
                if let t = m.fields[1] {
                    let when = GarminTime.toDate(UInt32(truncatingIfNeeded: t))
                    if let v = m.fields[0], v >= 0 { batch.stress.append(.init(date: when, value: Int(v))) }
                    if let b = m.fields[3], b >= 0, b <= 100 { batch.metrics[Metric.bodyBattery, default: []].append(.init(date: when, value: Double(b))) }
                }
            case 269: // spo2
                if let t = m.fields[253], let v = m.fields[0], v > 0, v <= 100 {
                    batch.metrics[Metric.spo2, default: []].append(.init(date: GarminTime.toDate(UInt32(truncatingIfNeeded: t)), value: Double(v)))
                }
            case 297: // respiration_rate (breaths/min × 100)
                if let t = m.fields[253], let v = m.fields[0], v > 0 {
                    batch.metrics[Metric.respiration, default: []].append(.init(date: GarminTime.toDate(UInt32(truncatingIfNeeded: t)), value: Double(v) / 100))
                }
            case 371: // hrv_value (ms × 128)
                if let t = m.fields[253], let v = m.fields[0], v > 0 {
                    batch.metrics[Metric.hrv, default: []].append(.init(date: GarminTime.toDate(UInt32(truncatingIfNeeded: t)), value: Double(v) / 128))
                }
            case 275: // sleep_level
                if let t = m.fields[253], let l = m.fields[0], let lvl = SleepLevel(rawValue: Int(l)) {
                    batch.sleep.append(.init(date: GarminTime.toDate(UInt32(t)), level: lvl))
                }
            case 346: // sleep_assessment
                if let t = m.fields[253], let s = m.fields[0] { batch.sleepScores[GarminTime.toDate(UInt32(t))] = Int(s) }
            default: break
            }
        }
        return batch
    }
}
