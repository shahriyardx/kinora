import SwiftUI

enum LibrarySection: String, CaseIterable, Identifiable {
    case continueWatching = "Continue Watching", movies = "Movies", series = "Series", streams = "Streams", discover = "Discover", wishlist = "Wishlist"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .continueWatching: "play.circle"
        case .movies: "film"
        case .series: "tv"
        case .streams: "antenna.radiowaves.left.and.right"
        case .discover: "sparkles"
        case .wishlist: "bookmark"
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var library: Library
    @State private var section: LibrarySection? = .continueWatching
    @State private var search = ""
    @State private var path = NavigationPath()
    @State private var fixing: Title?
    @State private var addingPlaylist = false

    private var shown: [Title] {
        var t = library.titles
        switch section ?? .continueWatching {
        case .continueWatching:
            t = t.filter { $0.items.contains(where: \.inProgress) || ($0.kind == .series && $0.lastPlayed != nil && !$0.allWatched) }
                .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        case .movies: t = t.filter { $0.kind == .movie }.sorted { $0.name < $1.name }
        case .series: t = t.filter { $0.kind == .series }.sorted { $0.name < $1.name }
        case .streams, .discover, .wishlist: t = []
        }
        return search.isEmpty ? t : t.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationSplitView {
            List(LibrarySection.allCases, selection: $section) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 240)
        } detail: {
            NavigationStack(path: $path) {
                content
                    .navigationTitle(section?.rawValue ?? "")
                    .overlay(alignment: .bottom) {
            if let t = app.torrents.state, !t.playing {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(t.name.isEmpty ? t.status : "\(t.name) · \(t.status)").lineLimit(1)
                    Button("Cancel") { app.torrents.stop() }.buttonStyle(.glass)
                }
                .padding(.horizontal, 18).padding(.vertical, 12).glassEffect(.regular, in: .capsule).padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.15), value: app.torrents.state != nil)
        .toolbarVisibility(app.nowPlaying == nil ? .automatic : .hidden, for: .windowToolbar)
                    .navigationDestination(for: UUID.self) { TitleDetail(id: $0) }
                    .navigationDestination(for: PlaylistRef.self) { PlaylistView(id: $0.id, search: search) }
                    .toolbar {
                        ToolbarItem {
                            if section == .streams { Button("Add Playlist", systemImage: "plus") { addingPlaylist = true } }
                            else if section != .discover && section != .wishlist { Button("Add", systemImage: "plus") { app.pickFiles() } }
                        }
                        ToolbarItem { Button("Open URL", systemImage: "link") { app.showOpenURL = true } }
                        ToolbarItem {
                            Button("Refresh Metadata", systemImage: "arrow.clockwise") { library.retryUnmatched() }
                                .disabled(library.enriching)
                        }
                    }
                    .searchable(text: $search, placement: .toolbar)
            }
        }
        .toolbarVisibility(app.nowPlaying == nil ? .automatic : .hidden, for: .windowToolbar)
        .alert("Playback failed", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: { Text(app.errorMessage ?? "") }
        .sheet(item: $fixing) { FixMatchSheet(title: $0) }
        .sheet(isPresented: $addingPlaylist) { AddPlaylistSheet() }
        .sheet(isPresented: $app.showOpenURL) { OpenURLSheet() }
        .onChange(of: app.requestedSection) { _, s in if let s { section = s; app.requestedSection = nil } }
        .onChange(of: section) { path = NavigationPath() }
    }

    @ViewBuilder private var content: some View {
        if section == .streams { StreamsView(search: search, add: { addingPlaylist = true }) }
        else if section == .discover { DiscoverView(search: search) }
        else if section == .wishlist { WishlistView() }
        else if library.titles.isEmpty { EmptyLibrary() }
        else if shown.isEmpty { ContentUnavailableView(search.isEmpty ? "Nothing here yet" : "No results", systemImage: "film.stack") }
        else {
            ScrollView {
                if let n = library.notice { Label(n, systemImage: "wifi.slash").font(.callout).foregroundStyle(.secondary).padding(.top, 8) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 200), spacing: 22)], spacing: 26) {
                    ForEach(shown) { t in
                        PosterCard(title: t)
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                            .onTapGesture {
                                if t.kind == .series { path.append(t.id) }
                                else if let i = t.resumeItem { app.play(t.id, i) }
                            }
                            .contextMenu {
                                if t.kind == .movie { Button("Details") { path.append(t.id) } }
                                Button("Fix Match…") { fixing = t }
                                Button(t.allWatched ? "Mark as Unwatched" : "Mark as Watched") { library.setWatched(t.id, !t.allWatched) }
                                Divider()
                                Button("Remove from Library", role: .destructive) { library.remove(t.id) }
                            }
                    }
                }
                .padding(28)
                .animation(.smooth(duration: 0.4), value: shown.map(\.id))
            }
        }
    }
}

