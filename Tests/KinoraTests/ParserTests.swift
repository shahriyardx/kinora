import Testing
import Foundation
@testable import Kinora

@Suite struct ParserTests {
    @Test(arguments: [
        ("Blade.Runner.2049.2017.2160p.UHD.BluRay.x265.mkv", "Blade Runner 2049", 2017, nil, nil),
        ("The Matrix (1999) 1080p.mp4", "The Matrix", 1999, nil, nil),
        ("Dune.Part.Two.1080p.WEB-DL.mkv", "Dune Part Two", nil, nil, nil),
        ("Breaking.Bad.S02E05.720p.mkv", "Breaking Bad", nil, 2, 5),
        ("Planet Earth 2006 - 1x03 - Jungles.avi", "Planet Earth", 2006, 1, 3),
        ("[Group] Some_Show_S01E10 [1080p].mkv", "Some Show", nil, 1, 10),
    ] as [(String, String, Int?, Int?, Int?)])
    func parses(file: String, name: String, year: Int?, season: Int?, episode: Int?) {
        let p = FilenameParser.parse(URL(fileURLWithPath: "/m/" + file))
        #expect(p.name == name)
        #expect(p.year == year)
        #expect(p.season == season)
        #expect(p.episode == episode)
    }

    @Test func episodeNameFallsBackToFolder() {
        let p = FilenameParser.parse(URL(fileURLWithPath: "/tv/The Wire/Season 3/S03E04.mkv"))
        #expect(p.name == "The Wire")
        #expect(p.season == 3)
    }
}

@Suite struct M3UTests {
    @Test func webPlaylistKeepsOnlyNetworkChannels() {
        let c = M3U.parse("#EXTM3U\nhttps://a/x.ts\nfile:///etc/passwd\n/Users/me/v.mkv\n")
        #expect(M3U.allowed(c, source: "https://h/list.m3u").map(\.url) == ["https://a/x.ts"])
        #expect(M3U.allowed(c, source: "/Users/me/list.m3u").count == 3)
        let local = M3U.parse("#EXTM3U\nfile://evil/share/a.mkv\nfile:///%2F%2Fevil/a\nedl://x\nlavfi://sine\nfile:////evil/a\nvideos/a.mkv\nfile://localhost/Users/me/a.mkv\n")
        #expect(M3U.allowed(local, source: "/Users/me/list.m3u").map(\.url) == ["videos/a.mkv", "file://localhost/Users/me/a.mkv"])
    }
    @Test func parsesChannelsWithAttributes() {
        let text = """
        #EXTM3U
        #EXTINF:-1 tvg-id="a" tvg-logo="http://x/logo.png" group-title="News, World",BBC One, HD
        http://host/bbc.m3u8
        #EXTINF:5400,Some Movie
        http://host/movie.mp4
        http://host/plain.ts
        """
        let c = M3U.parse(text)
        #expect(c.count == 3)
        #expect(c[0].name == "BBC One, HD")
        #expect(c[0].group == "News, World")
        #expect(c[0].logo == "http://x/logo.png")
        #expect(c[0].live)
        #expect(!c[1].live)
        #expect(c[2].name == "plain.ts")
    }

    @Test func hlsManifestIsNotAChannelList() {
        #expect(!M3U.isChannelList("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg1.ts"))
        #expect(M3U.isChannelList("#EXTM3U\n#EXTINF:-1,Ch\nhttp://a/b"))
    }
}

@Suite struct SafeNameTests {
    @Test func cleansNames() {
        #expect(safeFileName("../a:b?.srt") == "-a-b-.srt")
        #expect(safeFileName("...") == "subtitle")
        #expect(safeFileName(".hidden") == "hidden")
    }
}

@Suite struct SeasonMatchTests {
    @Test func partsMapByName() {
        let s: [TMDBDetail.SeasonInfo] = [.init(season_number: 1, name: "Season 1"), .init(season_number: 2, name: "Part 3"), .init(season_number: 3, name: "Part 4")]
        #expect(TMDBDetail.season(for: 1, in: s) == 1)
        #expect(TMDBDetail.season(for: 3, in: s) == 2)
        #expect(TMDBDetail.season(for: 4, in: s) == 3)
        #expect(TMDBDetail.season(for: 5, in: s) == nil)
    }
}

