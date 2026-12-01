import SwiftUI
import Combine

/// One entry in the play queue: a library file or a stream.
struct QueueEntry: Identifiable, Hashable {
    let id = UUID()
    var name: String
    /// What mpv opens: a file path or a URL.
    var target: String
    var titleID: UUID?
    var live = false
    var logo: String?
}

@MainActor
final class AppModel: ObservableObject {
    let library = Library()
    let player = MPVPlayer()
    let streams = StreamStore()
    let wishlist = Wishlist()
    let thumbs = Thumbnailer()
    let torrents = TorrentManager()
    private let watcher = FolderWatcher()
    @Published private(set) var watchedFolders: [String] = UserDefaults.standard.stringArray(forKey: "watchedFolders") ?? []
    @Published var lastSync: Date?
    @Published var lastSyncSummary = ""
    /// `titleID` is nil for streams and other things that are not in the library.
    @Published var nowPlaying: (titleID: UUID?, path: String)?
    @Published var queue: [QueueEntry] = []
    @Published var queueIndex = 0
    /// Lets other code (open URL, M3U files) switch the library sidebar.
    @Published var requestedSection: LibrarySection?
    @Published var showOpenURL = false
    /// The "?" keyboard shortcuts overview, over the library or the player.
    @Published var showShortcuts = false
    @Published var errorMessage: String?
    /// Saved position we resumed from; the player offers "Start Over" for a few seconds.
    @Published var resumeOffer: Double?
    private var bag = Set<AnyCancellable>()
    private var session: MediaSession?
    private var miniFrame: NSRect?
    @Published var mini = false
    private var awake: NSObjectProtocol?

