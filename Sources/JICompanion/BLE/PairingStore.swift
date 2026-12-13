import Foundation
import CompanionKit

/// Keeps the watch's long-term pairing key (LTK/EDIV/RAND) in a private file in Application Support
/// (folder 0700, file 0600, excluded from backups), so launching or rebuilding the app never triggers a
/// Keychain password prompt.
enum PairingStore {
    private static var directory: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JICompanion/pairing", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }()

    private static func file(_ id: String) -> URL {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return directory.appendingPathComponent("\(safe).key")
    }

    static func load(_ id: String) -> PairingRecord? {
        (try? Data(contentsOf: file(id))).flatMap { PairingRecord(serialized: [UInt8]($0)) }
    }

    static func save(_ r: PairingRecord, id: String) {
        var url = file(id)
        try? Data(r.serialized).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
    }

    static func delete(_ id: String) { try? FileManager.default.removeItem(at: file(id)) }
}

enum BluetoothAddress {
    /// Finds the watch's Bluetooth address by name in System Information (only listed while connected).
    static func lookup(name: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        func search(_ any: Any) -> String? {
            if let d = any as? [String: Any] {
                if let v = d[name] as? [String: Any], let a = v["device_address"] as? String { return a }
                for (_, v) in d { if let r = search(v) { return r } }
            } else if let a = any as? [Any] { for v in a { if let r = search(v) { return r } } }
            return nil
        }
        return search(json)?.replacingOccurrences(of: "-", with: ":").uppercased()
    }
}
