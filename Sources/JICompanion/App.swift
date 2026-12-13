import SwiftUI

@main
struct JICompanionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("JICompanion", id: "main") {
            ContentView()
                .environmentObject(model).environmentObject(model.link).environmentObject(model.store)
                .frame(minWidth: 900, minHeight: 620)
        }
        MenuBarExtra {
            MenuBarView().environmentObject(model).environmentObject(model.link).environmentObject(model.store)
        } label: {
            MenuBarLabel(model: model, link: model.link)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The text in the menu bar itself, built from the items chosen in Settings ▸ Menu bar.
struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var link: GarminLink

    private var connected: Bool { link.state == .ready || link.state == .live }

    private func short(_ n: Int) -> String { n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }

    private func piece(_ item: MenuBarItem) -> Text? {
        func t(_ symbol: String, _ value: String) -> Text { Text("\(Image(systemName: symbol)) \(value)") }
        switch item {
        case .heartRate: return link.liveHeartRate.map { t("heart.fill", "\($0)") }
        case .steps: return link.liveSteps.map { t("figure.walk", short($0)) }
        case .battery: return link.batteryLevel.map { t(item.symbol, "\($0)%") }
        case .readiness: return model.store.readiness().map { t(item.symbol, "\($0.score)") }
        case .temperature: return model.weather.snapshot.map { t(item.symbol, "\($0.current.tempC)°") }
        case .nowPlaying:
            guard let np = model.music.nowPlaying, np.playing else { return nil }
            return t("music.note", String(np.title.prefix(18)))
        }
    }

    var body: some View {
        let showItems = connected || !model.menuBarIconOnlyWhenOffline
        let parts = showItems ? model.menuBarItems.active.compactMap(piece) : []
        let icon = Image(systemName: connected ? "hexagon.fill" : "hexagon")
        if parts.isEmpty { icon }
        else {
            let joined = parts.dropFirst().reduce(parts[0]) { $0 + Text(model.menuBarSeparator) + $1 }
            if model.menuBarShowIcon { Text("\(icon) ") + joined } else { joined }
        }
    }
}
