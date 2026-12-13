import Foundation

/// Garmin weather conditions as used by the watch's `weather` FIT message (global 128).
public enum FitWeatherCondition: UInt8 {
    case clear = 0, partlyCloudy, mostlyCloudy, rain, snow, windy, thunderstorms, wintryMix, fog
    case hazy = 11, hail, scatteredShowers, scatteredThunderstorms
    case lightRain = 16, heavyRain, lightSnow, heavySnow, lightRainSnow, heavyRainSnow, cloudy

    /// From WMO weather interpretation codes (as returned by Open-Meteo).
    public init(wmo code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .partlyCloudy
        case 3: self = .cloudy
        case 45, 48: self = .fog
        case 51, 53, 61: self = .lightRain
        case 55, 63, 81: self = .rain
        case 65, 82: self = .heavyRain
        case 56, 57, 66, 67: self = .wintryMix
        case 71, 85: self = .lightSnow
        case 73, 77: self = .snow
        case 75, 86: self = .heavySnow
        case 80: self = .scatteredShowers
        case 95, 96, 99: self = .thunderstorms
        default: self = .partlyCloudy
        }
    }
}

public struct WeatherSnapshot: Equatable {
    public struct Current: Equatable {
        public var tempC: Int, feelsLikeC: Int, lowC: Int, highC: Int, dewPointC: Int
        public var condition: FitWeatherCondition
        public var windDirection: Int, windSpeedMS: Double, humidity: Int, precipProbability: Int
        public init(tempC: Int, feelsLikeC: Int, lowC: Int, highC: Int, dewPointC: Int, condition: FitWeatherCondition,
                    windDirection: Int, windSpeedMS: Double, humidity: Int, precipProbability: Int) {
            self.tempC = tempC; self.feelsLikeC = feelsLikeC; self.lowC = lowC; self.highC = highC; self.dewPointC = dewPointC
            self.condition = condition; self.windDirection = windDirection; self.windSpeedMS = windSpeedMS
            self.humidity = humidity; self.precipProbability = precipProbability
        }
    }
    public struct Hour: Equatable {
        public var time: Date, tempC: Int, condition: FitWeatherCondition
        public var windDirection: Int, windSpeedMS: Double, precipProbability: Int, humidity: Int, uvIndex: Float
        public init(time: Date, tempC: Int, condition: FitWeatherCondition, windDirection: Int, windSpeedMS: Double,
                    precipProbability: Int, humidity: Int, uvIndex: Float) {
            self.time = time; self.tempC = tempC; self.condition = condition; self.windDirection = windDirection
            self.windSpeedMS = windSpeedMS; self.precipProbability = precipProbability; self.humidity = humidity; self.uvIndex = uvIndex
        }
    }
    public struct Day: Equatable {
        public var date: Date, lowC: Int, highC: Int, condition: FitWeatherCondition, precipProbability: Int
        public init(date: Date, lowC: Int, highC: Int, condition: FitWeatherCondition, precipProbability: Int) {
            self.date = date; self.lowC = lowC; self.highC = highC; self.condition = condition; self.precipProbability = precipProbability
        }
    }
    public var place: String
    public var timestamp: Date
    public var current: Current
    public var hourly: [Hour]
    public var daily: [Day]
    /// Where the observation is from (degrees). The watch uses it to check the data is for its location.
    public var latitude: Double?, longitude: Double?
    public init(place: String, timestamp: Date, current: Current, hourly: [Hour], daily: [Day], latitude: Double? = nil, longitude: Double? = nil) {
        self.place = place; self.timestamp = timestamp; self.current = current; self.hourly = hourly; self.daily = daily
        self.latitude = latitude; self.longitude = longitude
    }
}

/// Weather is delivered to the watch as FIT definition (5011) + data (5012) messages, big-endian,
/// using the local message numbers Gadgetbridge uses (6 = today, 9 = hourly, 10 = daily).
public enum WeatherFIT {
    private enum T { case enum8, sint8, uint8, uint16, sint32, uint32, float32, string15
        var size: UInt8 { switch self { case .enum8, .sint8, .uint8: 1; case .uint16: 2; case .sint32, .uint32, .float32: 4; case .string15: 15 } }
        var base: UInt8 { switch self { case .enum8: 0x00; case .sint8: 0x01; case .uint8: 0x02; case .uint16: 0x84
            case .sint32: 0x85; case .uint32: 0x86; case .float32: 0x88; case .string15: 0x07 } }
    }
    private static let fieldTypes: [UInt8: T] = [
        0: .enum8, 1: .sint8, 2: .enum8, 3: .uint16, 4: .uint16, 5: .uint8, 6: .sint8, 7: .uint8, 8: .string15,
        9: .uint32, 10: .sint32, 11: .sint32, 12: .enum8, 13: .sint8, 14: .sint8, 15: .sint8, 16: .float32, 17: .enum8, 253: .uint32,
    ]
    private static let layouts: [(local: UInt8, fields: [UInt8])] = [
        (6, [0, 253, 9, 1, 14, 13, 2, 3, 5, 4, 6, 7, 10, 11, 17, 15, 8]),   // today
        (9, [0, 253, 1, 2, 3, 4, 5, 6, 7, 15, 16, 17]),                     // hourly
        (10, [0, 253, 14, 13, 2, 5, 12, 17]),                               // daily
    ]

