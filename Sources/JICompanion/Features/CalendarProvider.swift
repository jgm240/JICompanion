import Foundation
import EventKit
import CompanionKit

/// Answers the watch's calendar requests from the Mac's Calendar (iCloud, Google, Exchange… whatever Calendar shows).
@MainActor
final class CalendarProvider: ObservableObject {
    enum Access { case unknown, granted, denied }
    @Published private(set) var access: Access = .unknown
    @Published private(set) var upcoming: [WatchCalendarEvent] = []
    private let store = EKEventStore()

    init() { refreshAccess() }

    func refreshAccess() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .notDetermined: access = .unknown
        default: access = .denied
        }
    }

    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] granted, _ in
            Task { @MainActor in self?.access = granted ? .granted : .denied; self?.loadUpcoming() }
        }
    }

    /// The next few events, for display in the app.
    func loadUpcoming() {
        guard access == .granted else { return }
        upcoming = events(CalendarRequest(begin: UInt32(Date().timeIntervalSince1970),
                                          end: UInt32(Date().addingTimeInterval(7 * 86_400).timeIntervalSince1970),
                                          includeAllDay: true, maxTitle: 60, maxLocation: 40, maxEvents: 8))
    }

    func events(_ req: CalendarRequest) -> [WatchCalendarEvent] {
        guard access == .granted, req.end > req.begin else { return [] }
        let pred = store.predicateForEvents(withStart: Date(timeIntervalSince1970: TimeInterval(req.begin)),
                                            end: Date(timeIntervalSince1970: TimeInterval(req.end)), calendars: nil)
        let limit = req.maxEvents > 0 ? req.maxEvents * 2 : 50
        var out: [WatchCalendarEvent] = []
        for e in store.events(matching: pred).sorted(by: { $0.startDate < $1.startDate }) {
            if e.isAllDay && !req.includeAllDay { continue }
            let title = (e.title ?? "").prefix(req.maxTitle > 0 ? req.maxTitle : 100)
            let loc = req.includeLocation ? (e.location ?? "").prefix(req.maxLocation > 0 ? req.maxLocation : 100) : ""
            out.append(WatchCalendarEvent(title: String(title), location: String(loc),
                                          start: UInt32(max(0, e.startDate.timeIntervalSince1970)),
                                          end: UInt32(max(0, e.endDate.timeIntervalSince1970)), allDay: e.isAllDay))
            if out.count >= limit { break }
        }
        return out
    }
}
