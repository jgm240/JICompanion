import Foundation

/// macOS's system-wide "Now Playing" (what the Control Centre widget shows), read through the private
/// MediaRemote framework. Recent macOS versions may return nothing to third-party apps; every call is
/// optional and the app falls back to asking Music and Spotify directly.
enum SystemNowPlaying {
    private typealias InfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    private typealias PlayingFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    private typealias SendFn = @convention(c) (UInt32, CFDictionary?) -> Bool

    private static let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private static func symbol<T>(_ name: String, as: T.Type) -> T? {
        guard let h = handle, let s = dlsym(h, name) else { return nil }
        return unsafeBitCast(s, to: T.self)
    }

    struct Info { var title: String; var artist: String; var album: String; var duration: Int; var position: Double; var playing: Bool }

    private final class Once<T>: @unchecked Sendable {
        private var done = false; private let lock = NSLock()
        func run(_ body: () -> Void) { lock.lock(); defer { lock.unlock() }; if !done { done = true; body() } }
    }

    static func fetch() async -> Info? {
        guard let info = symbol("MRMediaRemoteGetNowPlayingInfo", as: InfoFn.self),
              let playing = symbol("MRMediaRemoteGetNowPlayingApplicationIsPlaying", as: PlayingFn.self) else { return nil }
        let dict: [String: Any]? = await withCheckedContinuation { (c: CheckedContinuation<[String: Any]?, Never>) in
            let once = Once<Void>()
            info(.global()) { d in once.run { c.resume(returning: d as? [String: Any]) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { once.run { c.resume(returning: nil) } }
        }
        guard let d = dict, let title = d["kMRMediaRemoteNowPlayingInfoTitle"] as? String, !title.isEmpty else { return nil }
        let isPlaying: Bool = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let once = Once<Void>()
            playing(.global()) { p in once.run { c.resume(returning: p) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { once.run { c.resume(returning: false) } }
        }
        let rate = d["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double ?? 0
        return Info(title: title,
                    artist: d["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? "",
                    album: d["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? "",
                    duration: Int(d["kMRMediaRemoteNowPlayingInfoDuration"] as? Double ?? 0),
                    position: d["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? Double ?? 0,
                    playing: isPlaying || rate > 0)
    }

    /// MediaRemote command ids: 0 play, 1 pause, 2 toggle, 4 next, 5 previous.
    @discardableResult static func send(_ command: UInt32) -> Bool {
        symbol("MRMediaRemoteSendCommand", as: SendFn.self)?(command, nil) ?? false
    }
}
