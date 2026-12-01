import SwiftUI
import AppKit

struct PlayerView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var p: MPVPlayer
    @EnvironmentObject var thumbs: Thumbnailer
    @EnvironmentObject var torrents: TorrentManager
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrub: Double?
    @State private var monitor: Any?
    @State private var scrollMonitor: Any?
    @State private var rightMonitor: Any?
    @State private var fullscreen = false
    @AppStorage("seekStep") private var seekStep = 10
    @AppStorage("seekLongStep") private var seekLongStep = 30
    @AppStorage("hideDelay") private var hideDelay = 2.5
    @AppStorage("volumeStep") private var volumeStep = 5
    @State private var hud: HUD?
    @State private var overTop = false
    @State private var offerLeft = 1.0
    @State private var transitioning = false   // glass blur over video is costly while the window resizes
    @State private var overBottom = false
    @State private var hudTask: Task<Void, Never>?
    @State private var showQueue = false
    @State private var showAdjust = false
    @State private var searchSubs = false

    var body: some View {
        ZStack {
            Color.black
            MPVSurface(player: p)
            if !p.hasVideo && p.duration > 0 { MusicBackdrop() }
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) { toggleFullscreen() }
                .onTapGesture { p.togglePause(); poke() }
            let visible = controlsVisible
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 130)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 210)
            }
            .opacity(visible ? 1 : 0).allowsHitTesting(false)
            VStack {
                if visible && !app.mini {
                    topBar.padding(.horizontal, 28).padding(.top, fullscreen ? 56 : 18)   // fullscreen: clear the auto-hiding menu bar
                        .onHover { overTop = $0; poke() }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                if visible && app.mini {
                    miniControls.padding(10)
                        .onHover { overBottom = $0; poke() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if visible {
                    controls.padding(.horizontal, 28).padding(.bottom, 24)
                        .onHover { overBottom = $0; poke() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if let at = app.resumeOffer {
                VStack {
                    Spacer()
                    HStack(spacing: 14) {
                        ZStack {   // 5 s countdown ring
                            Circle().stroke(.white.opacity(0.25), lineWidth: 3)
                            Circle().trim(from: 0, to: offerLeft).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .bold))
                        }
                        .frame(width: 24, height: 24)
                        Text("Resumed at \(formatTime(at))").font(.callout.weight(.medium)).monospacedDigit()
                        Button { p.seek(to: 0); app.resumeOffer = nil } label: {
                            Text("Start Over").font(.callout.weight(.semibold)).padding(.horizontal, 14).frame(height: 34).contentShape(Capsule())
                        }
                        .buttonStyle(PressStyle()).glassEffect(.regular.tint(.white.opacity(0.18)).interactive(), in: .capsule)
                    }
                    .padding(.leading, 20).padding(.trailing, 8).frame(height: 48)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, visible ? 190 : 48)
                    .animation(.spring(duration: 0.45, bounce: 0.12), value: visible)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: at) {
                    offerLeft = 1
                    withAnimation(.linear(duration: 5)) { offerLeft = 0 }
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { withAnimation(.spring(duration: 0.4)) { app.resumeOffer = nil } }
                }
            }
            if let skip {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button { doSkip(skip) } label: {
                            Label(skip.title, systemImage: skip.symbol).font(.callout.weight(.semibold)).padding(.horizontal, 18).frame(height: 40).contentShape(Capsule())
                        }
                        .buttonStyle(PressStyle()).glassEffect(.regular.interactive(), in: .capsule)
                        .padding(.trailing, 28).padding(.bottom, visible ? 190 : 48)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if showQueue && app.queue.count > 1 {
                HStack { Spacer(); QueuePanel(close: { showQueue = false }).padding(.top, fullscreen ? 56 : 80).padding(.trailing, 20).padding(.bottom, 130) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let hud {
                HStack(spacing: 14) {
                    Image(systemName: hud.symbol).font(.system(size: 28, weight: .medium))
                        .contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: hud.id)
                    Text(hud.text).font(.title3.weight(.semibold)).monospacedDigit()
                    if let f = hud.progress {
                        Capsule().fill(.white.opacity(0.3)).frame(width: 90, height: 6)
                            .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 90 * f, height: 6) }
                    }
                }
                .padding(.horizontal, 26).padding(.vertical, 16)
                .glassEffect(.regular, in: .capsule)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .animation(.spring(duration: 0.45, bounce: 0.12), value: showControls || p.paused)
        .animation(.spring(duration: 0.3, bounce: 0.25), value: hud)
        .animation(.spring(duration: 0.4, bounce: 0.15), value: showQueue)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: skip)
        .onContinuousHover { phase in if case .active = phase { poke() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in fullscreen = true; transitioning = false; poke() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in fullscreen = false; transitioning = false; poke() }
        .onChange(of: controlsVisible) { _, v in liftSubtitles(v) }
        .sheet(isPresented: $searchSubs) { SubtitleSearchSheet() }
        .onAppear { poke(); installKeys(); fullscreen = window?.styleMask.contains(.fullScreen) == true }
        .onDisappear {
            [monitor, scrollMonitor, rightMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
            monitor = nil; scrollMonitor = nil; rightMonitor = nil
        }
    }

    private var skip: SkipOffer? {
        guard !app.mini, app.queue.indices.contains(app.queueIndex), !app.queue[app.queueIndex].live else { return nil }
        return SkipOffer.make(chapters: p.chapters, position: p.position, duration: p.duration, hasNext: app.queueIndex + 1 < app.queue.count,
                              learned: p.introEnd > 0 ? (p.introStart, p.introEnd) : nil)
    }

    private func doSkip(_ s: SkipOffer) { if let t = s.seekTo { p.seek(to: t) } else { app.playNext() } }

    private var controlsVisible: Bool { (showControls || p.paused) && !transitioning }

    // MARK: pieces

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { app.stop() } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(Circle()) }
                .buttonStyle(PressStyle()).glassEffect(.regular.interactive(), in: .circle).help("Back to library (Esc)")
            HStack(spacing: 8) {
                Text(titleText).font(.headline).lineLimit(1)
                if !p.mediaInfo.isEmpty { Text(p.mediaInfo).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 20).frame(height: 44)
            .glassEffect(.regular, in: .capsule)
            if let t = torrents.state, t.playing {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("\(TorrentManager.speed(t.rate)) · \(t.peers) peers · \(Int(t.progress * 100))%").monospacedDigit()
                }
                .font(.subheadline).padding(.horizontal, 16).frame(height: 44)
                .glassEffect(.regular, in: .capsule)
            }
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                IconButton(symbol: "minus", size: 40) { afterLeavingFullscreen { $0.miniaturize(nil) } }.help("Minimize")
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", size: 40) { toggleFullscreen() }.help("Fullscreen (F)")
                IconButton(symbol: "xmark", size: 40) { closeWindow() }.help("Close video and window")
            }
            .padding(.horizontal, 4).frame(height: 44)
            .glassEffect(.regular, in: .capsule)
        }
    }

    private var miniControls: some View {
        HStack(spacing: 6) {
            IconButton(symbol: p.paused ? "play.fill" : "pause.fill", size: 34) { p.togglePause() }
            ScrubBar(value: scrub ?? p.position, range: 0...max(p.duration, 1), onChange: { scrub = $0 }, onCommit: { p.seek(to: $0); scrub = nil })
            IconButton(symbol: "arrow.up.left.and.arrow.down.right.circle", size: 34) { app.toggleMini() }.help("Exit mini player")
        }
        .padding(.horizontal, 8)
        .glassEffect(.regular, in: .capsule)
        .tint(.white)
    }

    private var titleText: String {
        guard let t = app.currentTitle else { return (!p.hasVideo ? p.tags.title.nonEmptyValue : nil) ?? app.currentEntry?.name ?? "" }
        guard let i = app.currentItem, let code = i.code else { return t.name }
        return "\(t.name) · \(code)" + (i.name.map { " · \($0)" } ?? "")
    }

    private var controls: some View {
        let pos = scrub ?? p.position
        return VStack(spacing: 4) {
            if p.duration > 0 {
                HStack(spacing: 14) {
                    Text(formatTime(pos)).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
                    ScrubBar(value: pos, range: 0...max(p.duration, 1), marks: p.chapters.dropFirst().map(\.time),
                             preview: p.hasVideo ? thumbs.image : nil, onHover: { if let t = $0 { thumbs.request(t) } },
                             onChange: { scrub = $0 }, onCommit: { p.seek(to: $0); scrub = nil })
                    Text("-" + formatTime(p.duration - pos)).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 44, alignment: .leading)
                }
                .font(.callout)
            } else {
                HStack(spacing: 8) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text(app.currentEntry?.live == true ? "LIVE" : "Loading…").font(.caption.weight(.bold)).tracking(1.2)
                    Text(formatTime(p.position)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                .frame(height: 28)
            }
            ZStack {
                HStack(spacing: 8) {
                    IconButton(symbol: p.muted || p.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", size: 40) { p.command(["cycle", "mute"]) }
                    ScrubBar(value: p.muted ? 0 : p.volume, range: 0...200, onChange: { if p.muted { p.setFlag("mute", false) }; p.setVolume($0) }, onCommit: nil).frame(width: 96)
                    Spacer()
                    speedMenu
                    if p.hasVideo { trackMenu("captions.bubble", "Subtitles", "sub", withOff: true) }
                    trackMenu("waveform", "Audio", "audio", withOff: false)
                    if !p.chapters.isEmpty { chapterMenu }
                    if app.queue.count > 1 { IconButton(symbol: "list.triangle", size: 40) { showQueue.toggle() }.help("Up next (P)") }
                    IconButton(symbol: "slider.horizontal.3", size: 40) { showAdjust.toggle() }.help("Picture and sound")
                        .popover(isPresented: $showAdjust, arrowEdge: .top) { AdjustPanel() }
                    if p.hasVideo { IconButton(symbol: "camera", size: 40) { takeScreenshot() }.help("Screenshot (S)") }
                }
                HStack(spacing: 10) {
                    if app.queue.count > 1 { IconButton(symbol: "backward.end.fill", size: 46) { app.playPrevious() }.disabled(app.queueIndex == 0).help("Previous") }
                    IconButton(symbol: "gobackward.\(seekStep)", size: 46) { p.seek(by: -Double(seekStep)) }
                    Button { p.togglePause() } label: {
                        Image(systemName: p.paused ? "play.fill" : "pause.fill").font(.system(size: 24)).contentTransition(.symbolEffect(.replace))
                            .frame(width: 60, height: 60).contentShape(Circle())
                    }
                    .buttonStyle(PressStyle()).glassEffect(.regular.interactive(), in: .circle)
                    IconButton(symbol: "goforward.\(seekStep)", size: 46) { p.seek(by: Double(seekStep)) }
                    if app.queue.count > 1 { IconButton(symbol: "forward.end.fill", size: 46) { app.playNext() }.disabled(app.queueIndex + 1 >= app.queue.count).help("Next (N)") }
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)
        .frame(maxWidth: 880)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .tint(.white)
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) { s in
                Button((p.speed == s ? "✓ " : "") + String(format: "%g×", s)) { p.setSpeed(s) }
            }
        } label: { HoverLabel(width: 52) { Text(String(format: "%g×", p.speed)).font(.callout.weight(.semibold)).monospacedDigit() } }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden).fixedSize().help("Speed")
    }

    private func trackMenu(_ symbol: String, _ label: String, _ type: String, withOff: Bool) -> some View {
        Menu { trackItems(type, withOff: withOff) } label: {
            HoverLabel(width: 40) { Image(systemName: symbol).font(.system(size: 17, weight: .medium)) }
        }
        .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden).fixedSize().help(label)
    }

    @ViewBuilder private func trackItems(_ type: String, withOff: Bool) -> some View {
        let tracks = p.tracks.filter { $0.type == type }
        if withOff { Button((tracks.contains { $0.selected } ? "" : "✓ ") + "Off") { p.disableSubs() } }
        ForEach(tracks) { t in Button((t.selected ? "✓ " : "") + t.label) { p.select(t) } }
        Divider()
        if type == "sub" { Button("Add Subtitle File…") { addSubtitle() }; Button("Search Online…") { searchSubs = true } }
        Menu("Delay") {
            ForEach([-1.0, -0.1, 0, 0.1, 1.0], id: \.self) { d in
                Button(d == 0 ? "Reset" : String(format: "%+.1f s", d)) {
                    let prop = type == "sub" ? "sub-delay" : "audio-delay"
                    p.setString(prop, String(d == 0 ? 0 : (Double(p.string(prop)) ?? 0) + d))
                }
            }
        }
    }

    private func fillTracks(_ m: NSMenu, _ type: String, withOff: Bool) {
        let tracks = p.tracks.filter { $0.type == type }
        if withOff { m.add("Off", checked: !tracks.contains { $0.selected }) { p.disableSubs() } }
        tracks.forEach { t in m.add(t.label, checked: t.selected) { p.select(t) } }
        if tracks.isEmpty && !withOff { m.addItem(NSMenuItem(title: "No tracks", action: nil, keyEquivalent: "")) }
        m.addItem(.separator())
        if type == "sub" { m.add("Add Subtitle File…") { addSubtitle() }; m.add("Search Online…") { searchSubs = true } }
        m.sub("Delay") { d in
            for v in [-1.0, -0.1, 0.1, 1.0] {
                d.add(String(format: "%+.1f s", v)) {
                    let prop = type == "sub" ? "sub-delay" : "audio-delay"
                    p.setString(prop, String((Double(p.string(prop)) ?? 0) + v))
                }
            }
            d.add("Reset") { p.setString(type == "sub" ? "sub-delay" : "audio-delay", "0") }
        }
    }

    /// Right-click menu. Built fresh from current state each time and shown as a native menu.
    private func makeContextMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.add(p.paused ? "Play" : "Pause") { p.togglePause() }
        m.sub("Skip") { k in
            for (t, d) in [("Back 10 s", -10.0), ("Forward 10 s", 10), ("Back 30 s", -30), ("Forward 30 s", 30), ("Back 1 min", -60), ("Forward 1 min", 60)] { k.add(t) { p.seek(by: d) } }
            if app.queue.count > 1 { k.addItem(.separator()); k.add("Next") { app.playNext() }; k.add("Previous") { app.playPrevious() } }
        }
        if !p.chapters.isEmpty { m.sub("Chapters") { c in p.chapters.forEach { ch in c.add("\(formatTime(ch.time))  \(ch.title)") { p.seek(to: ch.time) } } } }
        m.sub("Speed") { sp in [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4].forEach { v in sp.add(String(format: "%g×", v), checked: p.speed == v) { p.setSpeed(v) } } }
        m.addItem(.separator())
        m.sub("Subtitles") { fillTracks($0, "sub", withOff: true) }
        m.sub("Audio") { fillTracks($0, "audio", withOff: false) }
        m.sub("Video") { v in
            v.sub("Aspect Ratio") { a in
                for (n, val) in [("Default", "-1"), ("16:9", "16:9"), ("4:3", "4:3"), ("21:9", "21:9"), ("1:1", "1:1")] { a.add(n) { p.setString("panscan", "0"); p.setString("video-aspect-override", val) } }
                a.add("Fill Window (Crop)") { p.setString("video-aspect-override", "-1"); p.setString("panscan", "1") }
            }
            v.add("Rotate 90°") { p.setString("video-rotate", String(((Int(p.string("video-rotate")) ?? 0) + 90) % 360)) }
            v.add("Deinterlace", checked: p.string("deinterlace") == "yes") { p.command(["cycle", "deinterlace"]) }
        }
        m.addItem(.separator())
        m.add("Loop Video", checked: p.string("loop-file") != "no") { p.command(["cycle-values", "loop-file", "inf", "no"]) }
        m.add("A–B Loop (press to set A, B, clear)") { p.command(["ab-loop"]) }
        m.add(app.mini ? "Exit Mini Player" : "Mini Player") { app.toggleMini() }
        m.add("Always on Top", checked: window?.level == .floating) { window?.level = window?.level == .floating ? .normal : .floating }
        m.addItem(.separator())
        m.add("Screenshot") { takeScreenshot() }
        if let path = app.nowPlaying?.path, path.hasPrefix("/") { m.add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } }
        m.add("Fullscreen") { toggleFullscreen() }
        m.addItem(.separator())
        m.add("Back to Library") { app.stop() }
        return m
    }

    private var chapterMenu: some View {
        Menu {
            ForEach(p.chapters) { c in Button("\(formatTime(c.time))  \(c.title)") { p.seek(to: c.time) } }
        } label: { HoverLabel(width: 40) { Image(systemName: "list.bullet").font(.system(size: 17, weight: .medium)) } }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden).fixedSize().help("Chapters")
    }

    // MARK: behavior

    private func addSubtitle() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["srt", "ass", "ssa", "vtt", "sub"].compactMap { .init(filenameExtension: $0) }
        if panel.runModal() == .OK, let u = panel.url { p.addSubtitle(u) }
    }

    private var window: NSWindow? { NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible } }

    /// Minimize and close need a normal window, so leave fullscreen first and run the action once it has finished.
    private func afterLeavingFullscreen(_ action: @escaping (NSWindow) -> Void) {
        guard let w = window else { return }
        guard w.styleMask.contains(.fullScreen) else { action(w); return }
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { _ in
            if let t = token { NotificationCenter.default.removeObserver(t) }
            action(w)
        }
        w.toggleFullScreen(nil)
    }

    private func closeWindow() { afterLeavingFullscreen { w in app.stop(); w.close() } }

    private func toggleFullscreen() {
        transitioning = true
        window?.toggleFullScreen(nil)
        Task { try? await Task.sleep(for: .seconds(1.5)); transitioning = false }   // fallback if no notification arrives
    }

    /// Brief centered toast for keyboard actions (seek, volume, speed).
    private func flash(_ symbol: String, _ text: String, progress: Double? = nil) {
        hud = HUD(symbol: symbol, text: text, progress: progress)
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(for: .seconds(0.9))
            if !Task.isCancelled { hud = nil }
        }
    }

    private func takeScreenshot() {
        if p.screenshot(name: titleText) != nil { flash("camera.fill", "Saved to Pictures/Kinora") }
        else { flash("exclamationmark.triangle.fill", "Screenshot failed") }
    }

    private func volumeSymbol(_ v: Double) -> String {
        v == 0 ? "speaker.slash.fill" : v < 70 ? "speaker.wave.1.fill" : v < 140 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    /// Keep subtitles clear of the glass panel: raise them while it is showing.
    private func liftSubtitles(_ lift: Bool) {
        let h = Double(window?.contentView?.bounds.height ?? 700)
        p.setString("sub-pos", String(Int(lift ? max(55, 100 - 190 / h * 100) : 100)))
    }

    private func poke() {
        showControls = true
        NSCursor.setHiddenUntilMouseMoves(false)
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(hideDelay))
            guard !Task.isCancelled, !overTop, !overBottom else { return }   // never hide under the pointer
            showControls = false
            if !p.paused { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    private func installKeys() {
        window?.isMovableByWindowBackground = true   // drag the window by the video
        rightMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { e in
            guard e.window === window, !app.showShortcuts, let view = e.window?.contentView else { return e }
            NSMenu.popUpContextMenu(makeContextMenu(), with: e, for: view)
            return nil
        }
        // Scroll: up/down changes volume, left/right seeks (like most players).
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard e.window === window, !app.showShortcuts, !(e.window?.firstResponder is NSText) else { return e }
            if abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) {
                let step = e.hasPreciseScrollingDeltas ? 0.4 : 3.0
                let v = min(200, max(0, p.volume + e.scrollingDeltaY * step))
                if p.muted { p.setFlag("mute", false) }
                p.setVolume(v); flash(volumeSymbol(v), "\(Int(v))%", progress: v / 200)
            } else if abs(e.scrollingDeltaX) > 2 {
                p.seek(by: e.scrollingDeltaX > 0 ? -2 : 2)   // shortcut: coarse 2 s steps per scroll event
            }
            return nil
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard !e.modifierFlags.contains(.command), NSApp.keyWindow?.firstResponder is NSText == false else { return e }
            // The shortcuts overview (RootView) owns "?" and, while it shows, every key: Esc must not also leave the player.
            guard !app.showShortcuts, e.characters != "?" else { return e }
            poke()
            if e.keyCode == 36 || e.keyCode == 76, let skip { doSkip(skip); return nil }   // Return / Enter, like the pill's tooltip on Windows and Linux
            guard let name = Keymap.name(for: e), let action = Keymap.action(for: name) else {
                // Plugins (mpv scripts) register their own key bindings; pass the key on to them.
                if !Plugins.enabledPaths().isEmpty, let k = e.charactersIgnoringModifiers, k.count == 1 { p.command(["keypress", e.modifierFlags.contains(.shift) ? k.uppercased() : k]) }
                return e
            }
            let long = e.modifierFlags.contains(.shift)
            switch action {
            case .playPause: let wasPaused = p.paused; p.togglePause(); flash(wasPaused ? "play.fill" : "pause.fill", wasPaused ? "Playing" : "Paused")
            case .seekBack: let n = long ? seekLongStep : seekStep; p.seek(by: -Double(n)); flash("gobackward.\(n)", "\(n) s")
            case .seekForward: let n = long ? seekLongStep : seekStep; p.seek(by: Double(n)); flash("goforward.\(n)", "\(n) s")
            case .volumeUp: let v = min(200, p.volume + Double(volumeStep)); p.setVolume(v); flash(volumeSymbol(v), "\(Int(v))%", progress: v / 200)
            case .volumeDown: let v = max(0, p.volume - Double(volumeStep)); p.setVolume(v); flash(volumeSymbol(v), "\(Int(v))%", progress: v / 200)
            case .back:
                if NSApp.keyWindow?.styleMask.contains(.fullScreen) == true { toggleFullscreen() } else { app.stop() }
            case .fullscreen: toggleFullscreen()
            case .mute: p.command(["cycle", "mute"]); let muted = p.string("mute") == "yes"; flash(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted ? "Muted" : "Sound on")
            case .next: app.playNext()
            case .queue: if app.queue.count > 1 { showQueue.toggle() }
            case .frameStep: p.frameStep()
            case .slower: let v = max(0.25, p.speed - 0.25); p.setSpeed(v); flash("gauge.with.dots.needle.67percent", String(format: "%g×", v))
            case .faster: let v = min(4, p.speed + 0.25); p.setSpeed(v); flash("gauge.with.dots.needle.67percent", String(format: "%g×", v))
            case .screenshot: if p.hasVideo { takeScreenshot() }
            }
            return nil
        }
    }
}


