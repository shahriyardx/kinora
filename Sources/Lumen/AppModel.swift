import SwiftUI
import Combine

@MainActor
final class AppModel: ObservableObject {
    let library = Library()
    let player = MPVPlayer()
    @Published var nowPlaying: (titleID: UUID, path: String)?
    /// Saved position we resumed from; the player offers "Start Over" for a few seconds.
    @Published var resumeOffer: Double?
    private var bag = Set<AnyCancellable>()
    private var awake: NSObjectProtocol?

    init() {
        player.onPosition = { [weak self] pos, dur in
            guard let self, let np = self.nowPlaying else { return }
            self.library.updateProgress(path: np.path, position: pos, duration: dur)
        }
        // Without this the display sleeps in the middle of a movie.
        player.$paused.sink { [weak self] _ in DispatchQueue.main.async { self?.updateAwake() } }.store(in: &bag)
        $nowPlaying.sink { [weak self] _ in DispatchQueue.main.async { self?.updateAwake() } }.store(in: &bag)
        player.$ended.filter { $0 }.sink { [weak self] _ in self?.playNext() }.store(in: &bag)
    }

    func play(_ titleID: UUID, _ item: Item) {
        withAnimation(.spring(duration: 0.5, bounce: 0.1)) { nowPlaying = (titleID, item.path) }
        let resume = item.inProgress && UserDefaults.standard.string(forKey: "resumeMode") != "restart"
        resumeOffer = resume ? item.position : nil
        player.load(URL(fileURLWithPath: item.path), start: resume ? item.position : 0)
    }

    /// Add dropped or opened files, then play the first one.
    func open(_ urls: [URL]) {
        let files = library.add(urls)
        guard let f = files.first, let t = library.titleContaining(path: f.path),
              let item = t.items.first(where: { $0.path == f.path }) else { return }
        play(t.id, item)
    }

    private func updateAwake() {
        let wanted = nowPlaying != nil && !player.paused && UserDefaults.standard.bool(forKey: "keepAwake")
        if wanted, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Playing video")
        } else if !wanted, let a = awake {
            ProcessInfo.processInfo.endActivity(a); awake = nil
        }
    }

    var currentTitle: Title? { nowPlaying.flatMap { library.title($0.titleID) } }
    var currentItem: Item? { currentTitle?.items.first { $0.path == nowPlaying?.path } }

    func playNext() {
        guard UserDefaults.standard.bool(forKey: "autoplayNext"), let t = currentTitle, t.kind == .series, let i = t.items.firstIndex(where: { $0.path == nowPlaying?.path }),
              i + 1 < t.items.count else { stop(); return }
        play(t.id, t.items[i + 1])
    }

    func stop() {
        if let np = nowPlaying, player.fileReady, player.duration > 0 {
            library.updateProgress(path: np.path, position: player.position, duration: player.duration)
        }
        player.stop()
        nowPlaying = nil
        resumeOffer = nil
        if let w = NSApp.keyWindow, w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Choose movies, episodes or folders"
        if panel.runModal() == .OK { library.add(panel.urls) }
    }
}