@Suite struct FrameGrabberTests {
    @Test func nameIsStableAndGrabWorks() throws {
        #expect(FrameGrabber.frameName("/a/b.mkv") == FrameGrabber.frameName("/a/b.mkv"))
        #expect(FrameGrabber.frameName("/a/b.mkv").count == "frame_".count + 16 + ".jpg".count)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kinora-frames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let video = dir.appendingPathComponent("v.mp4").path
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=d=3:s=320x180:r=10", "-pix_fmt", "yuv420p", video]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { return }   // no ffmpeg on this machine
        let name = try #require(FrameGrabber.grab(path: video, into: dir))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path))
        #expect(FrameGrabber.grab(path: dir.appendingPathComponent("missing.mkv").path, into: dir) == nil)
    }
}

@Suite struct SkipTests {
    private func chapters(_ t: [(Double, String)]) -> [Chapter] { t.enumerated().map { Chapter(id: $0, time: $1.0, title: $1.1) } }

    @Test func chapterKinds() {
        for t in ["Intro", "Opening", "OP", "OP1", "Opening Song", "Recap", "Previously on…"] { #expect(Chapter(id: 0, time: 0, title: t).kind == "intro", "\(t)") }
        for t in ["Credits", "End Credits", "Ending", "ED", "ED2 - Song", "Outro"] { #expect(Chapter(id: 0, time: 0, title: t).kind == "credits", "\(t)") }
        for t in ["", "Chapter 1", "Ed's Story", "Operation", "Introduction to Algebra", "The End", "Episode"] { #expect(Chapter(id: 0, time: 0, title: t).kind == "", "\(t)") }
    }

    @Test func learnsEarlyForwardJumpsPerSeason() {
        #expect(Intros.learned(before: 45, after: 135)! == (45, 135))
        #expect(Intros.learned(before: 45, after: 55) == nil)
        #expect(Intros.learned(before: 45, after: 600) == nil)
        #expect(Intros.learned(before: 1500, after: 1590) == nil)
        #expect(Intros.learned(before: 135, after: 45) == nil)
        #expect(Intros.key("/tv/Lupin/Lupin.S04E02.1080p.mkv") == "/tv/Lupin|S4")
        #expect(Intros.key("/films/Inception.2010.mkv") == nil)
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("intros-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f) }
        Intros(file: f).set("/tv/Lupin|S4", (45, 135))
        #expect(Intros(file: f).get("/tv/Lupin|S4")! == (45, 135))
    }

    @Test func offers() {
        let c = chapters([(0, "Intro"), (15, "Episode"), (50, "Credits")])
        #expect(SkipOffer.make(chapters: c, position: 5, duration: 60, hasNext: true, learned: nil)?.title == "Skip Intro")
        #expect(SkipOffer.make(chapters: c, position: 5, duration: 60, hasNext: true, learned: nil)?.seekTo == 15)
        #expect(SkipOffer.make(chapters: c, position: 30, duration: 60, hasNext: true, learned: nil) == nil)
        #expect(SkipOffer.make(chapters: c, position: 55, duration: 60, hasNext: true, learned: nil)?.title == "Next Episode")
        #expect(SkipOffer.make(chapters: c, position: 55, duration: 60, hasNext: false, learned: nil)?.title == "Skip Credits")
        #expect(SkipOffer.make(chapters: [], position: 50, duration: 1400, hasNext: true, learned: (45, 135))?.seekTo == 135)
        #expect(SkipOffer.make(chapters: [], position: 140, duration: 1400, hasNext: true, learned: (45, 135)) == nil)
        #expect(SkipOffer.make(chapters: [], position: 1380, duration: 1400, hasNext: true, learned: nil)?.title == "Next Episode")
        #expect(SkipOffer.make(chapters: [], position: 1380, duration: 1400, hasNext: false, learned: nil) == nil)
    }
}
