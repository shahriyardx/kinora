import SwiftUI
import AppKit

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            PlaybackTab().tabItem { Label("Playback", systemImage: "play.circle") }
            VideoTab().tabItem { Label("Video", systemImage: "film") }
            AudioTab().tabItem { Label("Audio", systemImage: "speaker.wave.2") }
            SubtitlesTab().tabItem { Label("Subtitles", systemImage: "captions.bubble") }
            LibraryTab().tabItem { Label("Library", systemImage: "books.vertical") }
            ShortcutsTab().tabItem { Label("Shortcuts", systemImage: "keyboard") }
            PluginsTab().tabItem { Label("Plugins", systemImage: "puzzlepiece.extension") }
            AdvancedTab().tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 640, height: 540)
    }
}

private struct GeneralTab: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("quitOnClose") private var quitOnClose = false
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("autoCheckUpdates") private var autoCheck = true

    var body: some View {
        Form {
            Section("Updates") {
                Toggle("Check for new versions on launch", isOn: $autoCheck)
                Button("Check Now") { Task { await Updater.check(silent: false) } }
            }
            Section("Interface") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system"); Text("Dark").tag("dark"); Text("Light").tag("light")
                }.pickerStyle(.segmented)
                Toggle("Quit Kinora when the last window closes", isOn: $quitOnClose)
            }
            Section("Power") {
                Toggle("Keep the display awake while playing", isOn: $keepAwake)
            }
        }.formStyle(.grouped)
    }
}

private struct PlaybackTab: View {
    @AppStorage("resumeMode") private var resumeMode = "resume"
    @AppStorage("autoplayNext") private var autoplayNext = true
    @AppStorage("seekStep") private var seekStep = 10
    @AppStorage("seekLongStep") private var seekLongStep = 30
    @AppStorage("defaultSpeed") private var defaultSpeed = 1.0
    @AppStorage("hideDelay") private var hideDelay = 2.5

    var body: some View {
        Form {
            Section("Continue playback") {
                Picker("When a title was already started", selection: $resumeMode) {
                    Text("Resume, with a Start Over button").tag("resume")
                    Text("Always start from the beginning").tag("restart")
                }
                Toggle("Play the next episode automatically", isOn: $autoplayNext)
            }
            Section("Skipping") {
                Picker("Skip step (← →)", selection: $seekStep) { ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) seconds").tag($0) } }
                Picker("Long skip step (Shift + ← →)", selection: $seekLongStep) { ForEach([30, 60], id: \.self) { Text("\($0) seconds").tag($0) } }
            }
            Section("Playback") {
                Picker("Default speed", selection: $defaultSpeed) { ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { Text(String(format: "%g×", $0)).tag($0) } }
                Picker("Hide controls after", selection: $hideDelay) {
                    Text("1.5 seconds").tag(1.5); Text("2.5 seconds").tag(2.5); Text("4 seconds").tag(4.0); Text("6 seconds").tag(6.0); Text("Never").tag(3600.0)
                }
            }
        }.formStyle(.grouped)
    }
}

private struct VideoTab: View {
    @AppStorage("hwdec") private var hwdec = "videotoolbox"
    @AppStorage("scaleQuality") private var scaleQuality = "standard"
    @AppStorage("toneMapping") private var toneMapping = "auto"
    @AppStorage("deinterlace") private var deinterlace = false
    @AppStorage("interpolation") private var interpolation = false
    @AppStorage("screenshotFormat") private var screenshotFormat = "png"