/// Icon with a hover highlight and a hit area that covers the whole circle.
struct HoverLabel<Content: View>: View {
    let width: CGFloat
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        content
            .frame(width: width, height: 40)
            .background(Capsule().fill(.white.opacity(hover ? 0.2 : 0)))
            .contentShape(Capsule())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 40
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium))
                .frame(width: size, height: size)
                .background(Circle().fill(.white.opacity(hover ? 0.2 : 0)))
                .scaleEffect(hover ? 1.08 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Thin white scrubber. The whole 28pt-tall strip is draggable; the knob shows on hover.
/// While hovering it shows the time under the pointer and, when given, a preview picture.
struct ScrubBar: View {
    let value: Double
    let range: ClosedRange<Double>
    var marks: [Double] = []
    var preview: NSImage?
    var onHover: ((Double?) -> Void)?
    let onChange: (Double) -> Void
    let onCommit: ((Double) -> Void)?
    @State private var hover = false
    @State private var dragging = false
    @State private var hoverX: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let span = range.upperBound - range.lowerBound
            let frac = span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
            let h: CGFloat = hover || dragging ? 8 : 5
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: h)
                Capsule().fill(.white).frame(width: w * frac, height: h)
                ForEach(marks, id: \.self) { m in
                    Rectangle().fill(.black.opacity(0.45)).frame(width: 2, height: h)
                        .offset(x: w * (m - range.lowerBound) / max(span, 1) - 1)
                }
                Circle().fill(.white).frame(width: 15, height: 15).shadow(color: .black.opacity(0.3), radius: 3)
                    .offset(x: w * frac - 7.5).opacity(hover || dragging ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if hover, onHover != nil {
                    let t = at(hoverX, w)
                    VStack(spacing: 4) {
                        if let preview { Image(nsImage: preview).resizable().scaledToFit().frame(width: 160).clipShape(RoundedRectangle(cornerRadius: 8)) }
                        Text(formatTime(t)).font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    .padding(6).glassEffect(.regular, in: .rect(cornerRadius: 12))
                    .fixedSize()
                    .offset(x: min(max(hoverX - 86, -40), w - 130), y: preview == nil ? -44 : -128)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in dragging = true; hoverX = g.location.x; onChange(at(g.location.x, w)) }
                .onEnded { g in onCommit?(at(g.location.x, w)); dragging = false })
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = true; hoverX = p.x; onHover?(at(p.x, w))
                case .ended: hover = false; onHover?(nil)
                }
            }
            .animation(.easeOut(duration: 0.12), value: h)
        }
        .frame(height: 28)
    }

    private func at(_ x: CGFloat, _ w: CGFloat) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * Double(min(max(x / w, 0), 1))
    }
}


