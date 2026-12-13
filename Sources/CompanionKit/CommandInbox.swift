import Foundation

/// A tiny drop-box for commands from the sandboxed widget extension (Control Center buttons) to the app:
/// the extension writes a file named after the command, the app reads and deletes it. Only the commands
/// listed in `allowed` are honoured, and files older than a minute are discarded.
public enum CommandInbox {
    public static let allowed: Set<String> = ["find-watch", "stop-find-watch", "sync-time", "sync-now", "weather", "morning-brief"]

    public static var defaultDirectory: URL {
        WidgetSnapshot.realHome.appendingPathComponent("Library/Application Support/JICompanion/commands", isDirectory: true)
    }

    @discardableResult
    public static func post(_ command: String, in dir: URL = defaultDirectory) -> Bool {
        guard allowed.contains(command) else { return false }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(command).cmd"
        return (try? Data(command.utf8).write(to: dir.appendingPathComponent(name), options: .atomic)) != nil
    }

    /// Returns the commands waiting, oldest first, and removes their files.
    public static func drain(in dir: URL = defaultDirectory, now: Date = Date()) -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var out: [String] = []
        for f in files.filter({ $0.pathExtension == "cmd" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let modified = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            let text = (try? String(contentsOf: f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            try? FileManager.default.removeItem(at: f)
            if let t = text, allowed.contains(t), now.timeIntervalSince(modified) < 60 { out.append(t) }
        }
        return out
    }
}
