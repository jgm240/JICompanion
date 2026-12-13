import Foundation
import CoreLocation
import CompanionKit

/// Fetches a forecast for the Mac's location from Open-Meteo (free, no account) and converts it for the watch.
///
/// Privacy: the request contains only your approximate coordinates (rounded to 2 decimals, about 1 km) and
/// no identifiers. The place name comes from Apple's geocoder. Turn the feature off in Settings to stop both.
@MainActor
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var snapshot: WeatherSnapshot?
    @Published private(set) var status = "Not fetched yet"

    private let manager = CLLocationManager()
    private var locationWaiters: [CheckedContinuation<CLLocation?, Never>] = []
    private var fetching = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var isFresh: Bool { snapshot.map { Date().timeIntervalSince($0.timestamp) < 30 * 60 } ?? false }

    /// Returns a fresh snapshot, fetching one if the cached copy is older than 30 minutes.
    func current(forceRefresh: Bool = false) async -> WeatherSnapshot? {
        if isFresh, !forceRefresh { return snapshot }
        guard !fetching else { return snapshot }
        fetching = true; defer { fetching = false }
        guard let loc = await location() else { status = "Location unavailable — allow it in System Settings ▸ Privacy ▸ Location Services"; return snapshot }
        let lat = (loc.coordinate.latitude * 100).rounded() / 100, lon = (loc.coordinate.longitude * 100).rounded() / 100
        do {
            let place = await placeName(for: loc)
            var s = try await fetch(lat: lat, lon: lon, place: place)
            s.latitude = lat; s.longitude = lon
            snapshot = s; status = "Updated \(Date().formatted(date: .omitted, time: .shortened))"
            return s
        } catch {
            status = "Weather fetch failed: \(error.localizedDescription)"
            return snapshot
        }
    }

    // MARK: location

    private func location() async -> CLLocation? {
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        if let l = manager.location, Date().timeIntervalSince(l.timestamp) < 3600 { return l }
        return await withCheckedContinuation { c in
            locationWaiters.append(c)
            manager.requestLocation()
        }
    }

    private func placeName(for loc: CLLocation) async -> String {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(loc)
        return marks?.first?.locality ?? marks?.first?.name ?? "Here"
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        MainActor.assumeIsolated { let w = locationWaiters; locationWaiters = []; w.forEach { $0.resume(returning: locs.last) } }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { let w = locationWaiters; locationWaiters = []; w.forEach { $0.resume(returning: m.location) } }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated { if m.authorizationStatus == .authorizedAlways, !locationWaiters.isEmpty { m.requestLocation() } }
    }

    // MARK: Open-Meteo

    private struct Reply: Decodable {
        struct Current: Decodable { var temperature_2m, apparent_temperature, relative_humidity_2m, wind_speed_10m, wind_direction_10m, dew_point_2m: Double; var weather_code: Int }
        struct Hourly: Decodable { var time: [Int]; var temperature_2m: [Double]; var weather_code: [Int]; var wind_speed_10m, wind_direction_10m: [Double]
            var precipitation_probability: [Int?]; var relative_humidity_2m: [Double]; var uv_index: [Double] }
        struct Daily: Decodable { var time: [Int]; var weather_code: [Int]; var temperature_2m_max, temperature_2m_min: [Double]; var precipitation_probability_max: [Int?] }
        var current: Current; var hourly: Hourly; var daily: Daily
    }

    private func fetch(lat: Double, lon: Double, place: String) async throws -> WeatherSnapshot {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(lat)), .init(name: "longitude", value: String(lon)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,wind_direction_10m,dew_point_2m"),
            .init(name: "hourly", value: "temperature_2m,weather_code,wind_speed_10m,wind_direction_10m,precipitation_probability,relative_humidity_2m,uv_index"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "wind_speed_unit", value: "ms"), .init(name: "timeformat", value: "unixtime"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "6"),
        ]
        let (data, resp) = try await URLSession.shared.data(from: c.url!)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let r = try JSONDecoder().decode(Reply.self, from: data)
        let now = Date()
        let nowTs = Int(now.timeIntervalSince1970)
        let startHour = r.hourly.time.firstIndex { $0 >= nowTs - 1800 } ?? 0
        let i0 = startHour
        let cur = WeatherSnapshot.Current(
            tempC: Int(r.current.temperature_2m.rounded()), feelsLikeC: Int(r.current.apparent_temperature.rounded()),
            lowC: Int(r.daily.temperature_2m_min.first?.rounded() ?? 0), highC: Int(r.daily.temperature_2m_max.first?.rounded() ?? 0),
            dewPointC: Int(r.current.dew_point_2m.rounded()), condition: FitWeatherCondition(wmo: r.current.weather_code),
            windDirection: Int(r.current.wind_direction_10m), windSpeedMS: r.current.wind_speed_10m,
            humidity: Int(r.current.relative_humidity_2m), precipProbability: r.hourly.precipitation_probability[safe: i0].flatMap { $0 } ?? 0)
        let hourly: [WeatherSnapshot.Hour] = (i0..<min(i0 + 12, r.hourly.time.count)).map { i in
            .init(time: Date(timeIntervalSince1970: TimeInterval(r.hourly.time[i])), tempC: Int(r.hourly.temperature_2m[i].rounded()),
                  condition: FitWeatherCondition(wmo: r.hourly.weather_code[i]), windDirection: Int(r.hourly.wind_direction_10m[i]),
                  windSpeedMS: r.hourly.wind_speed_10m[i], precipProbability: r.hourly.precipitation_probability[safe: i].flatMap { $0 } ?? 0,
                  humidity: Int(r.hourly.relative_humidity_2m[i]), uvIndex: Float(r.hourly.uv_index[i]))
        }
        let daily: [WeatherSnapshot.Day] = r.daily.time.indices.map { i in
            .init(date: Date(timeIntervalSince1970: TimeInterval(r.daily.time[i])), lowC: Int(r.daily.temperature_2m_min[i].rounded()),
                  highC: Int(r.daily.temperature_2m_max[i].rounded()), condition: FitWeatherCondition(wmo: r.daily.weather_code[i]),
                  precipProbability: r.daily.precipitation_probability_max[safe: i].flatMap { $0 } ?? 0)
        }
        return WeatherSnapshot(place: place, timestamp: now, current: cur, hourly: hourly, daily: daily)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