struct EmptyLibrary: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var library: Library

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "play.rectangle.on.rectangle").font(.system(size: 54)).foregroundStyle(.secondary)
            Text("Drop movies or folders here").font(.title2.weight(.semibold))
            Text("MKV, MP4, AVI, MOV, WebM and more. Posters and details download automatically.")
                .foregroundStyle(.secondary)
            Button("Add to Library") { app.pickFiles() }.buttonStyle(.glassProminent).controlSize(.large)
            if !library.hasKey {
                SettingsLink { Label("Add your free TMDB key for posters", systemImage: "key") }.buttonStyle(.glass)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PosterCard: View {
    let title: Title
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Poster(file: title.posterFile, name: title.name)
                .aspectRatio(2 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottom) {
                    if let f = title.resumeItem?.fraction, f > 0, title.kind == .movie {
                        ProgressView(value: f).tint(.white).padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if title.allWatched { Image(systemName: "checkmark.circle.fill").padding(8).foregroundStyle(.white).shadow(radius: 3) }
                }
                .shadow(color: .black.opacity(hover ? 0.45 : 0.25), radius: hover ? 18 : 10, y: hover ? 10 : 5)
            Text(title.name).font(.callout.weight(.medium)).lineLimit(1)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .scaleEffect(hover ? 1.05 : 1)
        .offset(y: hover ? -4 : 0)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: hover)
        .onHover { hover = $0 }
    }

    private var subtitle: String {
        let year = title.year.map(String.init) ?? ""
        if title.kind == .series { return ["\(title.items.count) episodes", year].filter { !$0.isEmpty }.joined(separator: " · ") }
        return year
    }
}

struct Poster: View {
    let file: String?
    let name: String

    var body: some View {
        if let img = ImageStore.image(file) {
            Image(nsImage: img).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [.indigo.opacity(0.7), .pink.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(name).font(.headline).multilineTextAlignment(.center).padding(12).foregroundStyle(.white)
            }
        }
    }
}

struct FixMatchSheet: View {
    let title: Title
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [TMDBSearchResult] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Fix match for “\(title.name)”").font(.headline)
            TextField("Search TMDB", text: $query).onSubmit(search)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            List(results) { r in
                Button {
                    Task { await library.rematch(title.id, tmdbID: r.id); dismiss() }
                } label: {
                    VStack(alignment: .leading) {
                        Text("\(r.displayName) \(r.year.map { "(\($0))" } ?? "")")
                        Text(r.overview ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }.buttonStyle(.plain)
            }
            HStack { Spacer(); Button("Cancel") { dismiss() } }
        }
        .padding(20).frame(width: 520, height: 460)
        .onAppear { query = title.name; search() }
    }

    private func search() {
        guard let key = UserDefaults.standard.string(forKey: "tmdbKey"), !key.isEmpty else { error = "Add your TMDB key in Settings first."; return }
        Task {
            do { results = try await TMDBClient(key: key).search(query, kind: title.kind, year: nil); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
