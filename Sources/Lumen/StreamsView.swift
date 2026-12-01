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
            .toolbar {
                if !p.groups.isEmpty {
                    ToolbarItem {
                        Picker("Group", selection: $group) {
                            Text("All groups").tag(String?.none)
                            ForEach(p.groups, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    }
                }
                ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { Task { await streams.refresh(id) } }.disabled(streams.busy) }
            }
            .overlay { if shown.isEmpty { ContentUnavailableView("No channels", systemImage: "tv.slash") } }
        } else { ContentUnavailableView("Removed", systemImage: "trash") }
    }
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
            TextField("Paste a video link", text: $link).onSubmit(go)
            Text("Direct links, HLS streams, M3U playlists, and sites like YouTube (needs yt-dlp installed).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Play") { go() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(link.isEmpty)
            }
        }
        .padding(20).frame(width: 480)
        .onAppear { if let s = NSPasteboard.general.string(forType: .string), s.hasPrefix("http") { link = s } }
    }

    private func go() { app.openLink(link); dismiss() }
}
