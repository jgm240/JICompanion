import Foundation

/// An ordered list of choices of which some are enabled, persisted as JSON in UserDefaults.
struct OrderedChoice<T: RawRepresentable & CaseIterable & Hashable> where T.RawValue == String {
    var order: [T]
    var enabled: Set<T>
    var active: [T] { order.filter(enabled.contains) }

    init(key: String, defaultEnabled: [T]) {
        var order = Array(T.allCases), enabled = Set(defaultEnabled)
        if let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Stored.self, from: d) {
            let saved = s.order.compactMap(T.init(rawValue:))
            let added = T.allCases.filter { !saved.contains($0) }             // new choices appear at the end
            order = saved + added
            enabled = Set(s.enabled.compactMap(T.init(rawValue:))).union(added.filter(defaultEnabled.contains))
        }
        self.order = order; self.enabled = enabled
    }
    private struct Stored: Codable { var order: [String]; var enabled: [String] }
    func save(_ key: String) {
        if let d = try? JSONEncoder().encode(Stored(order: order.map(\.rawValue), enabled: enabled.map(\.rawValue))) { UserDefaults.standard.set(d, forKey: key) }
    }
    mutating func move(_ item: T, by delta: Int) {
        guard let i = order.firstIndex(of: item), order.indices.contains(i + delta) else { return }
        order.swapAt(i, i + delta)
    }
    mutating func set(_ item: T, enabled on: Bool) { if on { enabled.insert(item) } else { enabled.remove(item) } }
}

/// What can appear in the menu-bar text itself.
enum MenuBarItem: String, CaseIterable, Identifiable {
    case heartRate, steps, battery, readiness, temperature, nowPlaying
    var id: String { rawValue }
    var title: String {
        switch self {
        case .heartRate: "Heart rate"; case .steps: "Steps"; case .battery: "Watch battery"
        case .readiness: "Readiness score"; case .temperature: "Temperature"; case .nowPlaying: "Now playing"
        }
    }
    var symbol: String {
        switch self {
        case .heartRate: "heart.fill"; case .steps: "figure.walk"; case .battery: "battery.75"
        case .readiness: "gauge.with.dots.needle.67percent"; case .temperature: "thermometer.medium"; case .nowPlaying: "music.note"
        }
    }
}

/// Sections of the panel that opens from the menu bar.
enum PopoverSection: String, CaseIterable, Identifiable {
    case hexagons, vitals, readiness, weather, calendar, music, actions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hexagons: "Fitness hexagons"; case .vitals: "Heart rate & steps"; case .readiness: "Readiness & sleep"; case .weather: "Weather"
        case .calendar: "Next events"; case .music: "Music"; case .actions: "Quick actions"
        }
    }
    var symbol: String {
        switch self {
        case .hexagons: "hexagon"; case .vitals: "heart.fill"; case .readiness: "bed.double.fill"; case .weather: "cloud.sun.fill"
        case .calendar: "calendar"; case .music: "music.note"; case .actions: "bolt.fill"
        }
    }
}
