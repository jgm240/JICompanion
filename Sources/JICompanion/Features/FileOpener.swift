import Foundation
import AppKit
import UniformTypeIdentifiers
import CompanionKit

/// Receives files opened with the app, dropped on its Dock icon, or sent through the Services menu.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Files that arrive before the model exists (double-clicking a .gpx while the app is closed).
    nonisolated(unsafe) static var queued: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        DispatchQueue.main.async {
            if let m = AppModel.current { m.openFiles(files) } else { Self.queued += files }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = ServiceProvider.shared
        NSUpdateDynamicServices()
    }
}

/// "Send to Watch with JICompanion" in Finder's right-click ▸ Services (and the app menu's Services submenu).
final class ServiceProvider: NSObject {
    static let shared = ServiceProvider()

    @objc func sendToWatch(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        DispatchQueue.main.async { AppModel.current?.openFiles(urls) }
    }
}

enum FileDrop {
    /// Reads the file URLs out of dropped items.
    static func urls(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        nonisolated(unsafe) var found: [URL] = []
        let lock = NSLock()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                if let d = item as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { lock.lock(); found.append(u); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(found) }
    }
}
