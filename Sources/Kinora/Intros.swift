import Foundation

/// Learned intros, same rules as the Windows/Linux app. Files rarely mark their intro, so when the user skips forward
/// early in an episode (0:45 to 2:15), the other episodes of that season offer "Skip Intro" over the same stretch.
/// Stored as intros.json next to the library: { "<folder>|S<season>": [start, end] }.
final class Intros {
    private var map: [String: [Double]]
    private let file: URL

    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kinora/intros.json")
        map = (try? JSONDecoder().decode([String: [Double]].self, from: Data(contentsOf: self.file))) ?? [:]
    }

    /// The season an episode file belongs to: its folder plus the season from its name. nil for files that are not episodes.
    static func key(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard let season = FilenameParser.parse(url).season else { return nil }
        return "\(url.deletingLastPathComponent().path)|S\(season)"
    }

    /// A forward jump that looks like skipping an intro: it starts in the first 10 minutes and jumps 20 seconds to 3 minutes.
    static func learned(before: Double, after: Double) -> (start: Double, end: Double)? {
        let jump = after - before
        return (0...600).contains(before) && (20...180).contains(jump) ? (before, after) : nil
    }

    func get(_ key: String) -> (start: Double, end: Double)? { map[key].map { ($0[0], $0[1]) } }

    func set(_ key: String, _ intro: (start: Double, end: Double)) {
        map[key] = [intro.start, intro.end]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(map) { try? d.write(to: file, options: .atomic) }
    }
}

/// The bottom-right button, from (first match wins):
/// 1. chapters named like that ("Intro", "Credits"); credits become "Next Episode" when the queue goes on;
/// 2. the season's learned intro;
/// 3. the last moments of an episode without a credits chapter, when a next episode is queued.
/// A post-credits scene still plays: the button only offers the jump.
struct SkipOffer: Equatable {
    enum Kind { case intro, credits }
    let kind: Kind
    let toNext: Bool
    /// Where "Skip" jumps to; nil for the next episode.
    let seekTo: Double?
    var title: String { kind == .intro ? "Skip Intro" : toNext ? "Next Episode" : "Skip Credits" }
    var symbol: String { toNext ? "forward.end.fill" : "chevron.right" }

    static func make(chapters: [Chapter], position: Double, duration: Double, hasNext: Bool, learned: (start: Double, end: Double)?) -> SkipOffer? {
        guard duration > 0 else { return nil }
        if let i = chapters.lastIndex(where: { $0.time <= position + 0.25 }) {
            let to = i + 1 < chapters.count ? chapters[i + 1].time : duration
            switch chapters[i].kind {
            case "intro": return SkipOffer(kind: .intro, toNext: false, seekTo: to)
            case "credits": return SkipOffer(kind: .credits, toNext: hasNext, seekTo: hasNext ? nil : to)
            default: break
            }
        }
        if let l = learned, l.end > 0, position >= l.start - 1, position < l.end - 3 { return SkipOffer(kind: .intro, toNext: false, seekTo: l.end) }
        let creditsChapter = chapters.contains { $0.kind == "credits" }
        if hasNext, !creditsChapter, duration > 300, duration - position < max(45, duration * 0.025) { return SkipOffer(kind: .credits, toNext: true, seekTo: nil) }
        return nil
    }
}
