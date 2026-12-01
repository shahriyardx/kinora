import Testing
import Foundation
import SwiftUI
@testable import Lumen

@MainActor
@Suite struct LibraryTests {
    private func makeLibrary() throws -> (Library, URL) {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("lumen-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (Library(file: dir.appendingPathComponent("library.json"), autoEnrich: false), dir)
    }
    private func touch(_ dir: URL, _ path: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data())
        return url
    }

    @Test func groupsEpisodesIntoOneSortedSeries() throws {
        let (lib, dir) = try makeLibrary()
        for n in [3, 1, 2] { _ = try touch(dir, "Show/Season 1/Some.Show.S01E0\(n).mkv") }
        lib.add([dir.appendingPathComponent("Show")])
        #expect(lib.titles.count == 1)
        #expect(lib.titles[0].kind == .series)
        #expect(lib.titles[0].items.map(\.episode) == [1, 2, 3])
    }

    @Test func movieAndDuplicateAdds() throws {
        let (lib, dir) = try makeLibrary()
        let f = try touch(dir, "The.Matrix.1999.1080p.mkv")
        lib.add([f]); lib.add([f])
        #expect(lib.titles.count == 1)
        #expect(lib.titles[0].name == "The Matrix" && lib.titles[0].year == 1999)
    }

    @Test func progressResumeFinishAndRewatch() throws {
        let (lib, dir) = try makeLibrary()
        let f = try touch(dir, "Movie.2020.mkv")
        lib.add([f])
        let path = f.path
        lib.updateProgress(path: path, position: 600, duration: 6000)
        #expect(lib.titles[0].items[0].inProgress)                      // shows in Continue Watching
        lib.updateProgress(path: path, position: 5900, duration: 6000)
        #expect(lib.titles[0].items[0].watched && lib.titles[0].items[0].position == 0)
        lib.updateProgress(path: path, position: 1200, duration: 6000)   // rewatch
        #expect(!lib.titles[0].items[0].watched && lib.titles[0].items[0].inProgress)
    }

    @Test func resumeItemPicksInProgressThenFirstUnwatched() throws {
        let (lib, dir) = try makeLibrary()
        for n in 1...3 { _ = try touch(dir, "S/Show.S01E0\(n).mkv") }
        lib.add([dir.appendingPathComponent("S")])
        let paths = lib.titles[0].items.map(\.path)   // the folder scan may resolve symlinks (/var -> /private/var)
        lib.updateProgress(path: paths[0], position: 99, duration: 100)       // E1 finished
        #expect(lib.titles[0].resumeItem?.episode == 2)
        lib.updateProgress(path: paths[2], position: 300, duration: 1000)     // E3 in progress
        #expect(lib.titles[0].resumeItem?.episode == 3)
    }

    @Test func persistsToDisk() throws {
        let (lib, dir) = try makeLibrary()
        _ = try touch(dir, "Film.2018.mkv")
        lib.add([dir.appendingPathComponent("Film.2018.mkv")])
        let again = Library(file: dir.appendingPathComponent("library.json"), autoEnrich: false)
        #expect(again.titles.count == 1)
    }
}

@Suite struct HelperTests {
    @Test func timeFormatting() {
        #expect(formatTime(0) == "0:00")
        #expect(formatTime(65) == "1:05")
        #expect(formatTime(3725) == "1:02:05")
    }
    @Test func colorHexRoundTrip() {
        #expect(Color(hex: "#FF8800").hex == "#FF8800")
        #expect(Color(hex: "000000").hex == "#000000")
    }
}

@MainActor @Suite struct WishlistTests {
    @Test func addRemoveAndPersist() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("wish-\(UUID().uuidString).json")
        let w = Wishlist(file: f)
        let r = TMDBSearchResult(id: 7, title: "Heat", name: nil, release_date: "1995-12-15", first_air_date: nil, poster_path: nil, overview: "Cops and robbers", vote_average: 8.2)
        await w.add(r, kind: .movie)
        await w.add(r, kind: .movie)   // adding twice keeps one entry
        #expect(w.items.count == 1)
        #expect(w.contains(7, .movie))
        #expect(!w.contains(7, .series))   // same TMDB id, different kind
        #expect(Wishlist(file: f).items.first?.year == 1995)
        w.remove(7, .movie)
        #expect(w.items.isEmpty)
    }
}

@Suite(.serialized) struct KeymapTests {
    @Test func rebindClearsConflictsAndResets() {
        Keymap.reset()
        #expect(Keymap.action(for: "space") == .playPause)
        Keymap.set("k", for: .playPause)
        #expect(Keymap.action(for: "k") == .playPause)
        #expect(Keymap.action(for: "space") == nil)
        Keymap.set("k", for: .mute)   // taking an already used key unbinds the other action
        #expect(Keymap.action(for: "k") == .mute)
        #expect(Keymap.keyName(for: .playPause) == nil)
        Keymap.reset()
        #expect(Keymap.keyName(for: .playPause) == "space")
    }
}
