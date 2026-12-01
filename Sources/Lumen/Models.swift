import Foundation

enum Kind: String, Codable { case movie, series }
enum MatchStatus: String, Codable { case pending, matched, notFound }

/// One playable file: a movie file, or one episode.
struct Item: Codable, Identifiable, Hashable {
    var path: String
    var season: Int?
    var episode: Int?
    var name: String?
    var overview: String?
    var stillFile: String?
    var position = 0.0
    var duration = 0.0
    var lastPlayed: Date?
    var watched = false

    var id: String { path }
    var fraction: Double { duration > 0 ? min(position / duration, 1) : 0 }
    var inProgress: Bool { position > 30 && fraction < 0.92 }
    var code: String? {
        guard let s = season, let e = episode else { return nil }
        return "S\(s)E\(e)"
    }
}

struct Title: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: Kind
    var name: String
    var year: Int?
    var tmdbID: Int?
    var status: MatchStatus = .pending
    var overview = ""
    var rating: Double?
    var genres: [String] = []
    var cast: [String] = []
    var posterFile: String?
    var backdropFile: String?
    var items: [Item]

    var lastPlayed: Date? { items.compactMap(\.lastPlayed).max() }
    var allWatched: Bool { !items.isEmpty && items.allSatisfy(\.watched) }

    /// Item to play when the card is clicked: in-progress first, then first unwatched.
    var resumeItem: Item? {
        items.filter(\.inProgress).max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }
            ?? items.first { !$0.watched } ?? items.first
    }
}

func formatTime(_ t: Double) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    let s = Int(t), h = s / 3600, m = s % 3600 / 60, sec = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}
