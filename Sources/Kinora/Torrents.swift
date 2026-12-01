import Foundation
import AppKit

/// Streams magnet links and .torrent files by running the bundled `kinora-torrent` helper,
/// which downloads pieces in playback order and serves the files over a local HTTP address that mpv plays.
@MainActor
final class TorrentManager: ObservableObject {
    struct State {
        var name = ""
        var status = "Connecting to peers…"
        var peers = 0
        var done: Int64 = 0
        var total: Int64 = 0
        var rate: Int64 = 0
        var playing = false
        var progress: Double { total > 0 ? Double(done) / Double(total) : 0 }
    }

    @Published var state: State?
    /// Called once the files are known and the local server is up.
    var onReady: (([QueueEntry]) -> Void)?
    var onError: ((String) -> Void)?

    private var process: Process?
    private var files: [(index: Int, path: String)] = []
    private var buffer = Data()

    static var helper: URL? {
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("kinora-torrent"),
                          Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("kinora-torrent"),
                          URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/kinora-torrent")]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Kinora/torrents", isDirectory: true)

    static func isTorrent(_ s: String) -> Bool {
        let l = s.lowercased()
        return l.hasPrefix("magnet:") || l.hasSuffix(".torrent")
    }

    func start(_ source: String) {
        stop()
        guard let helper = Self.helper else { onError?("This build of Kinora has no torrent support. Build it with Go installed (see CONTRIBUTING)."); return }
        try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = helper
        p.arguments = [source, Self.cacheDir.path]
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardInput = inp; p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            Task { @MainActor in self?.consume(d) }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                if self.state != nil, proc.terminationStatus != 0 { self.fail("The torrent helper stopped unexpectedly.") }
            }
        }
        do { try p.run() } catch { onError?("Could not start the torrent helper: \(error.localizedDescription)"); return }
        process = p
        buffer = Data(); files = []
        state = State()
    }

    func stop() {
        if let p = process { p.terminationHandler = nil; (p.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil; p.terminate() }
        process = nil
        state = nil
        if !UserDefaults.standard.bool(forKey: "keepTorrents") { try? FileManager.default.removeItem(at: Self.cacheDir) }
    }

    private func fail(_ message: String) { stop(); onError?(message) }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 10) {
            let line = buffer[..<nl]; buffer = buffer[buffer.index(after: nl)...]
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { handle(obj) }
        }
    }

    private func handle(_ e: [String: Any]) {
        switch e["event"] as? String {
        case "files":
            state?.name = e["name"] as? String ?? ""
            state?.status = "Starting…"
            files = (e["files"] as? [[String: Any]] ?? []).compactMap {
                guard let i = $0["index"] as? Int, let p = $0["path"] as? String else { return nil }
                return (i, p)
            }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        case "ready":
            guard let port = e["port"] as? Int else { return }
            let entries = files.map { f in
                QueueEntry(name: ((f.path as NSString).lastPathComponent as NSString).deletingPathExtension,
                           target: "http://127.0.0.1:\(port)/file/\(f.index)")
            }
            state?.status = "Buffering…"; state?.playing = true
            onReady?(entries)
        case "stats":
            state?.peers = e["peers"] as? Int ?? 0
            state?.done = (e["done"] as? NSNumber)?.int64Value ?? 0
            state?.total = (e["total"] as? NSNumber)?.int64Value ?? 0
            state?.rate = (e["rate"] as? NSNumber)?.int64Value ?? 0
            if state?.playing == true { state?.status = "Downloading" }
        case "error": fail(e["message"] as? String ?? "Torrent error")
        default: break
        }
    }

    static func speed(_ bytesPerSecond: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytesPerSecond, countStyle: .file) + "/s" }
}