    var body: some View {
        Form {
            Section("Decoding") {
                Picker("Hardware decoding", selection: $hwdec) {
                    Text("VideoToolbox (recommended)").tag("videotoolbox"); Text("Automatic").tag("auto-safe"); Text("Off (software)").tag("no")
                }
                Toggle("Deinterlace", isOn: $deinterlace)
            }
            Section("Picture") {
                Picker("Scaling quality", selection: $scaleQuality) {
                    Text("Fast").tag("fast"); Text("Standard").tag("standard"); Text("High (uses more GPU)").tag("high")
                }
                Picker("HDR to SDR tone mapping", selection: $toneMapping) {
                    Text("Automatic").tag("auto"); Text("BT.2390").tag("bt.2390"); Text("Hable").tag("hable"); Text("Mobius").tag("mobius"); Text("Reinhard").tag("reinhard")
                }
                Toggle("Smooth motion (frame interpolation)", isOn: $interpolation)
            }
            Section("Screenshots") {
                Picker("Format", selection: $screenshotFormat) { Text("PNG").tag("png"); Text("JPEG").tag("jpg") }.pickerStyle(.segmented)
                Text("Saved to Pictures/Kinora.").font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}

private struct AudioTab: View {
    @AppStorage("defaultVolume") private var defaultVolume = 100.0
    @AppStorage("rememberVolume") private var rememberVolume = true
    @AppStorage("volumeStep") private var volumeStep = 5
    @AppStorage("normalizeAudio") private var normalizeAudio = false
    @AppStorage("audioChannels") private var audioChannels = "auto-safe"
    @AppStorage("alang") private var alang = ""

    var body: some View {
        Form {
            Section("Volume") {
                Toggle("Remember the last volume", isOn: $rememberVolume)
                LabeledContent("Starting volume") {
                    HStack { Slider(value: $defaultVolume, in: 0...100, step: 5).frame(width: 200); Text("\(Int(defaultVolume))%").monospacedDigit().frame(width: 44, alignment: .trailing) }
                }.disabled(rememberVolume)
                Picker("Volume key step", selection: $volumeStep) { ForEach([1, 2, 5, 10], id: \.self) { Text("\($0)%").tag($0) } }
            }
            Section("Sound") {
                Toggle("Even out loud and quiet scenes (loudness normalization)", isOn: $normalizeAudio)
                Picker("Speaker layout", selection: $audioChannels) {
                    Text("Automatic").tag("auto-safe"); Text("Stereo").tag("stereo"); Text("5.1 surround").tag("5.1"); Text("7.1 surround").tag("7.1")
                }
            }
            Section("Language") {
                TextField("Preferred audio languages", text: $alang, prompt: Text("eng, hin, mal"))
                Text("Codes separated by commas, in order of preference. Leave empty to use the file's default track.").font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}

private struct SubtitlesTab: View {
    @AppStorage("slang") private var slang = ""
    @AppStorage("subAuto") private var subAuto = "fuzzy"
    @AppStorage("subFont") private var subFont = ""
    @AppStorage("subSize") private var subSize = 55.0
    @AppStorage("subColor") private var subColor = "#FFFFFF"
    @AppStorage("subBorderColor") private var subBorderColor = "#000000"
    @AppStorage("subBorderSize") private var subBorderSize = 3.0
    @AppStorage("subBackground") private var subBackground = false
    @AppStorage("subBold") private var subBold = false
    @AppStorage("subOverrideASS") private var subOverrideASS = false
    // Not @AppStorage: the fields are saved by "Check and save" only.
    @State private var osKey = UserDefaults.standard.string(forKey: "osKey") ?? ""
    @State private var osUser = UserDefaults.standard.string(forKey: "osUser") ?? ""
    @State private var osPass = Keychain.get("opensubtitles-password") ?? ""
    @State private var osBusy = false
    @State private var osStatus: KeyCheck?
    private let fonts = NSFontManager.shared.availableFontFamilies

    var body: some View {
        Form {
            Section {
                TextField("API key", text: $osKey)
                TextField("Username", text: $osUser)
                SecureField("Password", text: $osPass).onSubmit(checkOpenSubtitles)
                CheckLine(status: osStatus, busy: osBusy, action: checkOpenSubtitles)
            } header: { Text("OpenSubtitles (online search)") } footer: {
                Text("Create a free account and API consumer at opensubtitles.com. The password is kept in your Keychain.").font(.caption)
            }
            Section("Preview") {
                ZStack {
                    LinearGradient(colors: [.indigo.opacity(0.7), .orange.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text("The quick brown fox jumps over the lazy dog")
                        .font(subFont.isEmpty ? .system(size: subSize * 0.4, weight: subBold ? .bold : .regular) : .custom(subFont, size: subSize * 0.4))
                        .foregroundStyle(Color(hex: subColor))
                        .shadow(color: Color(hex: subBorderColor), radius: subBorderSize * 0.4)
                        .padding(.horizontal, subBackground ? 8 : 0).background(subBackground ? Color.black.opacity(0.6) : .clear)
                        .multilineTextAlignment(.center).padding()
                }.frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 12))
            }
            Section("Language") {
                TextField("Preferred subtitle languages", text: $slang, prompt: Text("eng, hin"))
                Picker("Load subtitle files from the folder", selection: $subAuto) {
                    Text("Off").tag("no"); Text("Exact same name").tag("exact"); Text("Similar name").tag("fuzzy"); Text("All subtitle files").tag("all")
                }
            }
            Section("Appearance") {
                Picker("Font", selection: $subFont) {
                    Text("Default").tag("")
                    ForEach(fonts, id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("Size") { HStack { Slider(value: $subSize, in: 25...100).frame(width: 200); Text("\(Int(subSize))").monospacedDigit().frame(width: 32, alignment: .trailing) } }
                ColorPicker("Text color", selection: Binding(get: { Color(hex: subColor) }, set: { subColor = $0.hex }), supportsOpacity: false)
                ColorPicker("Outline color", selection: Binding(get: { Color(hex: subBorderColor) }, set: { subBorderColor = $0.hex }), supportsOpacity: false)
                LabeledContent("Outline thickness") { Slider(value: $subBorderSize, in: 0...8).frame(width: 200) }
                Toggle("Bold", isOn: $subBold)
                Toggle("Dark box behind text", isOn: $subBackground)
                Toggle("Use my style for styled (ASS/SSA) subtitles", isOn: $subOverrideASS)
            }
        }.formStyle(.grouped)
    }

    private func checkOpenSubtitles() {
        guard !osBusy else { return }
        let key = osKey.trimmingCharacters(in: .whitespaces), user = osUser.trimmingCharacters(in: .whitespaces), pass = osPass
        UserDefaults.standard.set(key, forKey: "osKey")
        UserDefaults.standard.set(user, forKey: "osUser")
        if pass != (Keychain.get("opensubtitles-password") ?? "") { Keychain.set(pass, for: "opensubtitles-password") }
        osBusy = true
        Task {
            osStatus = key.isEmpty ? KeyCheck(ok: false, text: "Paste your API key first.")
                : await KeyCheck.run("OpenSubtitles") { try await OpenSubtitles(apiKey: key).check(user: user, password: pass) }
            osBusy = false
        }
    }
}

/// "Check and save" under a key's fields, with the result (or "Checking…") beside it.
private struct CheckLine: View {
    let status: KeyCheck?
    let busy: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            if busy { Text("Checking…").foregroundStyle(.secondary) }
            else if let status { Text(status.text).foregroundStyle(status.ok ? Color.green : Color.red).textSelection(.enabled) }
            Spacer()
            Button("Check and save", action: action).disabled(busy)
        }
        .font(.callout)
    }
}

private struct LibraryTab: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var app: AppModel
    @AppStorage("syncRemoveMissing") private var removeMissing = true
    @State private var key = UserDefaults.standard.string(forKey: "tmdbKey") ?? ""   // saved by "Check and save" only
    @State private var keyBusy = false
    @State private var keyStatus: KeyCheck?
    @AppStorage("tmdbLanguage") private var language = "en-US"
    @State private var confirm: String?
    private let languages = [("English (US)", "en-US"), ("English (UK)", "en-GB"), ("Hindi", "hi-IN"), ("Malayalam", "ml-IN"), ("Tamil", "ta-IN"), ("Telugu", "te-IN"),
                             ("Arabic", "ar-SA"), ("Spanish", "es-ES"), ("French", "fr-FR"), ("German", "de-DE"), ("Portuguese", "pt-BR"),
                             ("Russian", "ru-RU"), ("Japanese", "ja-JP"), ("Korean", "ko-KR"), ("Chinese", "zh-CN"), ("Turkish", "tr-TR")]

    var body: some View {
        Form {
            Section("TMDB") {
                SecureField("API key or read access token", text: $key).onSubmit(checkTMDB)
                CheckLine(status: keyStatus, busy: keyBusy, action: checkTMDB)
                Link("Get a free key at themoviedb.org", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                Picker("Metadata language", selection: $language) { ForEach(languages, id: \.1) { Text($0.0).tag($0.1) } }
                Text("Posters and details download once and are kept on this Mac, so your library works offline.").font(.callout).foregroundStyle(.secondary)
            }
            Section {
                if app.watchedFolders.isEmpty { Text("No folders watched.").foregroundStyle(.secondary) }
                ForEach(app.watchedFolders, id: \.self) { f in
                    LabeledContent {
                        Button("Remove", role: .destructive) { app.unwatch(f) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text((f as NSString).lastPathComponent)
                            Text(f).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                HStack {
                    Button("Add Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
                        if panel.runModal() == .OK { panel.urls.forEach { app.watch($0.path) } }
                    }
                    Button("Scan Now") { app.syncFolders() }.disabled(app.watchedFolders.isEmpty)
                    Spacer()
                    if let d = app.lastSync { Text("\(app.lastSyncSummary) · \(d.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
                }
                Toggle("Remove titles whose files were deleted", isOn: $removeMissing)
            } header: { Text("Watched folders") } footer: {
                Text("New movies and episodes added to these folders appear in your library automatically. A folder that is offline (like an unplugged drive) is never cleaned.").font(.caption)
            }
            Section("Maintenance") {
                Button("Refresh All Metadata and Artwork") { library.refreshAll(); confirm = "Refreshing in the background…" }
                Button("Clear Downloaded Images") { library.clearImages(); confirm = "Images cleared. Use Refresh to download them again." }
                Button("Clear Watch History", role: .destructive) { library.resetProgress(); confirm = "Watch history cleared." }
                if let confirm { Text(confirm).font(.callout).foregroundStyle(.secondary) }
            }
            Section { Text("This product uses the TMDB API but is not endorsed or certified by TMDB.").font(.footnote).foregroundStyle(.secondary) }
        }.formStyle(.grouped)
    }

    private func checkTMDB() {
        guard !keyBusy else { return }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(k, forKey: "tmdbKey")
        keyBusy = true
        Task {
            let r = k.isEmpty ? KeyCheck(ok: false, text: "Paste a key first.")
                : await KeyCheck.run("TMDB") { try await TMDBClient(key: k).check(); return "The key works." }
            keyStatus = r; keyBusy = false
            if r.ok { await library.enrichAll() }   // look up what was waiting for a key
        }
    }
}

private struct ShortcutsTab: View {
    @State private var version = 0   // bumped to redraw after a change
    @State private var recording: PlayerAction?
    @State private var monitor: Any?

    var body: some View {
        Form {
            Section {
                ForEach(PlayerAction.allCases) { a in
                    LabeledContent(a.title) {
                        Button(recording == a ? "Press a key…" : Keymap.display(Keymap.keyName(for: a))) { record(a) }
                            .buttonStyle(.bordered).frame(minWidth: 110)
                    }
                }
                Button("Reset to defaults") { Keymap.reset(); version += 1 }
            } header: { Text("Click a key to change it") } footer: {
                Text("Hold Shift with Skip for the long skip. Esc while recording cancels.").font(.caption)
            }
            Section("Mouse and menus (fixed)") {
                LabeledContent("Double-click") { Text("Fullscreen").foregroundStyle(.secondary) }
                LabeledContent("Scroll up / down") { Text("Volume").foregroundStyle(.secondary) }
                LabeledContent("Scroll left / right") { Text("Skip").foregroundStyle(.secondary) }
                LabeledContent("Right-click") { Text("Player menu").foregroundStyle(.secondary) }
                LabeledContent("⌘O  ⌘U  ⌘L") { Text("Add files, open URL, back to library").foregroundStyle(.secondary) }
                LabeledContent("⌥⌘M") { Text("Mini player").foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped).id(version)
    }

    private func record(_ a: PlayerAction) {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        recording = a
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            recording = nil
            if e.keyCode != 53, let n = Keymap.name(for: e) { Keymap.set(n, for: a); version += 1 }
            return nil
        }
    }
}

private struct AdvancedTab: View {
    @AppStorage("cacheMB") private var cacheMB = 200
    @AppStorage("extraMPV") private var extra = ""
    @AppStorage("keepTorrents") private var keepTorrents = false
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section("Torrents") {
                Toggle("Keep downloaded torrent files", isOn: $keepTorrents)
                Button("Clear torrent cache") { try? FileManager.default.removeItem(at: TorrentManager.cacheDir) }
            }
            Section("Buffering") {
                Stepper("Read-ahead buffer: \(cacheMB) MB", value: $cacheMB, in: 50...2000, step: 50)
            }
            Section("Extra mpv options") {
                TextEditor(text: $extra).font(.system(.body, design: .monospaced)).frame(height: 110)
                Text("One option per line as key=value, for example deband=yes. These are passed straight to mpv and can break playback.").font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Button("Show Data Folder in Finder") {
                    let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Kinora")
                    NSWorkspace.shared.activateFileViewerSelecting([d])
                }
                Button("Reset All Settings…", role: .destructive) { confirmReset = true }
                    .confirmationDialog("Reset every setting to its default?", isPresented: $confirmReset) {
                        Button("Reset All Settings", role: .destructive) { Pref.resetAll() }
                    }
            }
        }.formStyle(.grouped)
    }
}


private struct PluginsTab: View {
    @State private var plugins = Plugins.discover()
    @State private var disabled = Plugins.disabled
    @State private var changed = false

    var body: some View {
        Form {
            Section {
                if plugins.isEmpty {
                    Text("No plugins installed. Put mpv scripts (.lua or .js) in the Plugins folder.").foregroundStyle(.secondary)
                }
                ForEach(plugins) { p in
                    Toggle(p.name, isOn: Binding(get: { !disabled.contains(p.name) }, set: { on in
                        if on { disabled.remove(p.name) } else { disabled.insert(p.name) }
                        Plugins.disabled = disabled; changed = true
                    }))
                }
            } header: { Text("Installed") } footer: {
                if changed { Text("Restart Kinora for changes to take effect.").foregroundStyle(.orange) }
            }
            Section {
                Button("Open Plugins Folder") { NSWorkspace.shared.open(Plugins.dir) }
                Button("Rescan") { plugins = Plugins.discover() }
                Text("Plugins are mpv scripts. They run with full access to the player, so only install ones you trust.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}
