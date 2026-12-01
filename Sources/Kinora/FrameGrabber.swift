import Foundation
import CMPV

/// Takes one still from a video file with a headless mpv (AVFoundation cannot open MKV).
/// Used for episode pictures when TMDB has none. Blocking: call it off the main thread.
enum FrameGrabber {
    /// Stable name per file path (16 hex chars of FNV-1a), so a grabbed frame is found again later.
    static func frameName(_ path: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "frame_" + String(format: "%016llx", h) + ".jpg"
    }

    /// Returns the file name inside `dir`, reusing an existing frame. nil when the file cannot be read.
    static func grab(path: String, into dir: URL) -> String? {
        let name = frameName(path)
        let dest = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dest.path) { return name }
        guard let h = mpv_create() else { return nil }
        defer { mpv_terminate_destroy(h) }
        for (k, v) in [("vo", "null"), ("ao", "null"), ("aid", "no"), ("sid", "no"), ("pause", "yes"), ("hwdec", "no"),
                       ("load-scripts", "no"), ("ytdl", "no"), ("hr-seek", "no"), ("vf", "scale=480:-2"), ("start", "20%"),
                       ("screenshot-jpeg-quality", "85"), ("input-default-bindings", "no"), ("terminal", "no")] {
            mpv_set_option_string(h, k, v)
        }
        guard mpv_initialize(h) >= 0, run(h, ["loadfile", path]) >= 0, wait(h, MPV_EVENT_PLAYBACK_RESTART, seconds: 20) else { return nil }
        let tmp = dir.appendingPathComponent(name + ".tmp.jpg")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard run(h, ["screenshot-to-file", tmp.path, "video"]) >= 0, FileManager.default.fileExists(atPath: tmp.path) else { return nil }
        do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { return nil }
        return name
    }

    private static func run(_ h: OpaquePointer, _ args: [String]) -> Int32 {
        var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        defer { c.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        return mpv_command(h, &c)
    }

    private static func wait(_ h: OpaquePointer, _ id: mpv_event_id, seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            guard let ev = mpv_wait_event(h, 0.25) else { continue }
            switch ev.pointee.event_id {
            case id: return true
            case MPV_EVENT_END_FILE, MPV_EVENT_SHUTDOWN: return false
            default: continue
            }
        }
        return false
    }
}