/// Buttons squash slightly while pressed and spring back.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}


struct HUD: Equatable {
    let id = UUID()
    let symbol: String
    let text: String
    var progress: Double?
}


/// "Up next" list: the series episodes, playlist channels or folder files that follow the current one.
struct QueuePanel: View {
    @EnvironmentObject var app: AppModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Up Next").font(.headline)
                Spacer()
                IconButton(symbol: "xmark", size: 30, action: close)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(app.queue.enumerated()), id: \.element.id) { i, e in
                            Button { app.jump(to: i) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: i == app.queueIndex ? "speaker.wave.2.fill" : "play.fill")
                                        .font(.caption).frame(width: 16).opacity(i == app.queueIndex ? 1 : 0.35)
                                    Text(e.name).lineLimit(1).font(.callout.weight(i == app.queueIndex ? .semibold : .regular))
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
                                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(i == app.queueIndex ? 0.18 : 0)))
                            }
                            .buttonStyle(.plain).id(i)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 10)
                }
                .onAppear { proxy.scrollTo(app.queueIndex, anchor: .center) }
            }
        }
        .frame(width: 320).frame(maxHeight: 460)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .tint(.white)
    }
}


/// Shown for audio-only files: artwork-style background with title, artist and album.
struct MusicBackdrop: View {
    @EnvironmentObject var p: MPVPlayer
    @EnvironmentObject var app: AppModel

    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo.opacity(0.9), .purple.opacity(0.7), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 14) {
                Image(systemName: "music.note").font(.system(size: 72, weight: .light)).symbolEffect(.pulse, isActive: !p.paused)
                    .padding(40).glassEffect(.regular, in: .circle)
                Text(p.tags.title.isEmpty ? (app.currentEntry?.name ?? "") : p.tags.title).font(.title.weight(.semibold)).lineLimit(2)
                if !p.tags.artist.isEmpty { Text(p.tags.artist).font(.title3).foregroundStyle(.secondary) }
                if !p.tags.album.isEmpty { Text(p.tags.album).font(.callout).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center).padding(40)
        }
        .allowsHitTesting(false)
    }
}


