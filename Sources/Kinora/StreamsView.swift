import SwiftUI
import UniformTypeIdentifiers

struct PlaylistRef: Hashable { let id: UUID }

/// Streams sidebar page: saved M3U playlists. Opening one shows its channels.
struct StreamsView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var streams: StreamStore
    let search: String
    let add: () -> Void

    var body: some View {
        if streams.playlists.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 54)).foregroundStyle(.secondary)
                Text("Live TV and streams").font(.title2.weight(.semibold))
                Text("Add an M3U playlist (a link or a file) to browse channels. Use Open URL for a single stream or video link.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                HStack {
                    Button("Add Playlist") { add() }.buttonStyle(.glassProminent).controlSize(.large)
                    Button("Open URL") { app.showOpenURL = true }.buttonStyle(.glass).controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(streams.playlists) { p in
                    NavigationLink(value: PlaylistRef(id: p.id)) {
                        HStack(spacing: 14) {
                            Image(systemName: "list.bullet.rectangle.portrait").font(.title2).frame(width: 36).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.headline)
                                Text("\(p.channels.count) channels" + (p.groups.isEmpty ? "" : " · \(p.groups.count) groups"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .contextMenu {
                        Button("Refresh") { Task { await streams.refresh(p.id) } }
                        Button("Remove", role: .destructive) { streams.remove(p.id) }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let e = streams.error { Text(e).font(.callout).padding(10).glassEffect(.regular, in: .capsule).padding() }
            }
        }
    }
}

/// Channel list with group filter and search.
struct PlaylistView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var streams: StreamStore
    let id: UUID
    let search: String
    @State private var group: String?
    @State private var chipsHeight: CGFloat = 52

    var body: some View {
        if let p = streams.playlist(id) {
            let shown = p.channels.filter {
                (group == nil || $0.group == group) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
            }
            List(shown) { c in
                Button { app.playChannel(p, c) } label: {
                    HStack(spacing: 12) {
                        ChannelLogo(url: c.logo)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).lineLimit(1)
                            if let g = c.group { Text(g).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if c.live { Text("LIVE").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2).background(.red.opacity(0.85), in: Capsule()).foregroundStyle(.white) }
                    }
                    .padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(p.name)
            .safeAreaInset(edge: .top, spacing: 0) {
                if !p.groups.isEmpty {
                    // Chips wrap onto more lines; past about three lines the area scrolls vertically.
                    ScrollView(.vertical, showsIndicators: false) {
                        GlassEffectContainer(spacing: 8) {
                            FlowLayout(spacing: 8) {
                                chip("All", count: p.channels.count, selected: group == nil) { group = nil }
                                ForEach(p.groups, id: \.self) { g in
                                    chip(g, count: p.channels.filter { $0.group == g }.count, selected: group == g) { group = g }
                                }
                            }
                            .padding(.horizontal, 20).padding(.vertical, 10)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chipsHeight = $0 }
                        }
                    }
                    .frame(height: min(chipsHeight, 3 * 40 + 20))
                }
            }
            .toolbar {
                ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { Task { await streams.refresh(id) } }.disabled(streams.busy).help("Download the playlist again") }
            }
            .overlay { if shown.isEmpty { ContentUnavailableView("No channels", systemImage: "tv.slash") } }
        } else { ContentUnavailableView("Removed", systemImage: "trash") }
    }
}

/// Group filter pill. The selected one is filled; the others are quiet glass.
private func chip(_ title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 6) {
            Text(title).lineLimit(1)
            Text("\(count)").font(.caption2.weight(.semibold)).opacity(0.65)
        }
        .font(.callout.weight(selected ? .semibold : .regular))
        .padding(.horizontal, 14).frame(height: 32).contentShape(Capsule())
    }
    .buttonStyle(PressStyle())
    .glassEffect(selected ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .capsule)
    .animation(.spring(duration: 0.3, bounce: 0.25), value: selected)
}

struct ChannelLogo: View {
    let url: String?
    var body: some View {
        Group {
            if let url, let u = URL(string: url) {
                AsyncImage(url: u) { img in img.resizable().scaledToFit() } placeholder: { fallback }
            } else { fallback }
        }
        .frame(width: 44, height: 32)
    }
    private var fallback: some View { Image(systemName: "tv").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
}

struct AddPlaylistSheet: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var streams: StreamStore
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add M3U playlist").font(.headline)
            TextField("https://example.com/playlist.m3u", text: $link).onSubmit(go)
            if let e = streams.error { Text(e).font(.callout).foregroundStyle(.red) }
            HStack {
                Button("Choose File…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }
                    if panel.runModal() == .OK, let u = panel.url { link = u.path; go() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { go() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(link.isEmpty || streams.busy)
            }
        }
        .padding(20).frame(width: 480)
        .onAppear { streams.error = nil }
    }

    private func go() {
        Task {
            if let id = await streams.add(source: link.trimmingCharacters(in: .whitespaces)) { _ = id; dismiss() }
        }
    }
}

/// ⌘U: paste any video link (direct file, HLS, YouTube and other sites via yt-dlp) or an M3U playlist.
struct OpenURLSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open URL").font(.headline)
            TextField("Paste a video or magnet link", text: $link).onSubmit(go)
            Text("Direct links, HLS streams, M3U playlists, magnet links, .torrent files, and sites like YouTube (needs yt-dlp installed).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Play") { go() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(link.isEmpty)
            }
        }
        .padding(20).frame(width: 480)
        .onAppear { if let s = NSPasteboard.general.string(forType: .string), (s.hasPrefix("http") || s.hasPrefix("magnet:")) { link = s } }
    }

    private func go() { app.openLink(link); dismiss() }
}

/// Lays children out left to right and wraps to a new line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (frames, _) = arrange(subviews, width: bounds.width)
        for (v, f) in zip(subviews, frames) { v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: .unspecified) }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            x += s.width + spacing; rowH = max(rowH, s.height); maxX = max(maxX, x - spacing)
        }
        return (frames, CGSize(width: maxX, height: y + rowH))
    }
}
