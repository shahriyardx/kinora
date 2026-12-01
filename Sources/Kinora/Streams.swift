import Foundation

/// One playable entry from an M3U playlist (an IPTV channel or a VOD file).
struct Channel: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var logo: String?
    var group: String?
    /// #EXTINF duration of -1 (or 0) means a live stream.
    var live = true
}

struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// Where it came from, so it can be refreshed: an http(s) URL or a file path.
    var source: String
    var channels: [Channel] = []
    var updated = Date()
    var groups: [String] { Array(Set(channels.compactMap(\.group))).sorted() }
}

enum M3U {
    /// True for channel lists. HLS manifests also start with #EXTM3U but describe a single stream, so they are played directly.
    static func isChannelList(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains("#EXT-X-") else { return false }
        return t.hasPrefix("#EXTM3U") || t.contains("#EXTINF")
    }

    static let networkSchemes: Set<String> = ["http", "https", "rtmp", "rtmps", "rtsp", "rtsps", "rtp", "udp", "mms", "mmsh", "srt"]

    /// Web playlists may only point at network streams. Playlists from this disk may also list plain paths and
    /// file:/// URLs, but never another computer (file://host, percent-encoded forms) or other mpv protocols (edl://, lavfi://).
    static func allowed(_ channels: [Channel], source: String) -> [Channel] {
        let remote = source.lowercased().hasPrefix("http://") || source.lowercased().hasPrefix("https://")
        return channels.filter { remote ? networkEntry($0.url) : networkEntry($0.url) || localEntry($0.url) }
    }

    private static func networkEntry(_ url: String) -> Bool {
        guard let i = url.range(of: "://") else { return false }
        return networkSchemes.contains(url[..<i.lowerBound].lowercased())
    }

    private static func localEntry(_ entry: String) -> Bool {
        let lower = entry.lowercased()
        guard lower.hasPrefix("file:") else { return !entry.contains("://") }
        guard !entry.contains("%") else { return false }
        for prefix in ["file:///", "file://localhost/"] where lower.hasPrefix(prefix) {
            let rest = entry.dropFirst(prefix.count)
            return !rest.hasPrefix("/") && !rest.hasPrefix("\\")
        }
        return false
    }

    static func parse(_ text: String) -> [Channel] {
        var out: [Channel] = []
        var pending: (name: String, logo: String?, group: String?, live: Bool)?
        var extGroup: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF:") {
                let body = String(line.dropFirst(8))
                let (head, name) = splitAtComma(body)
                let attrs = attributes(head)
                let dur = Double(head.prefix { !$0.isWhitespace }) ?? -1
                pending = (name.isEmpty ? (attrs["tvg-name"] ?? "") : name, attrs["tvg-logo"].flatMap { $0.isEmpty ? nil : $0 },
                           attrs["group-title"].flatMap { $0.isEmpty ? nil : $0 } ?? extGroup, dur <= 0)
            } else if line.hasPrefix("#EXTGRP:") {
                extGroup = String(line.dropFirst(8))
            } else if line.hasPrefix("#") {
                continue
            } else {
                let p = pending
                let fallback = URL(string: line)?.lastPathComponent ?? line
                out.append(Channel(name: (p?.name.isEmpty == false ? p?.name : nil) ?? fallback, url: line,
                                   logo: p?.logo, group: p?.group ?? extGroup, live: p?.live ?? false))
                pending = nil
            }
        }
        return out
    }

    /// Splits "-1 tvg-id=\"a,b\" group-title=\"X\",Name" at the first comma outside quotes.
    private static func splitAtComma(_ s: String) -> (String, String) {
        var quoted = false
        for i in s.indices {
            if s[i] == "\"" { quoted.toggle() }
            else if s[i] == ",", !quoted { return (String(s[..<i]), String(s[s.index(after: i)...]).trimmingCharacters(in: .whitespaces)) }
        }
        return (s, "")
    }

    private static func attributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"([\w-]+)="([^"]*)""#) else { return out }
        let ns = s as NSString
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
        }
        return out
    }
}

/// Saved playlists, stored as JSON next to the library so they work offline after the first download.
@MainActor
final class StreamStore: ObservableObject {
    @Published private(set) var playlists: [Playlist] = []
    @Published var busy = false
    @Published var error: String?
    private let file: URL

    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kinora", isDirectory: true).appendingPathComponent("streams.json")
        try? FileManager.default.createDirectory(at: self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: self.file), let p = try? JSONDecoder().decode([Playlist].self, from: d) {
            playlists = p.map { var q = $0; q.channels = M3U.allowed(q.channels, source: q.source); return q }
        }
    }

    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    private func save() { if let d = try? JSONEncoder().encode(playlists) { try? d.write(to: file, options: .atomic) } }

    static func fetch(_ source: String) async throws -> String {
        if let u = URL(string: source), u.scheme?.hasPrefix("http") == true {
            let (data, resp) = try await URLSession.shared.data(from: u)
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw StreamError("Server answered \(h.statusCode)") }
            return String(decoding: data, as: UTF8.self)
        }
        let path = source.hasPrefix("file://") ? (URL(string: source)?.path ?? source) : source
        return try String(contentsOfFile: path, encoding: .utf8)
    }

    /// Downloads and stores a playlist. Returns its id.
    @discardableResult
    func add(source: String, name: String? = nil) async -> UUID? {
        busy = true; defer { busy = false }
        do {
            let text = try await Self.fetch(source)
            guard M3U.isChannelList(text) else { throw StreamError("That is not an M3U channel list.") }
            let channels = M3U.allowed(M3U.parse(text), source: source)
            guard !channels.isEmpty else { throw StreamError("The playlist has no entries.") }
            let label = name ?? (URL(string: source)?.deletingPathExtension().lastPathComponent).flatMap { $0.isEmpty ? nil : $0 } ?? "Playlist"
            if let i = playlists.firstIndex(where: { $0.source == source }) {
                playlists[i].channels = channels; playlists[i].updated = .now; save(); error = nil
                return playlists[i].id
            }
            let p = Playlist(name: label, source: source, channels: channels)
            playlists.append(p); save(); error = nil
            return p.id
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func refresh(_ id: UUID) async {
        guard let p = playlist(id) else { return }
        await add(source: p.source, name: p.name)
    }

    func remove(_ id: UUID) { playlists.removeAll { $0.id == id }; save() }
    func rename(_ id: UUID, to name: String) {
        if let i = playlists.firstIndex(where: { $0.id == id }) { playlists[i].name = name; save() }
    }
}

struct StreamError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}
