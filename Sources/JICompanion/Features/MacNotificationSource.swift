import Foundation
import AppKit
import SQLite3
import CompanionKit

/// Watches the Mac's notification database for new notifications so they can be mirrored to the watch.
///
/// macOS has no public API for reading other apps' notifications. The only way is to read the Notification
/// Center database, which needs the app to be granted **Full Disk Access**. Everything stays on this Mac:
/// notifications go straight to your watch over Bluetooth and are never stored or sent anywhere else.
@MainActor
final class MacNotificationSource: ObservableObject {
    enum Access: Equatable { case off, needsFullDiskAccess, running, unsupported(String) }
    @Published private(set) var access: Access = .off
    @Published private(set) var seenApps: [String] = []
    var onNotification: ((WatchNotification) -> Void)?

    private var task: Task<Void, Never>?
    private var lastRecID: Int64?
    private let ownID = "com.opengits.JICompanion"
    private let dbDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2")

    func start() {
        guard task == nil else { return }
        lastRecID = nil
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func stop() { task?.cancel(); task = nil; access = .off }

    static func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    // MARK: polling

    private func poll() {
        // Read a snapshot (the database is write-ahead-logged), so copy db + wal + shm to a temp folder first.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("jicompanion-notif", isDirectory: true)
        try? FileManager.default.removeItem(at: tmp)
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for name in ["db", "db-wal", "db-shm"] where FileManager.default.fileExists(atPath: dbDir.appendingPathComponent(name).path) {
                try FileManager.default.copyItem(at: dbDir.appendingPathComponent(name), to: tmp.appendingPathComponent(name))
            }
        } catch {
            let denied = (error as NSError).code == NSFileReadNoPermissionError || (error as NSError).domain == NSCocoaErrorDomain
            access = denied ? .needsFullDiskAccess : .unsupported(error.localizedDescription)
            return
        }
        defer { try? FileManager.default.removeItem(at: tmp) }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.appendingPathComponent("db").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            access = .unsupported("Could not open the notification database"); sqlite3_close(db); return
        }
        defer { sqlite3_close(db) }

        func query(_ sql: String, _ bind: Int64? = nil, row: (OpaquePointer) -> Void) -> Bool {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return false }
            defer { sqlite3_finalize(st) }
            if let bind { sqlite3_bind_int64(st, 1, bind) }
            while sqlite3_step(st) == SQLITE_ROW { row(st) }
            return true
        }

        if lastRecID == nil {                        // first run: remember where we are, don't replay history
            var maxID: Int64 = 0
            guard query("SELECT COALESCE(MAX(rec_id), 0) FROM record", row: { maxID = sqlite3_column_int64($0, 0) }) else {
                access = .unsupported("This macOS version stores notifications differently"); return
            }
            lastRecID = maxID; access = .running; return
        }

        var found: [WatchNotification] = []
        var newest = lastRecID ?? 0
        let ok = query("SELECT r.rec_id, a.identifier, r.data FROM record r LEFT JOIN app a ON a.app_id = r.app_id WHERE r.rec_id > ? ORDER BY r.rec_id LIMIT 30", lastRecID) { st in
            let id = sqlite3_column_int64(st, 0); newest = max(newest, id)
            let app = sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""
            guard let bytes = sqlite3_column_blob(st, 2) else { return }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(st, 2)))
            guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let req = plist["req"] as? [String: Any] else { return }
            let title = (req["titl"] as? String) ?? "", sub = (req["subt"] as? String) ?? "", body = (req["body"] as? String) ?? ""
            guard !(title.isEmpty && body.isEmpty), app != ownID else { return }
            found.append(WatchNotification(id: UInt32(truncatingIfNeeded: id), appID: app, title: title.isEmpty ? Self.appName(app) : title,
                                           subtitle: sub, body: body, category: NotificationProtocol.category(forBundleID: app)))
        }
        guard ok else { access = .unsupported("This macOS version stores notifications differently"); return }
        access = .running
        lastRecID = newest
        for n in found {
            if !seenApps.contains(n.appID) { seenApps.append(n.appID) }
            onNotification?(n)
        }
    }

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
