//! M3U channel lists and the saved playlists in `streams.json` (port of Streams.swift).
//!
//! Adding or refreshing: `let text = m3u::fetch(&source).await?;` then `streams.add(&source, name, &text)?`
//! on the owning thread. Show `err.to_string()` on failure.

use crate::library::models::{Channel, Played, Playlist};
use crate::{Result, msg};
use chrono::Utc;
use regex::Regex;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;
use uuid::Uuid;

/// True for channel lists. HLS manifests also start with #EXTM3U but describe a single stream, so they are played directly.
pub fn is_channel_list(text: &str) -> bool {
    let t = text.trim();
    !t.contains("#EXT-X-") && (t.starts_with("#EXTM3U") || t.contains("#EXTINF"))
}

struct Pending {
    name: String,
    logo: Option<String>,
    group: Option<String>,
    live: bool,
}

/// Whether mpv may open a channel's address. A playlist from the web may only name network
/// streams: local paths and mpv's own protocols (`edl://`, `lavfi://`, `av://`, `fd://`,
/// `file://`…) would let a server make Kinora open files on this computer. A playlist the
/// user opened from their own disk may also point at local files.
pub fn allowed_channel(url: &str, remote_playlist: bool) -> bool {
    const NETWORK: &[&str] = &[
        "http://", "https://", "rtmp://", "rtmps://", "rtsp://", "rtsps://", "rtp://", "udp://",
        "mms://", "mmsh://", "srt://",
    ];
    let l = url.trim();
    if NETWORK.iter().any(|s| l.to_ascii_lowercase().starts_with(s)) {
        return true;
    }
    !remote_playlist && local_entry_ok(l, cfg!(windows))
}

/// A local entry of a playlist from this disk, by allow-list. On Windows only a drive path
/// (`C:\…`, `C:/…`, `file:///C:/…`) or a plain relative path: anything else (`\\server\share`,
/// `//server`, `\\?\UNC\…`, `file://server/…`, percent-encoded forms) could make Windows connect
/// to another computer over SMB and send the user's NTLM credentials. A blocklist of those forms
/// kept missing variants, so only known-safe shapes pass. Elsewhere: paths and `file:///` URLs.
fn local_entry_ok(entry: &str, windows: bool) -> bool {
    let lower = entry.to_ascii_lowercase();
    let path = if lower.starts_with("file:") {
        if entry.contains('%') {
            return false; // no encoded separators or hosts
        }
        let rest = ["file:///", "file://localhost/"]
            .iter()
            .find(|p| lower.starts_with(*p))
            .map(|p| &entry[p.len()..]);
        match rest {
            Some(r) if windows => r,
            Some(r) => return !r.starts_with('/') && !r.starts_with('\\'),
            None => return false,
        }
    } else {
        entry
    };
    if !windows {
        return !path.contains("://");
    }
    let b = path.as_bytes();
    let drive = b.len() >= 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && (b[2] == b'\\' || b[2] == b'/');
    let relative = !path.starts_with(['/', '\\']) && !path.contains(':');
    drive || relative
}

/// Whether every entry of a playlist file from this disk (non-comment lines) may be opened. Checked
/// before such a playlist is handed to mpv as is, since mpv opens every entry itself.
pub fn local_playlist_ok(text: &str) -> bool {
    text.lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .all(|l| allowed_channel(l, false))
}

pub fn parse(text: &str) -> Vec<Channel> {
    let mut out = vec![];
    let mut pending: Option<Pending> = None;
    let mut ext_group: Option<String> = None;
    for raw in text.split(['\n', '\r']) {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(body) = line.strip_prefix("#EXTINF:") {
            let (head, name) = split_at_comma(body);
            let attrs = attributes(head);
            let non_empty = |k: &str| attrs.get(k).filter(|v| !v.is_empty()).cloned();
            let dur: f64 = head
                .split(char::is_whitespace)
                .next()
                .and_then(|d| d.parse().ok())
                .unwrap_or(-1.0);
            pending = Some(Pending {
                name: if name.is_empty() {
                    attrs.get("tvg-name").cloned().unwrap_or_default()
                } else {
                    name.to_string()
                },
                logo: non_empty("tvg-logo"),
                group: non_empty("group-title").or_else(|| ext_group.clone()),
                live: dur <= 0.0,
            });
        } else if let Some(g) = line.strip_prefix("#EXTGRP:") {
            ext_group = Some(g.to_string());
        } else if line.starts_with('#') {
            continue;
        } else {
            let p = pending.take();
            let fallback = line
                .split(['?', '#'])
                .next()
                .and_then(|s| s.rsplit('/').next())
                .filter(|s| !s.is_empty())
                .unwrap_or(line);
            out.push(Channel {
                id: Uuid::new_v4(),
                name: p
                    .as_ref()
                    .map(|p| p.name.clone())
                    .filter(|n| !n.is_empty())
                    .unwrap_or_else(|| fallback.to_string()),
                url: line.to_string(),
                logo: p.as_ref().and_then(|p| p.logo.clone()),
                group: p
                    .as_ref()
                    .and_then(|p| p.group.clone())
                    .or_else(|| ext_group.clone()),
                live: p.is_some_and(|p| p.live),
            });
        }
    }
    out
}

