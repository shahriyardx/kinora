import SwiftUI
import Security

/// Minimal Keychain wrapper for the OpenSubtitles password.
enum Keychain {
    // The service id app.lumen.player is kept from the Lumen days so existing users keep their saved password.
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.lumen.player", kSecAttrAccount as String: account]
    }
    static func get(_ account: String) -> String? {
        var q = query(account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func set(_ value: String, for account: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query(account); q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

struct SubtitleHit: Identifiable, Decodable {
    struct Attributes: Decodable {
        struct File: Decodable { let file_id: Int; let file_name: String? }
        let language: String?
        let release: String?
        let download_count: Int?
        let files: [File]
    }
    let id: String
    let attributes: Attributes
}

/// A file name safe on any filesystem: no path separators, reserved or control characters, no leading dots.
func safeFileName(_ name: String, fallback: String = "subtitle") -> String {
    let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.controlCharacters)
    let clean = name.unicodeScalars.map { bad.contains($0) ? "-" : String($0) }.joined()
    let trimmed = String(clean.drop { $0 == "." }).trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? fallback : trimmed
}

/// OpenSubtitles.com REST API. Needs the user's own API key; downloading also needs their account login.
struct OpenSubtitles {
    let apiKey: String
    private let base = "https://api.opensubtitles.com/api/v1"

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, token: String? = nil) async throws -> Data {
        var req = URLRequest(url: URL(string: base + path)!)
        req.httpMethod = method
        req.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        req.setValue("Kinora \(Updater.current)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw StreamError(h.statusCode == 401 ? "OpenSubtitles rejected the key or login. Check Settings → Subtitles." : (msg ?? "OpenSubtitles error \(h.statusCode)"))
        }
        return data
    }

    func search(_ query: String, language: String) async throws -> [SubtitleHit] {
        struct R: Decodable { let data: [SubtitleHit] }
        var path = "/subtitles?query=" + (query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        if !language.isEmpty { path += "&languages=" + language }
        return try JSONDecoder().decode(R.self, from: try await request(path)).data
    }

    /// Settings' "Check and save": the key alone (no username yet), or a full login. Returns what to tell the user.
    func check(user: String, password: String) async throws -> String {
        let user = user.trimmingCharacters(in: .whitespaces)
        if user.isEmpty {
            _ = try await request("/infos/formats")
            return "The key works. Add your username and password to download subtitles."
        }
        return Self.signedIn(try await request("/login", method: "POST", body: ["username": user, "password": password]))
    }

    /// The login answer as a sentence, with the daily download allowance when OpenSubtitles sends it.
    static func signedIn(_ login: Data) -> String {
        struct User: Decodable { let allowed_downloads: Int? }
        struct Login: Decodable { let user: User? }
        guard let n = (try? JSONDecoder().decode(Login.self, from: login))?.user?.allowed_downloads else { return "Signed in." }
        return "Signed in. You can download \(n) subtitles a day."
    }

    /// Logs in, asks for a download link and saves the subtitle into the caches folder.
    func download(fileID: Int, name: String, user: String, password: String) async throws -> URL {
        struct Login: Decodable { let token: String }
        struct Link: Decodable { let link: String }
        let token = try JSONDecoder().decode(Login.self, from: try await request("/login", method: "POST", body: ["username": user, "password": password])).token
        let link = try JSONDecoder().decode(Link.self, from: try await request("/download", method: "POST", body: ["file_id": fileID], token: token)).link
        guard let linkURL = URL(string: link), linkURL.scheme == "https" else { throw StreamError("OpenSubtitles sent a download link Kinora cannot use.") }
        let (data, resp) = try await URLSession.shared.data(from: linkURL)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw StreamError("Subtitle download failed (\(h.statusCode)).") }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Kinora/subtitles", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = safeFileName(name)
        let url = dir.appendingPathComponent(safe.hasSuffix(".srt") ? safe : safe + ".srt")
        try data.write(to: url)
        return url
    }
}

struct SubtitleSearchSheet: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var p: MPVPlayer
    @Environment(\.dismiss) private var dismiss
    @AppStorage("osKey") private var key = ""
    @AppStorage("osUser") private var user = ""
    @AppStorage("subSearchLang") private var lang = "en"
    @State private var query = ""
    @State private var hits: [SubtitleHit] = []
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find subtitles").font(.headline)
            if key.isEmpty {
                Text("Add your free OpenSubtitles API key and login in Settings → Subtitles first.").foregroundStyle(.secondary)
                SettingsLink { Text("Open Settings") }.buttonStyle(.glass)
            } else {
                HStack {
                    TextField("Title", text: $query).onSubmit(search)
                    TextField("Lang", text: $lang).frame(width: 50)
                    Button("Search") { search() }.disabled(busy)
                }
                List(hits) { h in
                    Button { get(h) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.attributes.release ?? h.attributes.files.first?.file_name ?? "Subtitle").lineLimit(1)
                            Text([h.attributes.language?.uppercased(), h.attributes.download_count.map { "\($0) downloads" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                }
                .overlay { if busy { ProgressView() } }
                if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
            }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 540, height: 460)
        .onAppear {
            if let t = app.currentTitle {
                query = t.kind == .movie ? t.name : [t.name, app.currentItem?.code.map { $0.replacingOccurrences(of: "S", with: "S0").replacingOccurrences(of: "E", with: "E0") }].compactMap { $0 }.joined(separator: " ")
            } else { query = app.currentEntry?.name ?? "" }
            if !key.isEmpty, !query.isEmpty { search() }
        }
    }

    private func search() {
        busy = true; status = nil
        Task {
            defer { busy = false }
            do { hits = try await OpenSubtitles(apiKey: key).search(query, language: lang); if hits.isEmpty { status = "No subtitles found." } }
            catch { status = error.localizedDescription }
        }
    }

    private func get(_ h: SubtitleHit) {
        guard let f = h.attributes.files.first, let pw = Keychain.get("opensubtitles-password"), !user.isEmpty else {
            status = "Add your OpenSubtitles username and password in Settings → Subtitles."; return
        }
        busy = true; status = "Downloading…"
        Task {
            defer { busy = false }
            do {
                let url = try await OpenSubtitles(apiKey: key).download(fileID: f.file_id, name: f.file_name ?? "subtitle", user: user, password: pw)
                p.addSubtitle(url); dismiss()
            } catch { status = error.localizedDescription }
        }
    }
}
