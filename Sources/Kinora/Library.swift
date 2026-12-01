import Foundation
import Network

/// The user's collection. Saved as JSON in Application Support; metadata lookup is retried until it succeeds.
@MainActor
final class Library: ObservableObject {
    @Published private(set) var titles: [Title] = []
    @Published var enriching = false
    @Published var notice: String?

    private let file: URL
    private let autoEnrich: Bool
    private let monitor = NWPathMonitor()

    private static func defaultFile() -> URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kinora", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("library.json")
    }

    // shortcut: key lives in UserDefaults, not Keychain. Move it if Kinora ever ships a shared key.
    private var apiKey: String { (UserDefaults.standard.string(forKey: "tmdbKey") ?? "").trimmingCharacters(in: .whitespaces) }
    var hasKey: Bool { !apiKey.isEmpty }

    /// `file` and `autoEnrich: false` let tests run without touching the real library or the network.
    init(file: URL? = nil, autoEnrich: Bool = true) {
        self.file = file ?? Self.defaultFile()
        self.autoEnrich = autoEnrich
        if let data = try? Data(contentsOf: self.file), let t = try? JSONDecoder().decode([Title].self, from: data) { titles = t }
        guard autoEnrich else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied { Task { @MainActor in await self?.enrichAll() } }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    func title(_ id: UUID) -> Title? { titles.first { $0.id == id } }
    func titleContaining(path: String) -> Title? { titles.first { $0.items.contains { $0.path == path } } }

    private func save() {
        if let data = try? JSONEncoder().encode(titles) { try? data.write(to: file, options: .atomic) }
    }

    // MARK: adding

    @discardableResult
    func add(_ urls: [URL]) -> [URL] {
        let files = urls.flatMap(Self.expand)
        for f in files where titleContaining(path: f.path) == nil { insert(f) }
        save()
        if autoEnrich { Task { await enrichAll() } }
        return files
    }

    /// Brings the library in line with watched folders: new videos are added, and (optionally) titles whose files were deleted are dropped.
    /// A folder that is not there right now (an unmounted drive) is skipped, so its titles are never pruned by mistake.
    @discardableResult
    func sync(folders: [String], removeMissing: Bool) -> (added: Int, removed: Int) {
        let fm = FileManager.default
        var added = 0, removed = 0
        for folder in folders where fm.fileExists(atPath: folder) {
            let new = Self.expand(URL(fileURLWithPath: folder)).filter { titleContaining(path: $0.path) == nil }
            if !new.isEmpty { add(new); added += new.count }
            guard removeMissing else { continue }
            // Stored paths may be symlink-resolved (/var is /private/var), so accept either spelling of the folder.
            let prefixes = Set([folder, Self.realPath(folder)].map { $0.hasSuffix("/") ? $0 : $0 + "/" })
            for i in titles.indices {
                let before = titles[i].items.count
                titles[i].items.removeAll { item in prefixes.contains { item.path.hasPrefix($0) } && !fm.fileExists(atPath: item.path) }
                removed += before - titles[i].items.count
            }
        }
        if removed > 0 { titles.removeAll { $0.items.isEmpty }; save() }
        return (added, removed)
    }

    /// Like realpath(3). Foundation's resolvingSymlinksInPath() strips the /private prefix, which is not what Library stores.
    private static func realPath(_ p: String) -> String {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        return realpath(p, &buf) != nil ? String(cString: buf) : p
    }

    private static func expand(_ url: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue { return FilenameParser.videoExtensions.contains(url.pathExtension.lowercased()) ? [url] : [] }
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        return (e?.compactMap { $0 as? URL } ?? [])
            .filter { FilenameParser.videoExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private func insert(_ url: URL) {
        let p = FilenameParser.parse(url)
        let item = Item(path: url.path, season: p.season, episode: p.episode)
        let i = titles.firstIndex {
            $0.kind == p.kind && $0.name.lowercased() == p.name.lowercased() && (p.kind == .series || $0.year == p.year)
        }
        if let i {
            titles[i].items.append(item)
            titles[i].items.sort { ($0.season ?? 0, $0.episode ?? 0, $0.path) < ($1.season ?? 0, $1.episode ?? 0, $1.path) }
        } else {
            titles.append(Title(kind: p.kind, name: p.name, year: p.year, items: [item]))
        }
    }

    func refreshAll() {
        for i in titles.indices { titles[i].status = .pending }
        save()
        Task { await enrichAll() }
    }

    func clearImages() {
        let files = (try? FileManager.default.contentsOfDirectory(at: ImageStore.dir, includingPropertiesForKeys: nil)) ?? []
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        ImageStore.flushMemory()
        objectWillChange.send()
    }

    func resetProgress() {
        for i in titles.indices { for j in titles[i].items.indices {
            titles[i].items[j].position = 0; titles[i].items[j].watched = false; titles[i].items[j].lastPlayed = nil
        } }
        save()
    }

    func remove(_ id: UUID) { titles.removeAll { $0.id == id }; save() }

    func setWatched(_ id: UUID, _ watched: Bool) {
        guard let i = titles.firstIndex(where: { $0.id == id }) else { return }
        for j in titles[i].items.indices {
            titles[i].items[j].watched = watched
            if !watched { titles[i].items[j].position = 0 }
        }
        save()
    }

    func updateProgress(path: String, position: Double, duration: Double) {
        guard duration > 0, let i = titles.firstIndex(where: { $0.items.contains { $0.path == path } }),
              let j = titles[i].items.firstIndex(where: { $0.path == path }) else { return }
        titles[i].items[j].position = position
        titles[i].items[j].duration = duration
        titles[i].items[j].lastPlayed = .now
        if position / duration > 0.92 { titles[i].items[j].watched = true; titles[i].items[j].position = 0 }
        else if position > 30 { titles[i].items[j].watched = false }   // rewatching a finished title
        save()
    }

    // MARK: metadata

    func enrichAll() async {
        if hasKey, !enriching {
            enriching = true
            defer { enriching = false }
            for id in titles.filter({ $0.status == .pending }).map(\.id) {
                if await !enrich(id) { break }   // stop on network/key errors, retry later
            }
        }
        await grabFrames()
    }

    private var grabbing = false
    private var failedFrames = Set<String>()   // this session only, so an offline drive is tried again next launch

    /// Series episodes with no picture get one frame from the video itself, one file at a time.
    private func grabFrames() async {
        guard !grabbing else { return }
        grabbing = true; defer { grabbing = false }
        let todo = titles.filter { $0.kind == .series }.flatMap { t in t.items.filter { $0.stillFile == nil }.map { (t.id, $0.path) } }
        for (id, path) in todo where !failedFrames.contains(path) {
            let name = await Task.detached(priority: .utility) { FrameGrabber.grab(path: path, into: ImageStore.dir) }.value
            guard let name else { failedFrames.insert(path); continue }
            guard let i = titles.firstIndex(where: { $0.id == id }), let j = titles[i].items.firstIndex(where: { $0.path == path }) else { continue }
            if titles[i].items[j].stillFile == nil { titles[i].items[j].stillFile = name; save() }
        }
    }

    func retryUnmatched() {
        for i in titles.indices where titles[i].status == .notFound { titles[i].status = .pending }
        Task { await enrichAll() }
    }

    /// Returns false when the whole run should stop (offline, bad key).
    private func enrich(_ id: UUID) async -> Bool {
        guard let t = title(id) else { return true }
        let client = TMDBClient(key: apiKey)
        do {
            var hits = try await client.search(t.name, kind: t.kind, year: t.year)
            if hits.isEmpty, t.year != nil { hits = try await client.search(t.name, kind: t.kind, year: nil) }
            let norm = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
            // Prefer an exact title (and year) match over TMDB's popularity-ranked first hit.
            let exact = hits.first { norm($0.displayName) == norm(t.name) && (t.year == nil || $0.year == t.year) }
            guard let best = exact ?? hits.first else { setStatus(id, .notFound); return true }
            try await apply(tmdbID: best.id, to: id)
            notice = nil
            return true
        } catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost].contains(e.code) {
            notice = "Offline. Posters and details will load when you reconnect."
            return false
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func rematch(_ id: UUID, tmdbID: Int) async {
        do { try await apply(tmdbID: tmdbID, to: id); notice = nil }
        catch { notice = error.localizedDescription }
    }

    private func setStatus(_ id: UUID, _ s: MatchStatus) {
        if let i = titles.firstIndex(where: { $0.id == id }) { titles[i].status = s; save() }
    }

    private func apply(tmdbID: Int, to id: UUID) async throws {
        guard let kind = title(id)?.kind else { return }
        let client = TMDBClient(key: apiKey)
        let d = try await client.detail(tmdbID, kind: kind)
        let poster = await ImageStore.download(d.poster_path, size: "w500")
        let backdrop = await ImageStore.download(d.backdrop_path, size: "w1280")
        guard let i = titles.firstIndex(where: { $0.id == id }) else { return }
        titles[i].tmdbID = d.id
        titles[i].name = d.title ?? d.name ?? titles[i].name
        titles[i].year = (d.release_date ?? d.first_air_date).flatMap { Int($0.prefix(4)) } ?? titles[i].year
        titles[i].overview = d.overview ?? ""
        titles[i].rating = d.vote_average.flatMap { $0 > 0 ? $0 : nil }
        titles[i].genres = d.genres?.map(\.name) ?? []
        titles[i].cast = d.credits?.cast.prefix(8).map(\.name) ?? []
        titles[i].posterFile = poster
        titles[i].backdropFile = backdrop
        titles[i].status = .matched
        save()
        if kind == .series { await applyEpisodes(tmdbID: d.id, seasons: d.seasons ?? [], to: id, client: client) }
    }

    private func applyEpisodes(tmdbID: Int, seasons info: [TMDBDetail.SeasonInfo], to id: UUID, client: TMDBClient) async {
        let seasons = Set(title(id)?.items.compactMap(\.season) ?? [])
        for s in seasons.sorted() {
            // Without a seasons list (older cache) fall back to the same number.
            guard let tmdbSeason = info.isEmpty ? s : TMDBDetail.season(for: s, in: info),
                  let data = try? await client.season(tmdbID, tmdbSeason) else { continue }
            for ep in data.episodes {
                let still = await ImageStore.download(ep.still_path, size: "w300")
                guard let i = titles.firstIndex(where: { $0.id == id }),
                      let j = titles[i].items.firstIndex(where: { $0.season == s && $0.episode == ep.episode_number }) else { continue }
                titles[i].items[j].name = ep.name
                titles[i].items[j].overview = ep.overview
                if still != nil { titles[i].items[j].stillFile = still }   // keep a grabbed frame when TMDB has no still
            }
            save()
        }
    }
}
