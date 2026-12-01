import AppKit
import CMPV

/// Makes the small preview picture shown when you hover the timeline.
/// It runs a second, headless mpv on the same file and takes keyframe screenshots on a background queue.
final class Thumbnailer: ObservableObject {
    @Published private(set) var image: NSImage?
    private let queue = DispatchQueue(label: "kinora.thumbnailer", qos: .userInitiated)
    private let lock = NSLock()
    private var wanted: Double?      // guarded by lock; newest request wins
    private var running = false      // guarded by lock
    private var h: OpaquePointer?    // only touched on `queue`
    private var target: String?      // only touched on `queue`

    /// Call when a new file starts. The helper player is created lazily on the first request.
    func use(_ newTarget: String?) {
        queue.async { [self] in
            guard newTarget != target else { return }
            teardown()
            target = newTarget
            DispatchQueue.main.async { self.image = nil }
        }
    }

    func request(_ t: Double) {
        lock.lock(); wanted = t
        let start = !running; running = true
        lock.unlock()
        guard start else { return }
        queue.async { [self] in
            while true {
                lock.lock(); let next = wanted; wanted = nil
                if next == nil { running = false; lock.unlock(); return }
                lock.unlock()
                if let img = shoot(next!) { DispatchQueue.main.async { self.image = img } }
            }
        }
    }

    private func setup() -> Bool {
        guard let target, let handle = mpv_create() else { return false }
        for (k, v) in [("vo", "null"), ("ao", "null"), ("aid", "no"), ("sid", "no"), ("pause", "yes"), ("hwdec", "videotoolbox-copy"),
                       ("load-scripts", "no"), ("ytdl", "no"), ("input-default-bindings", "no"), ("hr-seek", "no"), ("vf", "scale=240:-2"),
                       ("demuxer-max-bytes", "32MiB"), ("terminal", "no")] {
            mpv_set_option_string(handle, k, v)
        }
        guard mpv_initialize(handle) >= 0 else { mpv_terminate_destroy(handle); return false }
        h = handle
        command(["loadfile", target])
        return wait(for: MPV_EVENT_FILE_LOADED, seconds: 15)
    }

    private func teardown() { if let h { mpv_terminate_destroy(h) }; h = nil }

    @discardableResult private func command(_ args: [String]) -> Int32 {
        var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        defer { c.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        return mpv_command(h, &c)
    }

    private func wait(for id: mpv_event_id, seconds: Double) -> Bool {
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

    private func shoot(_ t: Double) -> NSImage? {
        if h == nil, !setup() { teardown(); target = nil; return nil }
        command(["seek", String(t), "absolute+keyframes"])
        guard wait(for: MPV_EVENT_PLAYBACK_RESTART, seconds: 3) else { return nil }
        var node = mpv_node()
        let names = ["screenshot-raw", "video"]
        var c: [UnsafePointer<CChar>?] = names.map { UnsafePointer(strdup($0)) } + [nil]
        defer { c.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        guard mpv_command_ret(h, &c, &node) >= 0 else { return nil }
        defer { mpv_free_node_contents(&node) }
        return Self.image(from: node)
    }

    /// Reads the w / h / stride / data fields of mpv's screenshot-raw result (BGR0 pixels).
    private static func image(from node: mpv_node) -> NSImage? {
        guard node.format == MPV_FORMAT_NODE_MAP, let list = node.u.list?.pointee else { return nil }
        var w = 0, hgt = 0, stride = 0
        var bytes: UnsafeMutableRawPointer?, size = 0
        for i in 0..<Int(list.num) {
            guard let key = list.keys[i].map({ String(cString: $0) }) else { continue }
            let v = list.values[i]
            switch key {
            case "w": w = Int(v.u.int64)
            case "h": hgt = Int(v.u.int64)
            case "stride": stride = Int(v.u.int64)
            case "data": if let ba = v.u.ba?.pointee { bytes = ba.data; size = ba.size }
            default: break
            }
        }
        guard w > 0, hgt > 0, stride >= w * 4, let bytes, size >= stride * hgt,
              let provider = CGDataProvider(data: Data(bytes: bytes, count: stride * hgt) as CFData),
              let cg = CGImage(width: w, height: hgt, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: w, height: hgt))
    }
}