    init() {
        defer { session = MediaSession(app: self) }
        player.onPosition = { [weak self] pos, dur in
            guard let self, let np = self.nowPlaying, np.titleID != nil else { return }
            self.library.updateProgress(path: np.path, position: pos, duration: dur)
        }
        // Without this the display sleeps in the middle of a movie.
        player.$paused.sink { [weak self] _ in DispatchQueue.main.async { self?.updateAwake() } }.store(in: &bag)
        $nowPlaying.sink { [weak self] _ in DispatchQueue.main.async { self?.updateAwake() } }.store(in: &bag)
        player.$failure.compactMap { $0 }.sink { [weak self] why in
            guard let self, let name = self.currentEntry?.name ?? self.nowPlaying?.path else { return }
            self.errorMessage = "Could not play “\(name)”: \(why)."
            self.stop()
        }.store(in: &bag)
        watcher.onChange = { [weak self] in
            self?.syncFolders()
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self?.syncFolders() }   // catches files that were still being copied
        }
        watcher.watch(watchedFolders)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.syncFolders() }
        // FSEvents is unreliable on network shares, so rescan now and then as well.
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in Task { @MainActor in self?.syncFolders() } }
        torrents.onReady = { [weak self] entries in self?.playStream(entries, at: 0) }
        torrents.onError = { [weak self] msg in self?.errorMessage = msg }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.torrents.stop() }
        }
        player.$ended.filter { $0 }.sink { [weak self] _ in self?.advance() }.store(in: &bag)
    }

    func play(_ titleID: UUID, _ item: Item) {
        if let t = library.title(titleID) {
            queue = t.items.map { QueueEntry(name: Self.label(t, $0), target: $0.path, titleID: titleID) }
            queueIndex = queue.firstIndex { $0.target == item.path } ?? 0
        }
        withAnimation(.spring(duration: 0.5, bounce: 0.1)) { nowPlaying = (titleID, item.path) }
        let resume = item.inProgress && UserDefaults.standard.string(forKey: "resumeMode") != "restart"
        resumeOffer = resume ? item.position : nil
        player.load(target: item.path, start: resume ? item.position : 0)
        thumbs.use(item.path)
    }

    static func label(_ t: Title, _ i: Item) -> String {
        guard let code = i.code else { return t.name }
        return "\(code) · " + (i.name ?? t.name)
    }

    /// Plays a stream or URL. `entries` becomes the queue, so next and previous walk through a playlist.
    func playStream(_ entries: [QueueEntry], at index: Int) {
        guard entries.indices.contains(index) else { return }
        queue = entries; queueIndex = index
        withAnimation(.spring(duration: 0.5, bounce: 0.1)) { nowPlaying = (nil, entries[index].target) }
        resumeOffer = nil
        player.load(target: entries[index].target)
        thumbs.use(entries[index].live ? nil : entries[index].target)
    }

    /// Add dropped or opened files, then play the first one. Links and playlists are handled too.
    func open(_ urls: [URL]) {
        if let link = urls.first(where: { !$0.isFileURL }) { openLink(link.absoluteString); return }
        let audio = urls.filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) }
        if !audio.isEmpty {   // music is played straight away and kept out of the movie library
            playStream(audio.map { QueueEntry(name: $0.deletingPathExtension().lastPathComponent, target: $0.path) }, at: 0)
            return
        }
        if let t = urls.first(where: { $0.pathExtension.lowercased() == "torrent" }) { torrents.start(t.path); return }
        let lists = urls.filter { ["m3u", "m3u8"].contains($0.pathExtension.lowercased()) }
        if let l = lists.first { importPlaylist(l.path); return }
        let files = library.add(urls)
        guard let f = files.first, let t = library.titleContaining(path: f.path),
              let item = t.items.first(where: { $0.path == f.path }) else { return }
        play(t.id, item)
    }

    static let audioExtensions: Set<String> = ["mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "aiff", "alac", "wma"]

    /// Shrinks the window into a small always-on-top player in the screen corner, and back.
    func toggleMini() {
        guard let w = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil); return }
        if let r = miniFrame {
            mini = false; miniFrame = nil
            w.level = .normal; w.resizeIncrements = NSSize(width: 1, height: 1); w.contentAspectRatio = NSSize(width: 0, height: 0)
            w.setFrame(r, display: true, animate: true)
        } else {
            miniFrame = w.frame; mini = true
            let vis = w.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
            let ratio = max(0.5, min(2.4, (Double(player.string("video-params/aspect")) ?? 16.0 / 9)))
            let width = 420.0
            w.level = .floating
            w.contentAspectRatio = NSSize(width: ratio, height: 1)
            w.setFrame(NSRect(x: vis.maxX - width - 16, y: vis.minY + 16, width: width, height: width / ratio), display: true, animate: true)
        }
    }

    /// Opens a pasted link: an M3U playlist is saved to Streams, anything else is played directly.
    func openLink(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if t.lowercased().hasPrefix("magnet:") { torrents.start(t); return }
        if t.lowercased().hasSuffix(".torrent"), let u = URL(string: t), u.scheme?.hasPrefix("http") == true {
            Task {
                // Torrent files are small; refuse anything bigger than 10 MB.
                guard let (data, resp) = try? await URLSession.shared.data(from: u), data.count <= 10_000_000, resp.expectedContentLength <= 10_000_000 else {
                    errorMessage = "Could not download that .torrent file (missing, or larger than 10 MB)."; return
                }
                let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Kinora/downloads", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let f = dir.appendingPathComponent(safeFileName(u.lastPathComponent, fallback: "download.torrent"))
                try? data.write(to: f); torrents.start(f.path)
            }
            return
        }
        let ext = (URL(string: t)?.pathExtension ?? "").lowercased()
        if ["m3u", "m3u8"].contains(ext) {
            Task {
                if let text = try? await StreamStore.fetch(t), !M3U.isChannelList(text) { playLink(t) }   // HLS manifest
                else { importPlaylist(t) }
            }
        } else { playLink(t) }
    }

    private func playLink(_ t: String) {
        let name = URL(string: t)?.host ?? t
        playStream([QueueEntry(name: name, target: t, live: false)], at: 0)
    }

    func importPlaylist(_ source: String) {
        Task {
            if await streams.add(source: source) != nil { requestedSection = .streams }
        }
    }

    func playChannel(_ p: Playlist, _ c: Channel) {
        let entries = p.channels.map { QueueEntry(name: $0.name, target: $0.url, live: $0.live, logo: $0.logo) }
        playStream(entries, at: p.channels.firstIndex(of: c) ?? 0)
    }

    private func updateAwake() {
        let wanted = nowPlaying != nil && !player.paused && UserDefaults.standard.bool(forKey: "keepAwake")
        if wanted, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Playing video")
        } else if !wanted, let a = awake {
            ProcessInfo.processInfo.endActivity(a); awake = nil
        }
    }

    var currentTitle: Title? { nowPlaying?.titleID.flatMap { library.title($0) } }
    var currentItem: Item? { currentTitle?.items.first { $0.path == nowPlaying?.path } }

    var currentEntry: QueueEntry? { queue.indices.contains(queueIndex) ? queue[queueIndex] : nil }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        let e = queue[i]
        if let tid = e.titleID, let item = library.title(tid)?.items.first(where: { $0.path == e.target }) { play(tid, item) }
        else { playStream(queue, at: i) }
    }
    func playNext() { if queueIndex + 1 < queue.count { jump(to: queueIndex + 1) } }
    func playPrevious() { if queueIndex > 0 { jump(to: queueIndex - 1) } }

    /// When a file ends: go to the next queue entry if the user wants that, else back to the library.
    private func advance() {
        if UserDefaults.standard.bool(forKey: "autoplayNext"), queueIndex + 1 < queue.count, currentEntry?.live != true { playNext() }
        else { stop() }
    }

    func stop() {
        if let np = nowPlaying, player.fileReady, player.duration > 0 {
            library.updateProgress(path: np.path, position: player.position, duration: player.duration)
        }
        player.stop()
        thumbs.use(nil)
        torrents.stop()
        nowPlaying = nil
        queue = []; queueIndex = 0
        if mini { toggleMini() }
        resumeOffer = nil
        if let w = NSApp.keyWindow, w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
    }

    func syncFolders() {
        guard !watchedFolders.isEmpty else { return }
        let r = library.sync(folders: watchedFolders, removeMissing: UserDefaults.standard.bool(forKey: "syncRemoveMissing"))
        lastSync = .now
        lastSyncSummary = r.added == 0 && r.removed == 0 ? "Up to date" : "\(r.added) added, \(r.removed) removed"
    }

    func watch(_ folder: String) {
        guard !watchedFolders.contains(folder) else { return }
        setWatched(watchedFolders + [folder])
        syncFolders()
    }

    func unwatch(_ folder: String) { setWatched(watchedFolders.filter { $0 != folder }) }

    private func setWatched(_ folders: [String]) {
        watchedFolders = folders
        UserDefaults.standard.set(folders, forKey: "watchedFolders")
        watcher.watch(folders)
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Choose movies, episodes or folders"
        guard panel.runModal() == .OK else { return }
        library.add(panel.urls)
        let folders = panel.urls.filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0.path, isDirectory: &d) && d.boolValue }
        guard !folders.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = folders.count == 1 ? "Keep “\(folders[0].lastPathComponent)” in sync?" : "Keep these folders in sync?"
        alert.informativeText = "Kinora can watch the folder and add new movies and episodes as soon as they appear."
        alert.addButton(withTitle: "Watch Folder")
        alert.addButton(withTitle: "Just Add Once")
        if alert.runModal() == .alertFirstButtonReturn { folders.forEach { watch($0.path) } }
    }
}
