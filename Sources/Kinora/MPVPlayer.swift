import Foundation
import CMPV

struct Track: Identifiable, Hashable {
    let id: Int
    let type: String   // audio | sub | video
    let title: String
    let lang: String
    var selected: Bool
    var label: String { [title, lang].filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty ?? "Track \(id)" }
}

struct Chapter: Identifiable {
    let id: Int; let time: Double; let title: String

    /// "intro", "credits" or "" (same rules as the Windows/Linux app). "OP"/"ED" count only in capitals, so "Ed's Story" stays a normal chapter.
    var kind: String {
        let words = title.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func has(_ names: [String], _ short: String) -> Bool {
            words.contains { names.contains($0.lowercased()) || $0.trimmingCharacters(in: .decimalDigits) == short }
        }
        if has(["intro", "opening", "recap", "previously"], "OP") { return "intro" }
        if has(["credits", "ending", "outro", "endcredits"], "ED") { return "credits" }
        return ""
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// Thin libmpv wrapper. All mpv calls run on the main thread; mpv wakes us via a callback.
final class MPVPlayer: ObservableObject {
    private(set) var handle: OpaquePointer!

    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var paused = true
    @Published var volume = 100.0
    @Published var muted = false
    @Published var speed = 1.0
    @Published var tracks: [Track] = []
    @Published var chapters: [Chapter] = []
    /// This season's learned intro (Skip Intro over [introStart, introEnd)); introEnd is 0 when there is none.
    @Published var introStart = 0.0
    @Published var introEnd = 0.0
    @Published var mediaInfo = ""
    /// Title / artist / album from the file tags, for audio-only playback.
    @Published var tags: (title: String, artist: String, album: String) = ("", "", "")
    @Published var hasVideo = true
    @Published var ended = false
    /// Set when mpv could not open or keep playing a file or stream; the app shows it and returns to the library.
    @Published var failure: String?

    var onPosition: ((Double, Double) -> Void)?
    private var lastSaved = 0.0
    /// True once mpv has started playing (after the resume seek). Earlier time-pos values are not real progress.
    private(set) var fileReady = false
    private let intros = Intros()
    private var introKey: String?
    private var seekFrom: Double?     // position when a seek started while playing
    private var seekLanded = false    // playback restarted after that seek: the next time-pos is where it landed

    init() {
        handle = mpv_create()
        for (k, v) in [("vo", "libmpv"), ("hwdec", "videotoolbox"), ("keep-open", "yes"),
                       ("input-default-bindings", "yes"), ("input-builtin-bindings", "no"), ("input-vo-keyboard", "no"), ("osc", "no"),
                       ("sub-auto", "fuzzy"), ("volume-max", "200"), ("hr-seek", "default"), ("cache", "yes"), ("demuxer-max-bytes", "200MiB"), ("demuxer-max-back-bytes", "100MiB"), ("demuxer-readahead-secs", "30"),
                       ("target-colorspace-hint", "yes")] {
            mpv_set_option_string(handle, k, v)
        }
        let scripts = Plugins.enabledPaths()
        if !scripts.isEmpty { mpv_set_option_string(handle, "scripts", scripts.joined(separator: ":")) }
        mpv_initialize(handle)
        applyPrefs()
        if CommandLine.arguments.contains("--mute") { setFlag("mute", true) }   // for automated testing: video plays silently
        let d = UserDefaults.standard
        setString("volume", String(d.bool(forKey: "rememberVolume") ? d.double(forKey: "lastVolume") : d.double(forKey: "defaultVolume")))
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleApply() }
        mpv_request_log_messages(handle, "warn")
        for (name, fmt) in [("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE),
                            ("pause", MPV_FORMAT_FLAG), ("mute", MPV_FORMAT_FLAG), ("volume", MPV_FORMAT_DOUBLE),
                            ("speed", MPV_FORMAT_DOUBLE), ("track-list", MPV_FORMAT_NONE),
                            ("chapter-list", MPV_FORMAT_NONE), ("eof-reached", MPV_FORMAT_FLAG)] {
            mpv_observe_property(handle, 0, name, fmt)
        }
        mpv_set_wakeup_callback(handle, { ctx in
            let me = Unmanaged<MPVPlayer>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { me.drainEvents() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit { mpv_terminate_destroy(handle) }

    // MARK: commands
    /// The video view sets this once its render context exists; loads wait for it.
    var renderReady = false {
        didSet { if renderReady, let p = pending { pending = nil; load(target: p.target, start: p.start) } }
    }
    weak var glView: MPVLayer?
    private var pending: (target: String, start: Double)?

    func load(_ url: URL, start: Double = 0) { load(target: url.isFileURL ? url.path : url.absoluteString, start: start) }

    /// `target` is a file path or any URL mpv understands (http, hls, rtsp, youtube links via yt-dlp).
    func load(target: String, start: Double = 0) {
        guard renderReady else { pending = (target, start); return }
        setFlag("pause", false)   // keep-open leaves mpv paused at the end of the previous file
        ended = false
        failure = nil
        fileReady = false
        introKey = Intros.key(target)
        let intro = introKey.flatMap { intros.get($0) }
        introStart = intro?.start ?? 0; introEnd = intro?.end ?? 0
        seekFrom = nil; seekLanded = false
        duration = 0
        position = start
        lastSaved = start
        command(["loadfile", target, "replace", "-1", start > 5 ? "start=\(start)" : "start=0"])
    }
    func togglePause() { setFlag("pause", !paused) }
    func seek(to t: Double) { command(["seek", String(t), "absolute"]) }
    func seek(by d: Double) { command(["seek", String(d), "relative+exact"]) }   // keyframe seeks overshoot short skips by seconds
    func setVolume(_ v: Double) { setString("volume", String(v)) }
    func setSpeed(_ s: Double) { setString("speed", String(s)) }
    func select(_ t: Track) { setString(t.type == "sub" ? "sid" : t.type == "audio" ? "aid" : "vid", String(t.id)) }
    func disableSubs() { setString("sid", "no") }
    func addSubtitle(_ url: URL) { command(["sub-add", url.path, "select"]) }
    func setSubDelay(_ s: Double) { setString("sub-delay", String(s)) }
    func setAudioDelay(_ s: Double) { setString("audio-delay", String(s)) }
    func frameStep() { command(["frame-step"]) }
    /// Saves the current frame (without subtitles/UI) to ~/Pictures/Kinora. Returns nil if mpv could not write it.
    func screenshot(name: String) -> URL? {
        let dir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Kinora", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = f.string(from: .now)
        let safe = name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        let url = dir.appendingPathComponent("\(safe) \(formatTime(position).replacingOccurrences(of: ":", with: ".")) \(stamp).\(UserDefaults.standard.string(forKey: "screenshotFormat") ?? "png")")
        return command(["screenshot-to-file", url.path, "video"]) >= 0 ? url : nil
    }
    func stop() { command(["stop"]) }

    /// Equalizer presets as ffmpeg `equalizer` filter chains (frequency, width, gain in dB).
    static let eqPresets: [String: String] = [
        "bass": "equalizer=f=60:t=q:w=1:g=6,equalizer=f=170:t=q:w=1:g=4",
        "treble": "equalizer=f=4000:t=q:w=1:g=4,equalizer=f=10000:t=q:w=1:g=6",
        "vocal": "equalizer=f=100:t=q:w=1:g=-3,equalizer=f=1000:t=q:w=1:g=4,equalizer=f=3000:t=q:w=1:g=3",
        "loudness": "equalizer=f=60:t=q:w=1:g=5,equalizer=f=170:t=q:w=1:g=3,equalizer=f=4000:t=q:w=1:g=3,equalizer=f=10000:t=q:w=1:g=5",
    ]

    private var applyTask: Task<Void, Never>?
    private func scheduleApply() {
        applyTask?.cancel()
        applyTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { applyPrefs() }
        }
    }

    /// Pushes the user's Settings into mpv. Safe to call any time.
    func applyPrefs() {
        let d = UserDefaults.standard
        func str(_ k: String) -> String { d.string(forKey: k) ?? "" }
        setString("hwdec", str("hwdec"))
        setFlag("deinterlace", d.bool(forKey: "deinterlace"))
        setString("tone-mapping", str("toneMapping"))
        let scaler = ["fast": "bilinear", "standard": "spline36", "high": "ewa_lanczossharp"][str("scaleQuality")] ?? "spline36"
        setString("scale", scaler); setString("cscale", scaler)
        let interp = d.bool(forKey: "interpolation")
        setFlag("interpolation", interp); setString("video-sync", interp ? "display-resample" : "audio")
        setString("audio-channels", str("audioChannels"))
        var chain: [String] = []
        if d.bool(forKey: "normalizeAudio") { chain.append("dynaudnorm") }
        if let eq = Self.eqPresets[str("eqPreset")] { chain.append("lavfi=[\(eq)]") }
        setString("af", chain.joined(separator: ","))
        setString("alang", str("alang")); setString("slang", str("slang"))
        setString("sub-auto", str("subAuto"))
        setString("sub-font", str("subFont").isEmpty ? "sans-serif" : str("subFont"))
        setString("sub-font-size", String(Int(d.double(forKey: "subSize"))))
        setString("sub-color", str("subColor")); setString("sub-border-color", str("subBorderColor"))
        setString("sub-border-size", String(d.double(forKey: "subBorderSize")))
        setString("sub-back-color", d.bool(forKey: "subBackground") ? "#99000000" : "#00000000")
        setFlag("sub-bold", d.bool(forKey: "subBold"))
        setString("sub-ass-override", d.bool(forKey: "subOverrideASS") ? "force" : "no")
        setString("demuxer-max-bytes", "\(max(50, d.integer(forKey: "cacheMB")))MiB")
        for line in str("extraMPV").split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { continue }
            setString(String(t[..<eq]).trimmingCharacters(in: .whitespaces), String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces))
        }
    }

    @discardableResult
    func command(_ args: [String]) -> Int32 {
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        defer { cargs.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        return mpv_command(handle, &cargs)
    }
    func setString(_ n: String, _ v: String) { mpv_set_property_string(handle, n, v) }
    func setFlag(_ n: String, _ v: Bool) { mpv_set_property_string(handle, n, v ? "yes" : "no") }
    func string(_ n: String) -> String {
        guard let p = mpv_get_property_string(handle, n) else { return "" }
        defer { mpv_free(p) }
        return String(cString: p)
    }

    // MARK: events
    private func drainEvents() {
        while let ev = mpv_wait_event(handle, 0), ev.pointee.event_id != MPV_EVENT_NONE {
            switch ev.pointee.event_id {
            case MPV_EVENT_PROPERTY_CHANGE: property(ev.pointee.data.assumingMemoryBound(to: mpv_event_property.self).pointee)
            case MPV_EVENT_LOG_MESSAGE:
                let m = ev.pointee.data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                NSLog("mpv: %s: %s", m.prefix, m.text)
            case MPV_EVENT_END_FILE:
                let e = ev.pointee.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                if e.reason == MPV_END_FILE_REASON_ERROR { failure = String(cString: mpv_error_string(e.error)) }
            case MPV_EVENT_PLAYBACK_RESTART: fileReady = true; seekLanded = seekFrom != nil
            case MPV_EVENT_SEEK: if fileReady, seekFrom == nil { seekFrom = position }   // not the resume seek while loading
            case MPV_EVENT_FILE_LOADED: setFlag("pause", false); setString("speed", String(UserDefaults.standard.double(forKey: "defaultSpeed"))); refreshTracks(); refreshChapters(); refreshInfo(); refreshTags()
            default: break
            }
        }
    }

    private func property(_ p: mpv_event_property) {
        let name = String(cString: p.name)
        switch name {
        case "track-list": refreshTracks()
        case "chapter-list": refreshChapters()
        default: break
        }
        guard p.format != MPV_FORMAT_NONE, let data = p.data else { return }
        switch name {
        case "time-pos":
            let t = data.load(as: Double.self)
            if seekLanded { learnIntro(landedAt: t) }
            // Publishing every frame re-renders the whole glass UI on the thread that also draws video. 4 Hz is plenty.
            if abs(t - position) >= 0.25 { position = t }
            if fileReady, abs(t - lastSaved) > 5 { lastSaved = t; onPosition?(t, duration) }
        case "duration": duration = data.load(as: Double.self)
        case "volume":
            volume = data.load(as: Double.self)
            if UserDefaults.standard.bool(forKey: "rememberVolume") { UserDefaults.standard.set(volume, forKey: "lastVolume") }
        case "speed": speed = data.load(as: Double.self)
        case "mute": muted = data.load(as: Int32.self) != 0
        case "pause": paused = data.load(as: Int32.self) != 0
        case "eof-reached": if fileReady, data.load(as: Int32.self) != 0 {
            onPosition?(duration, duration)   // save "finished" before `ended` triggers auto-advance and changes the current item
            ended = true
        }
        default: break
        }
    }

    private func refreshTags() {
        tags = (string("metadata/by-key/title").nonEmpty ?? string("media-title"), string("metadata/by-key/artist"), string("metadata/by-key/album"))
    }

    private func refreshTracks() {
        let n = Int(string("track-list/count")) ?? 0
        defer { hasVideo = tracks.contains { $0.type == "video" } || tracks.isEmpty }
        tracks = (0..<n).map { i in
            let k = "track-list/\(i)/"
            return Track(id: Int(string(k + "id")) ?? 0, type: string(k + "type"), title: string(k + "title"),
                         lang: string(k + "lang"), selected: string(k + "selected") == "yes")
        }
    }

    /// After a seek lands at `t`: an early forward jump of an intro's length becomes this season's intro (Skip Intro in its other episodes).
    private func learnIntro(landedAt t: Double) {
        guard let from = seekFrom else { return }
        seekFrom = nil; seekLanded = false
        guard let key = introKey, let intro = Intros.learned(before: from, after: t) else { return }
        intros.set(key, intro)
        introStart = intro.start; introEnd = intro.end
    }

    private func refreshChapters() {
        let n = Int(string("chapter-list/count")) ?? 0
        chapters = (0..<n).map { i in
            let k = "chapter-list/\(i)/"
            let t = string(k + "title")
            return Chapter(id: i, time: Double(string(k + "time")) ?? 0, title: t.isEmpty ? "Chapter \(i + 1)" : t)
        }
    }

    private func refreshInfo() {
        let h = string("video-params/h"), codec = string("video-codec"), ch = string("audio-params/hr-channels")
        var parts: [String] = []
        if let hh = Int(h) { parts.append(hh >= 2000 ? "4K" : hh >= 1000 ? "\(hh)p" : "\(hh)p") }
        if let c = codec.split(separator: " ").first.map(String.init) { parts.append(c.uppercased()) }
        if string("video-params/colormatrix") == "bt.2020-ncl" || string("video-params/gamma") == "pq" { parts.append("HDR") }
        if !ch.isEmpty { parts.append(ch) }
        mediaInfo = parts.joined(separator: " · ")
    }
}
