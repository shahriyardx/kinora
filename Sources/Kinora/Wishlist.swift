import Foundation

/// A movie or series saved from TMDB to watch later. Poster is stored on disk so the wishlist works offline.
struct WishItem: Codable, Identifiable, Hashable {
    var tmdbID: Int
    var kind: Kind
    var name: String
    var year: Int?
    var overview: String
    var rating: Double?
    var posterFile: String?
    var added = Date()
    var id: String { "\(kind.rawValue)-\(tmdbID)" }
}

@MainActor
final class Wishlist: ObservableObject {
    @Published private(set) var items: [WishItem] = []
    private let file: URL

    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kinora", isDirectory: true).appendingPathComponent("wishlist.json")
        try? FileManager.default.createDirectory(at: self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: self.file), let i = try? JSONDecoder().decode([WishItem].self, from: d) { items = i }
    }

    func contains(_ tmdbID: Int, _ kind: Kind) -> Bool { items.contains { $0.tmdbID == tmdbID && $0.kind == kind } }

    private func save() { if let d = try? JSONEncoder().encode(items) { try? d.write(to: file, options: .atomic) } }

    func add(_ r: TMDBSearchResult, kind: Kind) async {
        guard !contains(r.id, kind) else { return }
        let poster = await ImageStore.download(r.poster_path, size: "w500")
        items.insert(WishItem(tmdbID: r.id, kind: kind, name: r.displayName, year: r.year, overview: r.overview ?? "",
                              rating: r.vote_average.flatMap { $0 > 0 ? $0 : nil }, posterFile: poster), at: 0)
        save()
    }

    func remove(_ tmdbID: Int, _ kind: Kind) {
        items.removeAll { $0.tmdbID == tmdbID && $0.kind == kind }
        save()
    }
}
