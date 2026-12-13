import Foundation
import AppKit
import Combine
import CompanionKit

/// Locks the Mac and pauses music when you walk away wearing the watch, and wakes it when you return.
/// Only the Mac's own lock is used: coming back never unlocks it, you still sign in yourself.
@MainActor
final class PresenceController: ObservableObject {
    enum Sensitivity: Int, CaseIterable, Identifiable {
        case lostOnly = 0, nearby, room, far
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .lostOnly: "Only when the connection drops"
            case .nearby: "Weak signal – leaving the desk"
            case .room: "Weaker signal – leaving the room"
            case .far: "Very weak signal – far away"
            }
        }
        var limit: Int? { switch self { case .lostOnly: nil; case .nearby: -75; case .room: -82; case .far: -90 } }
    }

    private func bool(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? d }

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "presenceEnabled"); resetEngine() } }
    @Published var lockOnAway: Bool { didSet { UserDefaults.standard.set(lockOnAway, forKey: "presenceLock") } }
    @Published var pauseMusic: Bool { didSet { UserDefaults.standard.set(pauseMusic, forKey: "presencePause") } }
    @Published var resumeMusic: Bool { didSet { UserDefaults.standard.set(resumeMusic, forKey: "presenceResume") } }
    @Published var wakeOnReturn: Bool { didSet { UserDefaults.standard.set(wakeOnReturn, forKey: "presenceWake") } }
    @Published var awaySeconds: Int { didSet { UserDefaults.standard.set(awaySeconds, forKey: "presenceDelay"); applyConfig() } }
    @Published var sensitivity: Sensitivity { didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: "presenceSensitivity"); applyConfig() } }

    @Published private(set) var isNear = true
    @Published private(set) var lastEvent: String?
    @Published private(set) var smoothedRSSI: Int?

    var onNote: ((String) -> Void)?
    var music: MusicBridge?

    private var engine = PresenceEngine()
    private var asleep = false
    private var pausedByUs = false
    private var observers: [NSObjectProtocol] = []

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "presenceEnabled") as? Bool ?? false           // off until you opt in
        lockOnAway = d.object(forKey: "presenceLock") as? Bool ?? true
        pauseMusic = d.object(forKey: "presencePause") as? Bool ?? true
        resumeMusic = d.object(forKey: "presenceResume") as? Bool ?? true
        wakeOnReturn = d.object(forKey: "presenceWake") as? Bool ?? true
        awaySeconds = d.object(forKey: "presenceDelay") as? Int ?? 60
        sensitivity = Sensitivity(rawValue: d.object(forKey: "presenceSensitivity") as? Int ?? 0) ?? .lostOnly
        applyConfig()

        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.asleep = true }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Bluetooth needs a few seconds to come back; start fresh so the wake itself never counts as "away".
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self?.asleep = false; self?.resetEngine()
            }
        })
    }

    private func applyConfig() {
        engine.config = .init(awayAfter: TimeInterval(awaySeconds), weakSignal: sensitivity.limit, returnAfter: 3)
    }

    private func resetEngine() {
        engine = PresenceEngine(config: engine.config); isNear = true; smoothedRSSI = nil
    }

    /// Call every few seconds.
    func tick(connected: Bool, rssi: Int?) {
        guard enabled, !asleep else { return }
        let event = engine.update(connected: connected, rssi: rssi, now: Date())
        smoothedRSSI = engine.smoothedRSSI
        if isNear != engine.isNear { isNear = engine.isNear }
        switch event {
        case .becameAway?: away()
        case .returned?: returned()
        case nil: break
        }
    }

    private func away() {
        let when = Date().formatted(date: .omitted, time: .shortened)
        var did: [String] = []
        if pauseMusic, music?.nowPlaying?.playing == true { music?.perform(.pause); pausedByUs = true; did.append("paused music") }
        if lockOnAway, !MacSystem.isScreenLocked { if MacSystem.lockScreen() { did.append("locked the Mac") } }
        lastEvent = "Away at \(when)" + (did.isEmpty ? "" : " – " + did.joined(separator: ", "))
        onNote?("Watch went away – " + (did.isEmpty ? "no action" : did.joined(separator: ", ")))
    }

    private func returned() {
        let when = Date().formatted(date: .omitted, time: .shortened)
        var did: [String] = []
        if wakeOnReturn { MacSystem.wakeDisplay(); did.append("woke the display") }
        if resumeMusic, pausedByUs {
            pausedByUs = false
            Task { @MainActor in
                await music?.refreshAsync()
                if music?.nowPlaying?.playing != true { music?.perform(.play) }
            }
            did.append("resumed music")
        }
        lastEvent = "Back at \(when)" + (did.isEmpty ? "" : " – " + did.joined(separator: ", "))
        onNote?("Watch is back – " + (did.isEmpty ? "no action" : did.joined(separator: ", ")))
    }
}
