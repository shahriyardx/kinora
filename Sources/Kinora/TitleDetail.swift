import SwiftUI

struct TitleDetail: View {
    let id: UUID
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var library: Library
    @State private var season = 1

    var body: some View {
        if let t = library.title(id) { detail(t) } else { ContentUnavailableView("Removed", systemImage: "trash") }
    }

    private func detail(_ t: Title) -> some View {
        let seasons = Set(t.items.compactMap(\.season)).sorted()
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 26) {
                    Poster(file: t.posterFile, name: t.name)
                        .frame(width: 210, height: 315)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(t.name).font(.largeTitle.bold())
                        Text(meta(t)).foregroundStyle(.secondary)
                        if !t.overview.isEmpty { Text(t.overview).lineSpacing(3) }
                        if !t.cast.isEmpty { Text("Starring " + t.cast.prefix(5).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary) }
                        if let r = t.resumeItem {
                            Button { app.play(t.id, r) } label: {
                                Label(r.inProgress ? "Resume" : "Play" + (r.code.map { " \($0)" } ?? ""), systemImage: "play.fill")
                                    .padding(.horizontal, 10)
                            }
                            .buttonStyle(.glassProminent).controlSize(.large)
                        }
                    }
                }
                if t.kind == .series {
                    if seasons.count > 1 {
                        Picker("Season", selection: $season) { ForEach(seasons, id: \.self) { Text("Season \($0)").tag($0) } }
                            .pickerStyle(.segmented).frame(maxWidth: 420)
                    }
                    VStack(spacing: 10) {
                        ForEach(t.items.filter { ($0.season ?? seasons.first ?? 1) == currentSeason(seasons) }) { item in
                            EpisodeRow(item: item) { app.play(t.id, item) }
                        }
                    }
                }
            }
            .padding(30)
        }
        .onAppear { season = t.resumeItem?.season ?? seasons.first ?? 1 }
        .navigationTitle(t.name)
    }

    private func currentSeason(_ seasons: [Int]) -> Int { seasons.contains(season) ? season : seasons.first ?? 1 }

    private func meta(_ t: Title) -> String {
        var parts: [String] = []
        if let y = t.year { parts.append(String(y)) }
        if let r = t.rating { parts.append("★ " + String(format: "%.1f", r)) }
        parts.append(contentsOf: t.genres.prefix(3))
        if t.status == .notFound { parts.append("No match found. Right-click the poster → Fix Match.") }
        if t.status == .pending { parts.append("Waiting for metadata") }
        return parts.joined(separator: " · ")
    }
}

struct EpisodeRow: View {
    let item: Item
    let play: () -> Void

    private var heading: String {
        switch (item.episode, item.name) {
        case let (e?, n?): "\(e). \(n)"
        case let (e?, nil): "Episode \(e)"
        default: item.name ?? URL(fileURLWithPath: item.path).lastPathComponent
        }
    }

    var body: some View {
        Button(action: play) {
            HStack(spacing: 14) {
                Group {
                    if let img = ImageStore.image(item.stillFile) { Image(nsImage: img).resizable().scaledToFill() }
                    else { Rectangle().fill(.quaternary).overlay(Image(systemName: "play.fill").foregroundStyle(.secondary)) }
                }
                .frame(width: 160, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottom) { if item.inProgress { ProgressView(value: item.fraction).tint(.white).padding(6) } }
                VStack(alignment: .leading, spacing: 4) {
                    Text(heading).font(.headline)
                    if let o = item.overview, !o.isEmpty { Text(o).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer()
                if item.watched { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary) }
            }
            .padding(10)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
        }
        .buttonStyle(PressStyle())
    }
}
