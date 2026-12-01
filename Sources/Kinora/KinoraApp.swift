import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { UserDefaults.standard.bool(forKey: "quitOnClose") }
}

@main
struct KinoraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppModel()
    @AppStorage("appearance") private var appearance = "system"
    private var scheme: ColorScheme? { appearance == "dark" ? .dark : appearance == "light" ? .light : nil }

    init() { Self.migrateLumenFolders(); Pref.register() }

    /// The app was called Lumen until 0.2.0. Move its data folders once, before anything reads them; on failure the app starts fresh.
    private static func migrateLumenFolders() {
        let fm = FileManager.default
        for dir in [FileManager.SearchPathDirectory.applicationSupportDirectory, .cachesDirectory, .picturesDirectory] {
            let base = fm.urls(for: dir, in: .userDomainMask)[0]
            let old = base.appendingPathComponent("Lumen"), new = base.appendingPathComponent("Kinora")
            guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { continue }
            do { try fm.moveItem(at: old, to: new) } catch { NSLog("%@", "Kinora: could not move \(old.path): \(error.localizedDescription)") }
        }
    }

    var body: some Scene {
        // A single window: opening a file from Finder while Kinora runs reuses it instead of making a second one.
        Window("Kinora", id: "main") {
            RootView()
                .environmentObject(app)
                .environmentObject(app.library)
                .environmentObject(app.player)
                .environmentObject(app.streams)
                .environmentObject(app.wishlist)
                .environmentObject(app.thumbs)
                .environmentObject(app.torrents)
                .frame(minWidth: app.mini ? 240 : 900, minHeight: app.mini ? 140 : 560)
                .preferredColorScheme(scheme)
                .onOpenURL { $0.scheme == "magnet" ? app.openLink($0.absoluteString) : app.open([$0]) }
                .onAppear {
                    if UserDefaults.standard.bool(forKey: "autoCheckUpdates") { Task { await Updater.check(silent: true) } }
                    let files = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }.map { ($0.contains("://") || $0.hasPrefix("magnet:")) ? URL(string: $0)! : URL(fileURLWithPath: $0) }
                    if !files.isEmpty { app.open(files) }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandMenu("Playback") {
                Group {
                Button("Skip Back 10 s") { app.player.seek(by: -10) }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Skip Forward 10 s") { app.player.seek(by: 10) }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Faster") { app.player.setSpeed(min(4, app.player.speed + 0.25)) }.keyboardShortcut("]", modifiers: .command)
                Button("Slower") { app.player.setSpeed(max(0.25, app.player.speed - 0.25)) }.keyboardShortcut("[", modifiers: .command)
                Button("Normal Speed") { app.player.setSpeed(1) }.keyboardShortcut("0", modifiers: .command)
                Divider()
                Button("Next") { app.playNext() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Previous") { app.playPrevious() }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button(app.mini ? "Exit Mini Player" : "Mini Player") { app.toggleMini() }.keyboardShortcut("m", modifiers: [.command, .option])
                Button("Back to Library") { app.stop() }.keyboardShortcut("l", modifiers: .command)
                }
                .disabled(app.nowPlaying == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await Updater.check(silent: false) } }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add to Library…") { app.pickFiles() }.keyboardShortcut("o")
                Button("Open URL…") { app.showOpenURL = true }.keyboardShortcut("u")
            }
        }
        Settings { SettingsView().environmentObject(app).environmentObject(app.library).preferredColorScheme(scheme) }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel
    @State private var keyMonitor: Any?

    var body: some View {
        ZStack {
            LibraryView()
            if app.nowPlaying != nil {
                // Removal is instant (no animation is applied when stop() clears it), otherwise the controls and last frame linger over the library.
                PlayerView().transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)), removal: .identity))
            }
            if app.showShortcuts { ShortcutsOverlay().transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.15), value: app.showShortcuts)
                .dropDestination(for: URL.self) { urls, _ in app.open(urls); return true }
        .onAppear(perform: installShortcutsKey)
    }

    /// "?" opens the shortcuts overview in the library and the player. While it shows it takes every key,
    /// so Esc closes only the overview and does not also leave the player (PlayerView's own monitor stands aside).
    private func installShortcutsKey() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard !e.modifierFlags.contains(.command), NSApp.keyWindow?.firstResponder is NSText == false,
                  e.window?.identifier?.rawValue.contains("Settings") != true else { return e }
            if app.showShortcuts {
                if e.keyCode == 53 || e.characters == "?" { app.showShortcuts = false }
                return nil
            }
            if e.characters == "?", !app.mini { app.showShortcuts = true; return nil }
            return e
        }
    }
}
