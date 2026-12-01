import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { UserDefaults.standard.bool(forKey: "quitOnClose") }
}

@main
struct LumenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppModel()
    @AppStorage("appearance") private var appearance = "system"
    private var scheme: ColorScheme? { appearance == "dark" ? .dark : appearance == "light" ? .light : nil }

    init() { Pref.register() }

    var body: some Scene {
        // A single window: opening a file from Finder while Lumen runs reuses it instead of making a second one.
        Window("Lumen", id: "main") {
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

    var body: some View {
        ZStack {
            LibraryView()
            if app.nowPlaying != nil {
                // Removal is instant (no animation is applied when stop() clears it), otherwise the controls and last frame linger over the library.
                PlayerView().transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)), removal: .identity))
            }
        }
                .dropDestination(for: URL.self) { urls, _ in app.open(urls); return true }
    }
}