/// Splits `-1 tvg-id="a,b" group-title="X",Name` at the first comma outside quotes.
fn split_at_comma(s: &str) -> (&str, &str) {
    let mut quoted = false;
    for (i, c) in s.char_indices() {
        if c == '"' {
            quoted = !quoted;
        } else if c == ',' && !quoted {
            return (&s[..i], s[i + 1..].trim());
        }
    }
    (s, "")
}

fn attributes(s: &str) -> HashMap<String, String> {
    static RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"([\w-]+)="([^"]*)""#).unwrap());
    RE.captures_iter(s)
        .map(|c| (c[1].to_lowercase(), c[2].to_string()))
        .collect()
}

/// Reads a playlist from an http(s) URL, a `file://` URL or a path.
pub async fn fetch(source: &str) -> Result<String> {
    // Same test as `is_remote`, so a source is never fetched as a file yet trusted as a web playlist.
    if is_remote(source) {
        let u = reqwest::Url::parse(source.trim()).map_err(|_| msg("That web address is not valid."))?;
        let resp = crate::http_client()
            .get(u)
            .send()
            .await?;
        if resp.status().as_u16() >= 400 {
            return Err(msg(format!("Server answered {}", resp.status().as_u16())));
        }
        return Ok(String::from_utf8_lossy(&resp.bytes().await?).into_owned());
    }
    let path = if source.starts_with("file://") {
        reqwest::Url::parse(source)
            .ok()
            .and_then(|u| u.to_file_path().ok())
            .unwrap_or_else(|| source.into())
    } else {
        PathBuf::from(source)
    };
    Ok(std::fs::read_to_string(path)?)
}

/// Saved playlists, stored as JSON so they work offline after the first download.
pub struct Streams {
    playlists: Vec<Playlist>,
    file: PathBuf,
}

impl Streams {
    /// Loads saved playlists, dropping channels a web playlist may not name (see `allowed_channel`):
    /// files saved before that check existed may still hold them.
    pub fn load(file: PathBuf) -> Self {
        let mut playlists: Vec<Playlist> = crate::load_json(&file);
        for p in &mut playlists {
            let remote = is_remote(&p.source);
            p.channels.retain(|c| allowed_channel(&c.url, remote));
        }
        Streams {
            playlists,
            file,
        }
    }

    pub fn playlists(&self) -> &[Playlist] {
        &self.playlists
    }
    pub fn playlist(&self, id: Uuid) -> Option<&Playlist> {
        self.playlists.iter().find(|p| p.id == id)
    }

    /// Stores fetched playlist `text` from `source`. A playlist with the same source is updated in place
    /// (this is also "refresh": pass the playlist's source and name). Returns its id.
    pub fn add(&mut self, source: &str, name: Option<&str>, text: &str) -> Result<Uuid> {
        if !is_channel_list(text) {
            return Err(msg("That is not an M3U channel list."));
        }
        let remote = is_remote(source);
        let mut channels = parse(text);
        channels.retain(|c| allowed_channel(&c.url, remote));
        if channels.is_empty() {
            return Err(msg("The playlist has no entries."));
        }
        if let Some(p) = self.playlists.iter_mut().find(|p| p.source == source) {
            p.channels = channels;
            p.updated = Utc::now();
            let id = p.id;
            self.save();
            return Ok(id);
        }
        let label = name
            .map(str::to_string)
            .or_else(|| default_name(source))
            .unwrap_or_else(|| "Playlist".into());
        let p = Playlist {
            id: Uuid::new_v4(),
            name: label,
            source: source.to_string(),
            channels,
            updated: Utc::now(),
            played: Vec::new(),
        };
        let id = p.id;
        self.playlists.push(p);
        self.save();
        Ok(id)
    }

    pub fn remove(&mut self, id: Uuid) {
        self.playlists.retain(|p| p.id != id);
        self.save();
    }

    /// Remembers a played channel (for "Last played" and "Watched recently"); keeps the newest 12 per playlist.
    pub fn played(&mut self, id: Uuid, url: &str) {
        if let Some(p) = self.playlists.iter_mut().find(|p| p.id == id) {
            p.played.retain(|r| r.url != url);
            p.played.insert(0, Played { url: url.to_string(), at: Utc::now() });
            p.played.truncate(12);
            self.save();
        }
    }

    pub fn rename(&mut self, id: Uuid, name: &str) {
        if let Some(p) = self.playlists.iter_mut().find(|p| p.id == id) {
            p.name = name.to_string();
            self.save();
        }
    }

    fn save(&self) {
        crate::log_err(crate::save_json(&self.file, &self.playlists));
    }
}

/// A playlist from the web (http/https), as opposed to one from the user's disk.
pub fn is_remote(source: &str) -> bool {
    source.trim().to_ascii_lowercase().starts_with("http")
}

/// The last path component without its extension ("http://x/tv.m3u?u=1" → "tv").
fn default_name(source: &str) -> Option<String> {
    let path = source.split(['?', '#']).next()?;
    let stem = Path::new(path.rsplit('/').next()?)
        .file_stem()?
        .to_string_lossy()
        .into_owned();
    (!stem.is_empty()).then_some(stem)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_channels_with_attributes() {
        let text = "#EXTM3U\n\
            #EXTINF:-1 tvg-id=\"a\" tvg-logo=\"http://x/logo.png\" group-title=\"News, World\",BBC One, HD\n\
            http://host/bbc.m3u8\n\
            #EXTINF:5400,Some Movie\n\
            http://host/movie.mp4\n\
            http://host/plain.ts\n";
        let c = parse(text);
        assert_eq!(c.len(), 3);
        assert_eq!(c[0].name, "BBC One, HD");
        assert_eq!(c[0].group.as_deref(), Some("News, World"));
        assert_eq!(c[0].logo.as_deref(), Some("http://x/logo.png"));
        assert!(c[0].live);
        assert!(!c[1].live);
        assert_eq!(c[2].name, "plain.ts");
        assert!(!c[2].live);
    }

    #[test]
    fn hls_manifest_is_not_a_channel_list() {
        assert!(!is_channel_list(
            "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg1.ts"
        ));
        assert!(is_channel_list("#EXTM3U\n#EXTINF:-1,Ch\nhttp://a/b"));
    }

    #[test]
    fn extgrp_and_tvg_name() {
        let c = parse("#EXTM3U\r\n#EXTGRP:Sports\r\n#EXTINF:0 tvg-name=\"Sky\",\r\nhttp://a/s\r\n");
        assert_eq!(
            (c[0].name.as_str(), c[0].group.as_deref(), c[0].live),
            ("Sky", Some("Sports"), true)
        );
    }

    #[tokio::test]
    async fn store_add_refresh_rename_remove() {
        let dir = tempfile::tempdir().unwrap();
        let src = dir.path().join("tv.m3u");
        std::fs::write(&src, "#EXTM3U\n#EXTINF:-1,A\nhttp://a/1\n").unwrap();
        let source = format!("file://{}", src.display());
        let mut s = Streams::load(dir.path().join("streams.json"));
        let id = s
            .add(&source, None, &fetch(&source).await.unwrap())
            .unwrap();
        assert_eq!(s.playlist(id).unwrap().name, "tv");
        std::fs::write(
            &src,
            "#EXTM3U\n#EXTINF:-1,A\nhttp://a/1\n#EXTINF:-1,B\nhttp://a/2\n",
        )
        .unwrap();
        assert_eq!(
            s.add(&source, None, &fetch(src.to_str().unwrap()).await.unwrap())
                .unwrap(),
            id
        ); // refresh
        assert_eq!(s.playlists().len(), 1);
        assert_eq!(s.playlist(id).unwrap().channels.len(), 2);
        s.rename(id, "Mine");
        assert_eq!(
            Streams::load(dir.path().join("streams.json"))
                .playlist(id)
                .unwrap()
                .name,
            "Mine"
        );
        assert_eq!(
            s.add("x", None, "#EXTM3U\n#EXT-X-VERSION:3")
                .unwrap_err()
                .to_string(),
            "That is not an M3U channel list."
        );
        assert_eq!(
            s.add("x", None, "#EXTM3U\n").unwrap_err().to_string(),
            "The playlist has no entries."
        );
        s.remove(id);
        assert!(s.playlists().is_empty());
    }

    #[test]
    fn web_playlists_only_reach_network_streams() {
        assert!(allowed_channel("https://x/live.m3u8", true));
        assert!(allowed_channel("rtsp://cam/1", true));
        assert!(!allowed_channel("file:///etc/passwd", true));
        assert!(!allowed_channel("/home/me/secret.mkv", true));
        assert!(!allowed_channel("edl://%10%/etc/passwd", true));
        assert!(!allowed_channel("lavfi://sine", true));
        // Windows: only drive paths and relative paths, never another computer (NTLM leak).
        for other in [
            "\\\\evil\\share\\a.mkv", "//evil/share/a.mkv", "\\\\?\\UNC\\evil\\share\\a.mkv", "\\\\.\\UNC\\evil\\s\\a",
            "/\\evil\\share\\a.mkv", "\\evil\\a.mkv", "file://evil/share/a.mkv", "FILE://Evil/share/a.mkv",
            "file:////evil/share/a.mkv", "file:\\\\evil\\s\\a.mkv", "file:///%5C%5Cevil%5Cshare%5Ca.mkv",
            "file:///%2F%2Fevil/share/a.mkv", "file:%2F%2Fevil/share/a.mkv", "file:///\\\\evil\\s\\a.mkv",
            "smb:\\\\evil\\s", "C:evil", "edl://x", "lavfi://sine",
        ] {
            assert!(!local_entry_ok(other, true), "{other}");
        }
        for ok in ["C:\\Videos\\a.mkv", "d:/films/a.mkv", "file:///C:/Videos/a.mkv", "Season 1\\a.mkv", "a.mkv", "fé/vidéo.mkv"] {
            assert!(local_entry_ok(ok, true), "{ok}");
        }
        // Linux and Mac: paths and file:/// URLs; no other scheme.
        for ok in ["/home/me/a.mkv", "relative/a.mkv", "file:///home/me/a.mkv", "file://localhost/home/me/a.mkv"] {
            assert!(local_entry_ok(ok, false), "{ok}");
        }
        for bad in ["file://evil/share/a.mkv", "file:////evil/a", "edl://x", "file:///%2F%2Fevil/a"] {
            assert!(!local_entry_ok(bad, false), "{bad}");
        }
        assert!(!local_playlist_ok("#EXTM3U\n/home/me/a.mkv\nedl://x\n"));
        assert!(local_playlist_ok("#EXTM3U\n# edl://comment\nvideos/a.mkv\nhttps://x/b.mkv\n"));
        assert!(allowed_channel("videos/a.mkv", false));
        assert!(allowed_channel("file:///home/me/video.mkv", false));
        assert!(!allowed_channel("edl://x", false));
    }

    #[test]
    fn load_drops_channels_saved_before_the_check() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("streams.json");
        let mk = |source: &str| Playlist {
            id: Uuid::new_v4(),
            name: "P".into(),
            source: source.into(),
            channels: parse("#EXTM3U\n#EXTINF:-1,A\nhttp://a/1\n#EXTINF:-1,B\nedl://x\n#EXTINF:-1,C\nvideos/c.mkv\n"),
            updated: Utc::now(),
            played: Vec::new(),
        };
        crate::save_json(&file, &[mk("https://x/tv.m3u"), mk("/home/me/tv.m3u")]).unwrap();
        let names = |p: &Playlist| p.channels.iter().map(|c| c.name.clone()).collect::<Vec<_>>();
        let s = Streams::load(file);
        assert_eq!(names(&s.playlists()[0]), ["A"]);
        assert_eq!(names(&s.playlists()[1]), ["A", "C"]);
    }
}
