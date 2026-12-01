import AppKit

/// Looks at the latest GitHub release and offers the download page when it is newer than this build.
enum Updater {
    private struct Release: Decodable { let tag_name: String; let html_url: String; let name: String? }

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    static func isNewer(_ tag: String, than version: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 } }
        let a = parts(tag), b = parts(version)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// `silent` keeps quiet when there is nothing new (the automatic check on launch).
    @MainActor static func check(silent: Bool) async {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/shahriyardx/kinora/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let release = try? await URLSession.shared.data(for: req).0
        guard let release = release.flatMap({ try? JSONDecoder().decode(Release.self, from: $0) }) else {
            if !silent { alert("Could not check for updates", "Check your internet connection and try again.") }
            return
        }
        if isNewer(release.tag_name, than: current) {
            let a = NSAlert()
            a.messageText = "Kinora \(release.tag_name) is available"
            a.informativeText = "You have \(current). Download the new version from GitHub and replace the app in Applications."
            a.addButton(withTitle: "Download")
            a.addButton(withTitle: "Later")
            if a.runModal() == .alertFirstButtonReturn, let u = URL(string: release.html_url) { NSWorkspace.shared.open(u) }
        } else if !silent {
            alert("You are up to date", "Kinora \(current) is the latest version.")
        }
    }

    @MainActor private static func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }
}
