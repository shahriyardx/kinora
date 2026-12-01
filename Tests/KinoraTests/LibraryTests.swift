import Testing
import Foundation
import SwiftUI
@testable import Kinora

@MainActor
@Suite struct LibraryTests {
    private func makeLibrary() throws -> (Library, URL) {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("kinora-test-\(UUID().uuidString)")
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

@Suite struct KeyCheckTests {
    @Test func statusLines() async {
        let works = await KeyCheck.run("TMDB") { "The key works." }
        #expect(works == KeyCheck(ok: true, text: "The key works."))
        let offline = await KeyCheck.run("TMDB") { throw URLError(.notConnectedToInternet) }
        #expect(offline == KeyCheck(ok: false, text: "Saved, but TMDB could not be reached to check it."))
        let slow = await KeyCheck.run("OpenSubtitles") { throw URLError(.timedOut) }
        #expect(slow == KeyCheck(ok: false, text: "Saved, but OpenSubtitles could not be reached to check it."))
        let rejected = await KeyCheck.run("TMDB") { throw TMDBError(message: "TMDB rejected the API key. Check it in Settings.") }
        #expect(rejected == KeyCheck(ok: false, text: "TMDB rejected the API key. Check it in Settings."))
    }

    @Test func openSubtitlesLogin() {
        #expect(OpenSubtitles.signedIn(Data(#"{"user":{"allowed_downloads":20,"level":"Sub leecher"},"token":"x"}"#.utf8))
                == "Signed in. You can download 20 subtitles a day.")
        #expect(OpenSubtitles.signedIn(Data(#"{"token":"x"}"#.utf8)) == "Signed in.")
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

    @Test func overviewShowsCurrentKeys() {
        Keymap.reset()
        defer { Keymap.reset() }
        #expect(ShortcutList.player().count == PlayerAction.allCases.count)
        #expect(ShortcutList.player().first == ShortcutRow(key: "Space", title: "Play / pause"))
        Keymap.set("k", for: .playPause)
        Keymap.set(nil, for: .mute)
        let rows = ShortcutList.player()
        #expect(rows.first == ShortcutRow(key: "K", title: "Play / pause"))
        #expect(rows.contains(ShortcutRow(key: "None", title: "Mute")))
        #expect(rows.contains(ShortcutRow(key: "←", title: "Skip back")))
    }
}

@MainActor @Suite struct FolderSyncTests {
    private func makeFolder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func addsNewFilesAndPrunesDeletedOnes() throws {
        let dir = try makeFolder()
        let lib = Library(file: FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString).json"), autoEnrich: false)
        let a = dir.appendingPathComponent("Heat (1995).mkv"), b = dir.appendingPathComponent("Alien (1979).mp4")
        FileManager.default.createFile(atPath: a.path, contents: Data())
        #expect(lib.sync(folders: [dir.path], removeMissing: true).added == 1)
        FileManager.default.createFile(atPath: b.path, contents: Data())
        #expect(lib.sync(folders: [dir.path], removeMissing: true) == (1, 0))   // only the new file counts
        try FileManager.default.removeItem(at: a)
        #expect(lib.sync(folders: [dir.path], removeMissing: true) == (0, 1))
        #expect(lib.titles.count == 1)
    }

    @Test func offlineFolderIsNeverPruned() throws {
        let dir = try makeFolder()
        let lib = Library(file: FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString).json"), autoEnrich: false)
        FileManager.default.createFile(atPath: dir.appendingPathComponent("Heat (1995).mkv").path, contents: Data())
        lib.sync(folders: [dir.path], removeMissing: true)
        try FileManager.default.removeItem(at: dir)   // like unplugging a drive
        #expect(lib.sync(folders: [dir.path], removeMissing: true) == (0, 0))
        #expect(lib.titles.count == 1)
    }

    @Test func keepsMissingFilesWhenToggleIsOff() throws {
        let dir = try makeFolder()
        let lib = Library(file: FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString).json"), autoEnrich: false)
        let f = dir.appendingPathComponent("Heat (1995).mkv")
        FileManager.default.createFile(atPath: f.path, contents: Data())
        lib.sync(folders: [dir.path], removeMissing: false)
        try FileManager.default.removeItem(at: f)
        #expect(lib.sync(folders: [dir.path], removeMissing: false) == (0, 0))
        #expect(lib.titles.count == 1)
    }
}
