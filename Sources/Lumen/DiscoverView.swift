import SwiftUI

/// A TMDB search hit tagged with its kind (movie or series).
struct Discovered: Identifiable, Hashable {
    let result: TMDBSearchResult
    let kind: Kind
    var id: String { "\(kind.rawValue)-\(result.id)" }
    static func == (a: Discovered, b: Discovered) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Browse trending titles or search TMDB, and save what you want to watch to the wishlist.
struct DiscoverView: View {
    @EnvironmentObject var wishlist: Wishlist
    @EnvironmentObject var library: Library
    let search: String
    @State private var movies: [Discovered] = []
    @State private var shows: [Discovered] = []
    @State private var error: String?
    @State private var loading = false
    @State private var selected: Discovered?

    private var key: String { (UserDefaults.standard.string(forKey: "tmdbKey") ?? "").trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Group {
            if key.isEmpty {
                ContentUnavailableView {
                    Label("TMDB key needed", systemImage: "key")
                } description: { Text("Discover uses TMDB. Add your free API key in Settings.") } actions: {
                    SettingsLink { Text("Open Settings") }.buttonStyle(.glass)
                }
            } else if let error, movies.isEmpty, shows.isEmpty {
                ContentUnavailableView("Could not load", systemImage: "wifi.slash", description: Text(error))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        row(search.isEmpty ? "Trending movies" : "Movies", movies)
                        row(search.isEmpty ? "Trending series" : "Series", shows)
                    }
                    .padding(.vertical, 20)
                }
                .overlay { if loading && movies.isEmpty && shows.isEmpty { ProgressView() } }
                .overlay { if !loading && movies.isEmpty && shows.isEmpty { ContentUnavailableView.search(text: search) } }
            }
        }
        .task(id: search) {
            guard !key.isEmpty else { return }
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }   // wait for typing to pause
            if Task.isCancelled { return }
            await load()
        }
        .sheet(item: $selected) { DiscoverDetail(item: $0) }
    }

    @ViewBuilder private func row(_ title: String, _ items: [Discovered]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 28)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 18) {
                        ForEach(items) { d in
                            DiscoverCard(item: d, saved: wishlist.contains(d.result.id, d.kind), owned: owns(d))
                                .onTapGesture { selected = d }
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 10)
                }
            }
        }
    }

    func owns(_ d: Discovered) -> Bool { library.titles.contains { $0.tmdbID == d.result.id && $0.kind == d.kind } }

    private func load() async {
        loading = true; defer { loading = false }
        let c = TMDBClient(key: key)
        do {
            async let m = search.isEmpty ? c.trending(.movie) : c.search(search, kind: .movie, year: nil)
            async let s = search.isEmpty ? c.trending(.series) : c.search(search, kind: .series, year: nil)
            let (mm, ss) = try await (m, s)
            movies = mm.map { Discovered(result: $0, kind: .movie) }
            shows = ss.map { Discovered(result: $0, kind: .series) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct DiscoverCard: View {
    let item: Discovered
    let saved: Bool
    let owned: Bool
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemotePoster(path: item.result.poster_path, name: item.result.displayName)
                .frame(width: 150, height: 225)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if saved || owned {
                        Image(systemName: owned ? "checkmark.circle.fill" : "bookmark.fill").padding(8).foregroundStyle(.white).shadow(radius: 3)
                    }
                }
                .shadow(color: .black.opacity(hover ? 0.45 : 0.25), radius: hover ? 16 : 8, y: hover ? 8 : 4)
            Text(item.result.displayName).font(.callout.weight(.medium)).lineLimit(1).frame(width: 150, alignment: .leading)
            Text(item.result.year.map(String.init) ?? "").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .scaleEffect(hover ? 1.04 : 1)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: hover)
        .onHover { hover = $0 }
    }
}

/// Poster straight from TMDB's image server (used where nothing is saved on disk yet).
struct RemotePoster: View {
    let path: String?
    let name: String
    var body: some View {
        if let path, let u = URL(string: "https://image.tmdb.org/t/p/w342\(path)") {
            AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { placeholder }
        } else { placeholder }
    }
    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.indigo.opacity(0.7), .pink.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(name).font(.headline).multilineTextAlignment(.center).padding(10).foregroundStyle(.white)
        }
    }
}