private extension String { var nonEmptyValue: String? { isEmpty ? nil : self } }


/// Picture (brightness, contrast, ...) and sound (equalizer, loudness) adjustments.
struct AdjustPanel: View {
    @EnvironmentObject var p: MPVPlayer
    @AppStorage("eqPreset") private var eq = "flat"
    @AppStorage("normalizeAudio") private var normalize = false
    @State private var values: [String: Double] = [:]

    private let props: [(key: String, label: String, symbol: String)] = [
        ("brightness", "Brightness", "sun.max"), ("contrast", "Contrast", "circle.lefthalf.filled"),
        ("saturation", "Saturation", "drop"), ("gamma", "Gamma", "light.max"), ("hue", "Hue", "paintpalette"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if p.hasVideo {
                Text("Picture").font(.headline)
                ForEach(props, id: \.key) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).frame(width: 20)
                        Text(item.label).frame(width: 78, alignment: .leading)
                        Slider(value: Binding(get: { values[item.key] ?? 0 }, set: { values[item.key] = $0; p.setString(item.key, String(Int($0))) }), in: -100...100)
                        Text("\(Int(values[item.key] ?? 0))").monospacedDigit().frame(width: 34, alignment: .trailing)
                    }
                }
                Button("Reset Picture") { for i in props { values[i.key] = 0; p.setString(i.key, "0") } }.buttonStyle(.glass)
                Divider()
            }
            Text("Sound").font(.headline)
            Picker("Equalizer", selection: $eq) {
                Text("Flat").tag("flat"); Text("Bass boost").tag("bass"); Text("Treble boost").tag("treble")
                Text("Vocal").tag("vocal"); Text("Loudness").tag("loudness")
            }
            Toggle("Even out loudness", isOn: $normalize)
        }
        .padding(18).frame(width: 340)
        .onAppear { for i in props { values[i.key] = Double(p.string(i.key)) ?? 0 } }
    }
}
