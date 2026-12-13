import Foundation

public enum MusicCommand: UInt8 {
    case togglePlayPause = 0, next, previous, volumeUp, volumeDown, play, pause, skipForward, skipBackwards
}

/// Garmin music-control messages (5041/5042/5049), per Gadgetbridge's implementation.
public enum MusicProtocol {
    /// Watch → phone: `MUSIC_CONTROL(command u8)`.
    public static func command(from m: GFDIMessage) -> MusicCommand? {
        guard m.type == GFDIType.musicControl.rawValue, let b = m.payload.first else { return nil }
        return MusicCommand(rawValue: b)
    }

    /// Reply to the watch's capabilities query: `RESPONSE(5042, ACK, count, commands…)`.
    public static func capabilitiesReply(to m: GFDIMessage, supports commands: [MusicCommand]) -> GFDIMessage {
        m.ack(extra: [UInt8(commands.count)] + commands.map(\.rawValue))
    }

    public enum Entity {
        case playerName, playbackInfo, volume
        case trackArtist, trackAlbum, trackTitle, trackDuration
        var ids: (entity: UInt8, attribute: UInt8) {
            switch self {
            case .playerName: return (0, 0)
            case .playbackInfo: return (0, 1)
            case .volume: return (0, 2)
            case .trackArtist: return (2, 0)
            case .trackAlbum: return (2, 1)
            case .trackTitle: return (2, 2)
            case .trackDuration: return (2, 3)
            }
        }
    }

    /// Phone → watch: `MUSIC_CONTROL_ENTITY_UPDATE`, each entry `len(=text+3) entity attr 0 utf8…`.
    public static func entityUpdate(_ attributes: [(Entity, String)]) -> GFDIMessage {
        var w = ByteWriter()
        for (entity, text) in attributes {
            let v = Array(text.utf8.prefix(252))
            w.u8(UInt8(v.count + 3)); w.u8(entity.ids.entity); w.u8(entity.ids.attribute); w.u8(0); w.raw(v)
        }
        return GFDIMessage(.musicEntityUpdate, w.bytes)
    }

    /// Phone volume as shown on the watch, 0…1 with two decimals.
    public static func volumeText(percent: Int) -> String { String(format: "%.2f", Double(min(100, max(0, percent))) / 100) }

    /// `"playing,rate,position"`, e.g. `"1,1.0,12.500"`.
    public static func playbackInfo(playing: Bool, position: Double) -> String {
        String(format: "%d,%.1f,%.3f", playing ? 1 : 0, playing ? 1.0 : 0.0, position)
    }
}