struct DiscoverDetail: View {
    let item: Discovered
    @EnvironmentObject var wishlist: Wishlist
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var detail: TMDBDetail?

    var body: some View {
        let saved = wishlist.contains(item.result.id, item.kind)
        let owned = library.titles.contains { $0.tmdbID == item.result.id && $0.kind == item.kind }
        HStack(alignment: .top, spacing: 22) {
            RemotePoster(path: item.result.poster_path, name: item.result.displayName)
                .frame(width: 200, height: 300).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                Text(item.result.displayName).font(.title.weight(.bold))
                HStack(spacing: 10) {
                    Text(item.kind == .movie ? "Movie" : "Series")
                    if let y = item.result.year { Text(String(y)) }
                    if let r = item.result.vote_average, r > 0 { Label(String(format: "%.1f", r), systemImage: "star.fill") }
                }
                .font(.callout).foregroundStyle(.secondary)
                if let g = detail?.genres, !g.isEmpty { Text(g.map(\.name).joined(separator: " · ")).font(.callout) }
                Text(item.result.overview ?? "").font(.body).lineLimit(8)
                if let c = detail?.credits?.cast.prefix(6), !c.isEmpty {
                    Text("Cast: " + c.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                HStack {
                    if owned { Label("In your library", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary) }
                    else if saved {
                        Button("Remove from Wishlist", systemImage: "bookmark.slash") { wishlist.remove(item.result.id, item.kind) }.buttonStyle(.glass)
                    } else {
                        Button("Add to Wishlist", systemImage: "bookmark") { Task { await wishlist.add(item.result, kind: item.kind) } }.buttonStyle(.glassProminent)
                    }
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(24).frame(width: 640, height: 360)
        .task {
            guard let k = UserDefaults.standard.string(forKey: "tmdbKey"), !k.isEmpty else { return }
            detail = try? await TMDBClient(key: k).detail(item.result.id, kind: item.kind)
        }
    }
}

/// Saved titles. Posters come from disk, so this page works offline.
struct WishlistView: View {
    @EnvironmentObject var wishlist: Wishlist
    @EnvironmentObject var library: Library
    @State private var selected: WishItem?

    var body: some View {
        if wishlist.items.isEmpty {
            ContentUnavailableView("Nothing saved yet", systemImage: "bookmark",
                                   description: Text("Open Discover, find something you want to watch later, and add it to your wishlist."))
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 200), spacing: 22)], spacing: 26) {
                    ForEach(wishlist.items) { w in
                        let owned = library.titles.contains { $0.tmdbID == w.tmdbID && $0.kind == w.kind }
                        VStack(alignment: .leading, spacing: 8) {
                            Poster(file: w.posterFile, name: w.name)
                                .aspectRatio(2 / 3, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    if owned { Label("In Library", systemImage: "checkmark.circle.fill").font(.caption2.weight(.semibold)).padding(6)
                                        .glassEffect(.regular, in: .capsule).padding(8) }
                                }
                                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                            Text(w.name).font(.callout.weight(.medium)).lineLimit(1)
                            Text([w.kind == .movie ? "Movie" : "Series", w.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { selected = w }
                        .contextMenu { Button("Remove from Wishlist", role: .destructive) { wishlist.remove(w.tmdbID, w.kind) } }
                    }
                }
                .padding(28)
            }
            .sheet(item: $selected) { w in WishDetail(item: w) }
        }
    }
}

struct WishDetail: View {
    let item: WishItem
    @EnvironmentObject var wishlist: Wishlist
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            Poster(file: item.posterFile, name: item.name).frame(width: 200, height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                Text(item.name).font(.title.weight(.bold))
                HStack(spacing: 10) {
                    Text(item.kind == .movie ? "Movie" : "Series")
                    if let y = item.year { Text(String(y)) }
                    if let r = item.rating { Label(String(format: "%.1f", r), systemImage: "star.fill") }
                }
                .font(.callout).foregroundStyle(.secondary)
                Text(item.overview).lineLimit(9)
                Spacer(minLength: 0)
                HStack {
                    Button("Remove", systemImage: "bookmark.slash", role: .destructive) { wishlist.remove(item.tmdbID, item.kind); dismiss() }.buttonStyle(.glass)
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(24).frame(width: 640, height: 360)
    }
}
