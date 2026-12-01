import SwiftUI

struct ShortcutRow: Hashable {
    let key: String
    let title: String
}

/// What the "?" overview lists.
enum ShortcutList {
    /// The player keys as bound in Settings → Shortcuts, so a rebound key shows as it is now.
    static func player() -> [ShortcutRow] { PlayerAction.allCases.map { ShortcutRow(key: Keymap.display(Keymap.keyName(for: $0)), title: $0.title) } }

    static let everywhere = [
        ShortcutRow(key: "⌘O", title: "Add to library"), ShortcutRow(key: "⌘U", title: "Open URL"), ShortcutRow(key: "⌘L", title: "Back to library"),
        ShortcutRow(key: "⌘← / →", title: "Skip 10 s"), ShortcutRow(key: "⌘[ / ]", title: "Slower / faster"), ShortcutRow(key: "⌘0", title: "Normal speed"),
        ShortcutRow(key: "⇧⌘N / P", title: "Next / previous"), ShortcutRow(key: "⌥⌘M", title: "Mini player"), ShortcutRow(key: "⌘,", title: "Settings"),
        ShortcutRow(key: "⇧ + skip key", title: "Long skip"), ShortcutRow(key: "Return", title: "Skip intro / credits (when shown)"),
        ShortcutRow(key: "?", title: "This overview"),
    ]

    static let mouse = [
        ShortcutRow(key: "Double-click", title: "Fullscreen"), ShortcutRow(key: "Click", title: "Play / pause"),
        ShortcutRow(key: "Scroll up / down", title: "Volume"), ShortcutRow(key: "Scroll left / right", title: "Skip"),
        ShortcutRow(key: "Right-click", title: "Player menu"), ShortcutRow(key: "Drag", title: "Move window"),
    ]
}

/// "?" in the player or the library: every key and mouse gesture. Esc, "?" or a click outside closes it (RootView handles the keys).
struct ShortcutsOverlay: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { app.showShortcuts = false }
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Keyboard Shortcuts").font(.title2.bold())
                    Spacer()
                    IconButton(symbol: "xmark", size: 32) { app.showShortcuts = false }.help("Close (Esc)")
                }
                ViewThatFits(in: .vertical) {
                    columns
                    ScrollView { columns }
                }
                Text("Change keys in Settings → Shortcuts.").font(.callout).foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: 720)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .padding(24)
        }
        .ignoresSafeArea()
    }

    private var columns: some View {
        HStack(alignment: .top, spacing: 32) {
            group("Player", ShortcutList.player())
            VStack(alignment: .leading, spacing: 18) {
                group("Everywhere", ShortcutList.everywhere)
                group("Mouse", ShortcutList.mouse)
            }
        }
    }

    private func group(_ title: String, _ rows: [ShortcutRow]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption.bold()).tracking(1.4).foregroundStyle(Color.accentColor).padding(.bottom, 4)
            ForEach(rows, id: \.self) { r in
                HStack(spacing: 12) {
                    Text(r.title).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(r.key).font(.callout.weight(.semibold))
                        .foregroundStyle(r.key == "None" ? Color.secondary : Color.primary)
                        .padding(.horizontal, 8).frame(minWidth: 28, minHeight: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
