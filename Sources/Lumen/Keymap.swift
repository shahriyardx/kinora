import AppKit

/// Player actions that can be bound to a key in Settings → Shortcuts.
enum PlayerAction: String, CaseIterable, Identifiable {
    case playPause, seekBack, seekForward, volumeUp, volumeDown, fullscreen, mute, next, queue, frameStep, slower, faster, screenshot, back
    var id: String { rawValue }

    var title: String {
        switch self {
        case .playPause: "Play / pause"
        case .seekBack: "Skip back"
        case .seekForward: "Skip forward"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        case .fullscreen: "Fullscreen"
        case .mute: "Mute"
        case .next: "Next in queue"
        case .queue: "Show Up Next"
        case .frameStep: "Next frame"
        case .slower: "Slower"
        case .faster: "Faster"
        case .screenshot: "Screenshot"
        case .back: "Leave fullscreen / back to library"
        }
    }

    var defaultKey: String {
        switch self {
        case .playPause: "space"
        case .seekBack: "left"
        case .seekForward: "right"
        case .volumeUp: "up"
        case .volumeDown: "down"
        case .fullscreen: "f"
        case .mute: "m"
        case .next: "n"
        case .queue: "p"
        case .frameStep: "."
        case .slower: "["
        case .faster: "]"
        case .screenshot: "s"
        case .back: "esc"
        }
    }
}

enum Keymap {
    private static let key = "keymap"

    /// A key's stable name: "space", "left", "f", "." ...
    static func name(for e: NSEvent) -> String? {
        switch e.keyCode {
        case 49: return "space"
        case 123: return "left"
        case 124: return "right"
        case 126: return "up"
        case 125: return "down"
        case 53: return "esc"
        case 36: return "return"
        case 48: return "tab"
        case 51: return "delete"
        default:
            guard let c = e.charactersIgnoringModifiers?.lowercased(), c.count == 1 else { return nil }
            return c
        }
    }

    private static var overrides: [String: String] { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }

    /// The key for an action; nil when the user cleared it.
    static func keyName(for a: PlayerAction) -> String? {
        let v = overrides[a.rawValue] ?? a.defaultKey
        return v.isEmpty ? nil : v
    }

    static func action(for keyName: String) -> PlayerAction? { PlayerAction.allCases.first { self.keyName(for: $0) == keyName } }

    /// Binds `keyName` to `a`. Another action using the same key loses it, so a key never does two things.
    static func set(_ keyName: String?, for a: PlayerAction) {
        var o = overrides
        if let keyName, let other = action(for: keyName), other != a { o[other.rawValue] = "" }
        o[a.rawValue] = keyName ?? ""
        UserDefaults.standard.set(o, forKey: key)
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }

    static func display(_ name: String?) -> String {
        guard let name else { return "None" }
        switch name {
        case "space": return "Space"
        case "left": return "←"
        case "right": return "→"
        case "up": return "↑"
        case "down": return "↓"
        case "esc": return "Esc"
        case "return": return "Return"
        case "tab": return "Tab"
        case "delete": return "⌫"
        default: return name.uppercased()
        }
    }
}
