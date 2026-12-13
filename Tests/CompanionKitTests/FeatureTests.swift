import XCTest
@testable import CompanionKit

final class FeatureTests: XCTestCase {
    func testMusicMessages() {
        XCTAssertEqual(MusicProtocol.command(from: GFDIMessage(.musicControl, [1])), .next)
        let q = GFDIMessage(.musicCapabilities, [0x7F], txn: nil)
        let r = MusicProtocol.capabilitiesReply(to: q, supports: [.togglePlayPause, .next, .previous])
        XCTAssertEqual(r.payload, [0xB2, 0x13, 0, 3, 0, 1, 2])           // orig 5042, ACK, count, commands
        let u = MusicProtocol.entityUpdate([(.trackTitle, "Hi"), (.playbackInfo, "1,1.0,3.000")])
        XCTAssertEqual(Array(u.payload.prefix(6)), [5, 2, 2, 0, 0x48, 0x69])
        XCTAssertEqual(MusicProtocol.playbackInfo(playing: true, position: 12.5), "1,1.0,12.500")
    }

    func testWeatherRoundTripsThroughFitParser() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cur = WeatherSnapshot.Current(tempC: 7, feelsLikeC: 5, lowC: 2, highC: 9, dewPointC: 3, condition: .rain,
                                          windDirection: 180, windSpeedMS: 3.5, humidity: 80, precipProbability: 60)
        let hours = (0..<3).map { WeatherSnapshot.Hour(time: now.addingTimeInterval(Double($0) * 3600), tempC: 7 + $0, condition: .cloudy,
                                                      windDirection: 90, windSpeedMS: 2, precipProbability: 10, humidity: 70, uvIndex: 1.5) }
        let days = (0..<3).map { WeatherSnapshot.Day(date: now.addingTimeInterval(Double($0) * 86400), lowC: -1 + $0, highC: 8, condition: .snow, precipProbability: 40) }
        let w = WeatherSnapshot(place: "Vienna", timestamp: now, current: cur, hourly: hours, daily: days)
        let def = WeatherFIT.definitionMessage(), data = WeatherFIT.dataMessage(w)
        XCTAssertEqual(def.type, 5011); XCTAssertEqual(data.type, 5012)

        // Wrap in a FIT file header so the independent FIT parser can read both messages back.
        let body = def.payload + data.payload
        var f: [UInt8] = [12, 0x20, 0, 0] + [UInt8(body.count & 0xFF), UInt8(body.count >> 8), 0, 0] + Array(".FIT".utf8)
        f += body + [0, 0]
        let msgs = FitParser.parse(f).filter { $0.globalNumber == 128 }
        XCTAssertEqual(msgs.count, 1 + 3 + 3)                       // today + hourly + daily
        XCTAssertEqual(msgs[0].fields[1], 7)                        // temperature
        XCTAssertEqual(msgs[0].fields[2], Int64(FitWeatherCondition.rain.rawValue))
        XCTAssertEqual(msgs[0].fields[4], 1043)                     // 3.5 m/s × 298
        XCTAssertEqual(msgs[1].fields[0], 1)                        // hourly report
        XCTAssertEqual(msgs[1].fields[1], 7); XCTAssertEqual(msgs[2].fields[1], 8)
        XCTAssertEqual(msgs[4].fields[0], 2)                        // daily report
        XCTAssertEqual(msgs[4].fields[14], -1)                      // low temperature
        XCTAssertEqual(FitWeatherCondition(wmo: 63), .rain)
    }

    func testReadiness() {
        let great = Readiness.compute(.init(asleepMinutes: 480, deepMinutes: 100, remMinutes: 100, awakeMinutes: 10,
                                            restingHR: 50, baselineRestingHR: 54, averageStress: 20))!
        XCTAssertGreaterThanOrEqual(great.score, 90); XCTAssertEqual(great.label, "Primed")
        let poor = Readiness.compute(.init(asleepMinutes: 240, deepMinutes: 20, remMinutes: 20, awakeMinutes: 90,
                                           restingHR: 66, baselineRestingHR: 54, averageStress: 70))!
        XCTAssertLessThan(poor.score, 40)
        let partial = Readiness.compute(.init(asleepMinutes: 480))!      // only one component: weights renormalise
        XCTAssertEqual(partial.score, 100)
        XCTAssertNil(Readiness.compute(.init()))
    }
}

final class WeatherLocationTests: XCTestCase {
    private func fit(_ w: WeatherSnapshot) -> [FitMessage] {
        let body = WeatherFIT.definitionMessage().payload + WeatherFIT.dataMessage(w).payload
        var f: [UInt8] = [12, 0x20, 0, 0] + [UInt8(body.count & 0xFF), UInt8(body.count >> 8), 0, 0] + Array(".FIT".utf8)
        f += body + [0, 0]
        return FitParser.parse(f).filter { $0.globalNumber == 128 }
    }

    func testObservedLocationIsEncodedAsSemicircles() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cur = WeatherSnapshot.Current(tempC: 3, feelsLikeC: 1, lowC: 0, highC: 5, dewPointC: 0, condition: .clear, windDirection: 90,
                                          windSpeedMS: 2, humidity: 70, precipProbability: 10)
        let with = WeatherSnapshot(place: "Test", timestamp: now, current: cur, hourly: [], daily: [], latitude: 47.0, longitude: 11.0)
        let today = fit(with).first { $0.fields[0] == 0 }
        XCTAssertEqual(today?.fields[10], Int64((47.0 * 2_147_483_648.0 / 180.0).rounded()))
        XCTAssertEqual(today?.fields[11], Int64((11.0 * 2_147_483_648.0 / 180.0).rounded()))
        let without = WeatherSnapshot(place: "Test", timestamp: now, current: cur, hourly: [], daily: [])
        XCTAssertNil(fit(without).first { $0.fields[0] == 0 }?.fields[10], "no location stays invalid")
    }
}
