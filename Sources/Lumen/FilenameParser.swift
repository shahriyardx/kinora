import Foundation

struct Parsed {
    var name: String
    var year: Int?
    var season: Int?
    var episode: Int?
    var kind: Kind { season != nil ? .series : .movie }
}

enum FilenameParser {
    static let videoExtensions: Set<String> = ["mkv", "mp4", "m4v", "avi", "mov", "wmv", "flv", "webm", "ts", "m2ts", "mpg", "mpeg", "ogv", "3gp", "vob"]

    private static let episodeRes = [#"(?i)\bS(\d{1,2})[ ]?E(\d{1,3})\b"#, #"(?i)\b(\d{1,2})x(\d{2,3})\b"#]
    private static let yearRe = #"\b(19|20)\d{2}\b"#
    private static let junkRe = #"(?i)\b(480p|576p|720p|1080p|1440p|2160p|4k|uhd|bluray|blu-ray|brrip|bdrip|web-?dl|web-?rip|hdrip|dvdrip|hdtv|x26[45]|h26[45]|hevc|remux|hdr10?\+?|dv|extended|unrated|proper|repack)\b"#

    static func parse(_ url: URL) -> Parsed {
        var base = url.deletingPathExtension().lastPathComponent
        base = base.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        base = base.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)

        for re in episodeRes {
            if let m = match(re, in: base), let s = Int(m.group(1)), let e = Int(m.group(2)) {
                var name = clean(String(base[..<m.range.lowerBound]))
                if name.isEmpty { name = folderName(url) }
                let (n, y) = splitYear(name)
                return Parsed(name: n, year: y, season: s, episode: e)
            }
        }
        // Movie: the year is the last 4-digit year before the quality tags ("Blade Runner 2049 2017 2160p").
        let head = match(junkRe, in: base).map { base[..<$0.range.lowerBound] } ?? base[...]
        var cut = head.endIndex
        var year: Int?
        if let m = allMatches(yearRe, in: String(head)).last(where: { $0.range.lowerBound > head.startIndex }) {
            cut = m.range.lowerBound
            year = Int(head[m.range])
        }
        var name = clean(String(base[..<cut]))
        if name.isEmpty { name = clean(base) }
        return Parsed(name: name, year: year)
    }

    private static func folderName(_ url: URL) -> String {
        var dir = url.deletingLastPathComponent()
        if dir.lastPathComponent.lowercased().hasPrefix("season") { dir = dir.deletingLastPathComponent() }
        return clean(dir.lastPathComponent.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression))
    }

    private static func splitYear(_ s: String) -> (String, Int?) {
        guard let m = allMatches(yearRe, in: s).last, m.range.lowerBound > s.startIndex else { return (s, nil) }
        return (clean(s.replacingCharacters(in: m.range, with: "")), Int(s[m.range]))
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"[()\-]"#, with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }

    struct Match {
        let range: Range<String.Index>
        let groups: [Range<String.Index>?]
        let source: String
        func group(_ i: Int) -> String { groups[i].map { String(source[$0]) } ?? "" }
    }

    private static func allMatches(_ pattern: String, in s: String) -> [Match] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { r in
            guard let range = Range(r.range, in: s) else { return nil }
            return Match(range: range, groups: (0..<r.numberOfRanges).map { Range(r.range(at: $0), in: s) }, source: s)
        }
    }
    private static func match(_ pattern: String, in s: String) -> Match? { allMatches(pattern, in: s).first }
}
