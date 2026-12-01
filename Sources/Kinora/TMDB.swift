import Foundation
import AppKit

struct TMDBSearchResult: Decodable, Identifiable {
    let id: Int
    let title: String?
    let name: String?
    let release_date: String?
    let first_air_date: String?
    let poster_path: String?
    let overview: String?
    let vote_average: Double?
    var displayName: String { title ?? name ?? "Untitled" }
    var year: Int? { (release_date ?? first_air_date).flatMap { Int($0.prefix(4)) } }
}

struct TMDBDetail: Decodable {
    struct Genre: Decodable { let name: String }
    struct Person: Decodable { let name: String }
    struct Credits: Decodable { let cast: [Person] }
    let id: Int
    let title: String?
    let name: String?
    let overview: String?
    let poster_path: String?
    let backdrop_path: String?
    let vote_average: Double?
    let release_date: String?
    let first_air_date: String?
    let genres: [Genre]?
    let credits: Credits?
    struct SeasonInfo: Decodable { let season_number: Int; let name: String? }
    let seasons: [SeasonInfo]?

    /// TMDB's season for the files' season number. Release names follow the streaming service, TMDB does not:
    /// "Lupin S04" is TMDB's season 3, named "Part 4". A season named "<part|volume|vol.|season|book|chapter> <n>" wins, then the same number.
    static func season(for n: Int, in seasons: [SeasonInfo]) -> Int? {
        let words = ["part", "volume", "vol.", "season", "book", "chapter"]
        let named = seasons.first { s in
            let parts = (s.name ?? "").lowercased().split(separator: " ")
            return parts.count == 2 && words.contains(String(parts[0])) && Int(parts[1]) == n
        }
        if let named { return named.season_number }
        return seasons.contains { $0.season_number == n } ? n : nil
    }
}

struct TMDBSeason: Decodable {
    struct Episode: Decodable {
        let episode_number: Int
        let name: String?
        let overview: String?
        let still_path: String?
    }
    let episodes: [Episode]
}

struct TMDBError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct TMDBClient {
    let key: String
    private struct Page: Decodable { let results: [TMDBSearchResult] }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        var comps = URLComponents(string: "https://api.themoviedb.org/3/\(path)")!
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "language", value: UserDefaults.standard.string(forKey: "tmdbLanguage") ?? "en-US"))
        var req = URLRequest(url: comps.url!)
        // v4 read tokens are long JWTs, v3 keys are 32 hex chars.
        if key.count > 40 { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        else { items.append(URLQueryItem(name: "api_key", value: key)) }
        comps.queryItems = items
        req.url = comps.url
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode == 401 {
            throw TMDBError(message: "TMDB rejected the API key. Check it in Settings.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func search(_ query: String, kind: Kind, year: Int?) async throws -> [TMDBSearchResult] {
        var q = ["query": query]
        if let year { q[kind == .movie ? "year" : "first_air_date_year"] = String(year) }
        let page: Page = try await get("search/\(kind == .movie ? "movie" : "tv")", q)
        return page.results
    }

    func trending(_ kind: Kind) async throws -> [TMDBSearchResult] {
        let page: Page = try await get("trending/\(kind == .movie ? "movie" : "tv")/week")
        return page.results
    }

    func detail(_ id: Int, kind: Kind) async throws -> TMDBDetail {
        try await get("\(kind == .movie ? "movie" : "tv")/\(id)", ["append_to_response": "credits"])
    }

    func season(_ id: Int, _ n: Int) async throws -> TMDBSeason { try await get("tv/\(id)/season/\(n)") }

    /// Settings' "Check and save": whether TMDB accepts the key.
    func check() async throws {
        struct Auth: Decodable {}
        let _: Auth = try await get("authentication")
    }
}

extension URLError {
    /// No network, or the server could not be reached: not the key's fault.
    var offline: Bool {
        [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(code)
    }
}

/// The status line under a key's fields in Settings after "Check and save".
struct KeyCheck: Equatable {
    var ok: Bool
    var text: String

    /// Runs `work` (which returns the success text) and turns an error into the red line. `service` names the server when offline.
    static func run(_ service: String, _ work: () async throws -> String) async -> KeyCheck {
        do { return KeyCheck(ok: true, text: try await work()) }
        catch let e as URLError where e.offline { return KeyCheck(ok: false, text: "Saved, but \(service) could not be reached to check it.") }
        catch { return KeyCheck(ok: false, text: error.localizedDescription) }
    }
}

/// Posters and stills are saved to disk once, so the library works offline afterwards.
enum ImageStore {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kinora/images", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let cache = NSCache<NSString, NSImage>()

    static func download(_ tmdbPath: String?, size: String) async -> String? {
        guard let tmdbPath else { return nil }
        let file = size + "_" + tmdbPath.dropFirst()
        let dest = dir.appendingPathComponent(file)
        if FileManager.default.fileExists(atPath: dest.path) { return file }
        guard let url = URL(string: "https://image.tmdb.org/t/p/\(size)\(tmdbPath)"),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        try? data.write(to: dest)
        return file
    }

    static func flushMemory() { cache.removeAllObjects() }

    static func image(_ file: String?) -> NSImage? {
        guard let file else { return nil }
        if let hit = cache.object(forKey: file as NSString) { return hit }
        guard let img = NSImage(contentsOf: dir.appendingPathComponent(file)) else { return nil }
        cache.setObject(img, forKey: file as NSString)
        return img
    }
}
