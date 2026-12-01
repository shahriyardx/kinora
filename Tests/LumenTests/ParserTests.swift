import Testing
import Foundation
@testable import Lumen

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