    public static func definitionMessage() -> GFDIMessage {
        var w = ByteWriter()
        for l in layouts {
            w.u8(0x40 | l.local); w.u8(0); w.u8(1)            // definition, reserved, big-endian
            w.u8(0); w.u8(128)                                // global message 128 (weather), big-endian
            w.u8(UInt8(l.fields.count))
            for f in l.fields { let t = fieldTypes[f]!; w.u8(f); w.u8(t.size); w.u8(t.base) }
        }
        return GFDIMessage(.fitDefinition, w.bytes)
    }

    private struct Record {
        var values: [UInt8: [UInt8]] = [:]
        mutating func set(_ f: UInt8, int v: Int) {
            let t = WeatherFIT.fieldTypes[f]!
            switch t {
            case .enum8, .uint8: values[f] = [UInt8(truncatingIfNeeded: v)]
            case .sint8: values[f] = [UInt8(bitPattern: Int8(clamping: v))]
            case .uint16: let x = UInt16(clamping: v); values[f] = [UInt8(x >> 8), UInt8(x & 0xFF)]
            case .sint32: let x = UInt32(bitPattern: Int32(clamping: v)); values[f] = be(x)
            case .uint32: values[f] = be(UInt32(clamping: v))
            default: break
            }
        }
        mutating func set(_ f: UInt8, float v: Float) { values[f] = be(v.bitPattern) }
        mutating func set(_ f: UInt8, string s: String) {
            var b = Array(s.utf8.prefix(14)); b += [UInt8](repeating: 0, count: 15 - b.count); values[f] = b
        }
        func be(_ x: UInt32) -> [UInt8] { [UInt8(x >> 24), UInt8((x >> 16) & 0xFF), UInt8((x >> 8) & 0xFF), UInt8(x & 0xFF)] }
        func invalid(_ t: T) -> [UInt8] {
            switch t {
            case .enum8, .uint8: return [0xFF]
            case .sint8: return [0x7F]
            case .uint16: return [0xFF, 0xFF]
            case .sint32: return [0x7F, 0xFF, 0xFF, 0xFF]
            case .uint32, .float32: return [0xFF, 0xFF, 0xFF, 0xFF]
            case .string15: return [UInt8](repeating: 0, count: 15)
            }
        }
        func encode(local: UInt8, fields: [UInt8]) -> [UInt8] {
            [local] + fields.flatMap { values[$0] ?? invalid(WeatherFIT.fieldTypes[$0]!) }
        }
    }

    private static func ts(_ d: Date) -> Int { Int(GarminTime.fromDate(d)) }
    private static func dayOfWeek(_ d: Date) -> Int { (Calendar.current.component(.weekday, from: d) + 6) % 7 }   // Sunday = 0
    private static func wind(_ ms: Double) -> Int { Int((ms * 298).rounded()) }

    public static func dataMessage(_ w: WeatherSnapshot, maxHours: Int = 12, maxDays: Int = 4) -> GFDIMessage {
        var out: [UInt8] = []
        let c = w.current
        var today = Record()
        today.set(0, int: 0); today.set(253, int: ts(w.timestamp)); today.set(9, int: ts(w.timestamp))
        today.set(1, int: c.tempC); today.set(14, int: c.lowC); today.set(13, int: c.highC)
        today.set(2, int: Int(c.condition.rawValue)); today.set(3, int: c.windDirection); today.set(5, int: c.precipProbability)
        today.set(4, int: wind(c.windSpeedMS)); today.set(6, int: c.feelsLikeC); today.set(7, int: c.humidity)
        today.set(15, int: c.dewPointC); today.set(8, string: w.place)          // AQI left "invalid"
        if let lat = w.latitude, let lon = w.longitude {                        // FIT positions are semicircles
            today.set(10, int: Int((lat * 2_147_483_648.0 / 180.0).rounded())); today.set(11, int: Int((lon * 2_147_483_648.0 / 180.0).rounded()))
        }
        out += today.encode(local: 6, fields: layouts[0].fields)

        for h in w.hourly.prefix(maxHours) {
            var r = Record()
            r.set(0, int: 1); r.set(253, int: ts(h.time)); r.set(1, int: h.tempC); r.set(2, int: Int(h.condition.rawValue))
            r.set(3, int: h.windDirection); r.set(4, int: wind(h.windSpeedMS)); r.set(5, int: h.precipProbability)
            r.set(6, int: h.tempC); r.set(7, int: h.humidity); r.set(16, float: h.uvIndex)
            out += r.encode(local: 9, fields: layouts[1].fields)
        }

        for (i, d) in w.daily.prefix(maxDays + 1).enumerated() {
            var r = Record()
            r.set(0, int: 2); r.set(253, int: ts(w.timestamp)); r.set(14, int: d.lowC); r.set(13, int: d.highC)
            r.set(2, int: Int(d.condition.rawValue)); r.set(5, int: d.precipProbability); r.set(12, int: dayOfWeek(d.date))
            _ = i
            out += r.encode(local: 10, fields: layouts[2].fields)
        }
        return GFDIMessage(.fitData, out)
    }
}
