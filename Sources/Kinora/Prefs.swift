import SwiftUI
import AppKit

/// Every user setting lives in UserDefaults under these keys (the Settings window uses @AppStorage with the same names).
enum Pref {
    static let defaults: [String: Any] = [
        // General
        "appearance": "system", "quitOnClose": false, "keepAwake": true, "autoCheckUpdates": true,
        // Playback
        "resumeMode": "resume", "autoplayNext": true, "seekStep": 10, "seekLongStep": 30, "defaultSpeed": 1.0, "hideDelay": 2.5,
        // Video
        "hwdec": "videotoolbox", "scaleQuality": "standard", "toneMapping": "auto", "deinterlace": false, "interpolation": false, "screenshotFormat": "png",
        // Audio
        "defaultVolume": 100.0, "rememberVolume": true, "lastVolume": 100.0, "volumeStep": 5, "normalizeAudio": false, "eqPreset": "flat", "audioChannels": "auto-safe", "alang": "",
        // Subtitles
        "slang": "", "subAuto": "fuzzy", "subFont": "", "subSize": 55.0, "subColor": "#FFFFFF", "subBorderColor": "#000000", "subBorderSize": 3.0,
        "subBackground": false, "subBold": false, "subOverrideASS": false,
        // Library / advanced
        "tmdbLanguage": "en-US", "keepTorrents": false, "syncRemoveMissing": true, "cacheMB": 200, "extraMPV": "",
    ]
    static func register() {
        UserDefaults.standard.register(defaults: defaults)
        // A GUI app starts with a minimal PATH, so mpv could not find yt-dlp or ffmpeg from Homebrew.
        let extra = "/opt/homebrew/bin:/usr/local/bin"
        setenv("PATH", extra + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"), 1)
    }
    static func resetAll() { defaults.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) } }
}

extension Color {
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&v)
        self.init(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
