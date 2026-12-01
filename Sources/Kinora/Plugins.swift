import Foundation

/// A Kinora plugin is an mpv script (Lua or JavaScript) kept in ~/Library/Application Support/Kinora/Plugins.
/// It is either a single `name.lua` / `name.js` file or a folder with a `main.lua` / `main.js` inside.
struct Plugin: Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
}

enum Plugins {
    static let disabledKey = "disabledPlugins"

    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Kinora/Plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static var disabled: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: disabledKey) }
    }

    static func discover() -> [Plugin] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items.compactMap { u in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
            if isDir.boolValue {
                let has = ["main.lua", "main.js"].contains { FileManager.default.fileExists(atPath: u.appendingPathComponent($0).path) }
                return has ? Plugin(name: u.lastPathComponent, path: u.path) : nil
            }
            return ["lua", "js"].contains(u.pathExtension.lowercased()) ? Plugin(name: u.deletingPathExtension().lastPathComponent, path: u.path) : nil
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Paths handed to mpv's `scripts` option at startup.
    static func enabledPaths() -> [String] { discover().filter { !disabled.contains($0.name) }.map(\.path) }
}
