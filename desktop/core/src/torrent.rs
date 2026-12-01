//! Client side of the `kinora-torrent` helper (port of Torrents.swift; protocol in helpers/torrent/main.go).
//!
//! The helper downloads pieces in playback order and serves files at `http://127.0.0.1:<port>/file/<index>`.
//! It prints one JSON object per line on stdout and exits when its stdin closes.
//!
//! Flow: `let mut state = State::new(); let t = start(source, move |ev| send_to_ui(ev))?;` then on the UI thread
//! `if let Some(entries) = state.handle(&ev) { play(entries) }`, and for `Event::Error(m)`: `t.stop(keep)` and show `m`.

use crate::util::natural_cmp;
use crate::{Result, msg};
use serde::Deserialize;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct TorrentFile {
    pub index: i64,
    pub path: String,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Files {
        name: String,
        files: Vec<TorrentFile>,
    },
    Ready {
        port: u16,
    },
    Stats {
        peers: i64,
        done: i64,
        total: i64,
        rate: i64,
    },
    Error(String),
}

/// One helper stdout line → event. Unknown or malformed lines → None.
pub fn parse_line(line: &str) -> Option<Event> {
    #[derive(Deserialize)]
    struct Raw {
        event: String,
        #[serde(default)]
        name: String,
        #[serde(default)]
        files: Vec<TorrentFile>,
        port: Option<u16>,
        #[serde(default)]
        peers: i64,
        #[serde(default)]
        done: i64,
        #[serde(default)]
        total: i64,
        #[serde(default)]
        rate: i64,
        message: Option<String>,
    }
    let r: Raw = serde_json::from_str(line).ok()?;
    Some(match r.event.as_str() {
        "files" => Event::Files {
            name: r.name,
            files: r.files,
        },
        "ready" => Event::Ready { port: r.port? },
        "stats" => Event::Stats {
            peers: r.peers,
            done: r.done,
            total: r.total,
            rate: r.rate,
        },
        "error" => Event::Error(r.message.unwrap_or_else(|| "Torrent error".into())),
        _ => return None,
    })
}

#[derive(Clone, Debug, PartialEq)]
pub struct QueueEntry {
    pub name: String,
    /// What mpv opens.
    pub target: String,
}

/// What the torrent overlay shows.
#[derive(Clone, Debug, PartialEq)]
pub struct State {
    pub name: String,
    pub status: String,
    pub peers: i64,
    pub done: i64,
    pub total: i64,
    pub rate: i64,
    pub playing: bool,
    files: Vec<TorrentFile>,
}

impl Default for State {
    fn default() -> Self {
        Self::new()
    }
}

impl State {
    pub fn new() -> Self {
        State {
            name: String::new(),
            status: "Connecting to peers…".into(),
            peers: 0,
            done: 0,
            total: 0,
            rate: 0,
            playing: false,
            files: vec![],
        }
    }

    pub fn progress(&self) -> f64 {
        if self.total > 0 {
            self.done as f64 / self.total as f64
        } else {
            0.0
        }
    }

    /// Updates the state; returns the play queue (files in natural order) once the server is ready.
    pub fn handle(&mut self, e: &Event) -> Option<Vec<QueueEntry>> {
        match e {
            Event::Files { name, files } => {
                self.name.clone_from(name);
                self.status = "Starting…".into();
                self.files = files.clone();
                self.files.sort_by(|a, b| natural_cmp(&a.path, &b.path));
            }
            Event::Ready { port } => {
                self.status = "Buffering…".into();
                self.playing = true;
                return Some(
                    self.files
                        .iter()
                        .map(|f| QueueEntry {
                            name: Path::new(&f.path)
                                .file_stem()
                                .map(|s| s.to_string_lossy().into_owned())
                                .unwrap_or_default(),
                            target: format!("http://127.0.0.1:{port}/file/{}", f.index),
                        })
                        .collect(),
                );
            }
            Event::Stats {
                peers,
                done,
                total,
                rate,
            } => {
                (self.peers, self.done, self.total, self.rate) = (*peers, *done, *total, *rate);
                if self.playing {
                    self.status = "Downloading".into();
                }
            }
            Event::Error(_) => {}
        }
        None
    }
}

pub fn is_torrent(s: &str) -> bool {
    let l = s.to_lowercase();
    l.starts_with("magnet:") || l.ends_with(".torrent")
}

/// `<cache>/torrents`, where the helper stores pieces.
pub fn cache_dir() -> PathBuf {
    crate::paths::cache_dir().join("torrents")
}

/// `kinora-torrent` next to the executable, then `<exe dir>/../helper/`, then `$KINORA_TORRENT_HELPER`.
pub fn find_helper() -> Option<PathBuf> {
    let name = format!("kinora-torrent{}", std::env::consts::EXE_SUFFIX);
    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|e| e.parent().map(Path::to_path_buf));
    let mut candidates: Vec<PathBuf> = exe_dir
        .iter()
        .flat_map(|d| [d.join(&name), d.join("..").join("helper").join(&name)])
        .collect();
    candidates.extend(std::env::var_os("KINORA_TORRENT_HELPER").map(PathBuf::from));
    candidates.into_iter().find(|p| p.is_file())
}

/// A running helper. Dropping it kills the helper without touching the cache.
pub struct Torrent {
    child: Child,
    stopping: Arc<AtomicBool>,
    /// A .torrent fetched by `download_torrent_file`, deleted with the helper.
    downloaded: Option<PathBuf>,
}

/// Where `download_torrent_file` puts .torrent files.
fn downloads_dir() -> PathBuf {
    crate::paths::cache_dir().join("downloads")
}

/// Starts the helper for a magnet link or .torrent file path. `on_event` runs on a reader thread; after an
/// `Event::Error` no more events come. If the helper dies on its own, `on_event` gets
/// "The torrent helper stopped unexpectedly.".
pub fn start(source: &str, mut on_event: impl FnMut(Event) + Send + 'static) -> Result<Torrent> {
    let helper = find_helper().ok_or_else(|| msg("Torrent support is not installed."))?;
    let dir = cache_dir();
    std::fs::create_dir_all(&dir)?;
    let mut cmd = Command::new(helper);
    cmd.arg(source)
        .arg(&dir)
        .stdin(Stdio::piped()) // kept open: the helper quits when it closes
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW: no console window for the helper
    }
    let mut child = cmd
        .spawn()
        .map_err(|e| msg(format!("Could not start the torrent helper: {e}")))?;
    let stdout = child.stdout.take().expect("piped stdout");
    let stopping = Arc::new(AtomicBool::new(false));
    let flag = stopping.clone();
    std::thread::spawn(move || {
        for line in BufReader::new(stdout).lines() {
            let Ok(line) = line else { break };
            if let Some(e) = parse_line(&line) {
                let fatal = matches!(e, Event::Error(_));
                on_event(e);
                if fatal {
                    return;
                }
            }
        }
        if !flag.load(Ordering::SeqCst) {
            on_event(Event::Error(
                "The torrent helper stopped unexpectedly.".into(),
            ));
        }
    });
    let downloaded = Some(PathBuf::from(source)).filter(|p| p.starts_with(downloads_dir()));
    Ok(Torrent {
        child,
        stopping,
        downloaded,
    })
}

impl Torrent {
    /// Kills the helper and deletes `cache_dir()` unless `keep` (the `keepTorrents` setting).
    pub fn stop(self, keep: bool) {
        drop(self);
        if !keep {
            let _ = std::fs::remove_dir_all(cache_dir());
        }
    }
}

impl Drop for Torrent {
    fn drop(&mut self) {
        self.stopping.store(true, Ordering::SeqCst);
        let _ = self.child.kill();
        let _ = self.child.wait();
        if let Some(f) = &self.downloaded {
            let _ = std::fs::remove_file(f);
        }
    }
}

/// Downloads a .torrent from an http(s) URL into the cache folder and returns the file path.
pub async fn download_torrent_file(url: &str) -> Result<PathBuf> {
    let fail = || msg("Could not download that .torrent file.");
    let u = reqwest::Url::parse(url).map_err(|_| fail())?;
    let name = u
        .path_segments()
        .and_then(|mut s| s.next_back())
        .filter(|s| !s.is_empty())
        .unwrap_or("download.torrent");
    let name = crate::util::safe_file_name(name, "download.torrent");
    let mut resp = crate::http_client()
        .get(u)
        .send()
        .await
        .map_err(|_| fail())?;
    if !resp.status().is_success() {
        return Err(fail());
    }
    // Real .torrent files are a few hundred KB; refuse anything huge instead of filling the disk.
    const MAX: usize = 10 << 20;
    let too_big = || msg("That .torrent file is too large (over 10 MB).");
    if resp.content_length().is_some_and(|n| n > MAX as u64) {
        return Err(too_big());
    }
    let mut data = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(|_| fail())? {
        if data.len() + chunk.len() > MAX {
            return Err(too_big());
        }
        data.extend_from_slice(&chunk);
    }
    // Kinora's own cache folder, not the shared temp folder: in /tmp another user
    // could plant a symlink with this predictable name and redirect the write.
    let dir = downloads_dir();
    std::fs::create_dir_all(&dir)?;
    let file = dir.join(name);
    std::fs::write(&file, &data)?;
    Ok(file)
}

/// Download speed like macOS ByteCountFormatter (.file): "Zero KB/s", "512 bytes/s", "12 KB/s", "1.5 MB/s".
pub fn speed(bytes_per_second: i64) -> String {
    let b = bytes_per_second.max(0) as f64;
    let s = match b {
        0.0 => "Zero KB".to_string(),
        b if b < 1e3 => format!("{b} bytes"),
        b if b < 1e6 => format!("{:.0} KB", b / 1e3),
        b if b < 1e9 => format!("{:.1} MB", b / 1e6),
        b => format!("{:.2} GB", b / 1e9),
    };
    s + "/s"
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_helper_lines() {
        assert_eq!(
            parse_line(
                r#"{"event":"files","name":"Show","files":[{"index":3,"path":"Show/E10.mkv","length":5},{"index":1,"path":"Show/E2.mkv","length":5}]}"#
            ),
            Some(Event::Files {
                name: "Show".into(),
                files: vec![
                    TorrentFile {
                        index: 3,
                        path: "Show/E10.mkv".into()
                    },
                    TorrentFile {
                        index: 1,
                        path: "Show/E2.mkv".into()
                    }
                ],
            })
        );
        assert_eq!(
            parse_line(r#"{"event":"ready","port":40123}"#),
            Some(Event::Ready { port: 40123 })
        );
        assert_eq!(
            parse_line(r#"{"event":"stats","peers":4,"done":10,"total":100,"rate":7}"#),
            Some(Event::Stats {
                peers: 4,
                done: 10,
                total: 100,
                rate: 7
            })
        );
        assert_eq!(
            parse_line(r#"{"event":"error","message":"no peers"}"#),
            Some(Event::Error("no peers".into()))
        );
        assert_eq!(
            parse_line(r#"{"event":"error"}"#),
            Some(Event::Error("Torrent error".into()))
        );
        assert_eq!(parse_line(r#"{"event":"other"}"#), None);
        assert_eq!(parse_line(r#""just a string""#), None);
        assert_eq!(parse_line("not json"), None);
    }

    #[test]
    fn state_builds_sorted_queue() {
        let mut s = State::new();
        assert_eq!(s.status, "Connecting to peers…");
        s.handle(&parse_line(r#"{"event":"files","name":"Show","files":[{"index":3,"path":"Show/E10.mkv"},{"index":1,"path":"Show/E2.mkv"}]}"#).unwrap());
        assert_eq!((s.name.as_str(), s.status.as_str()), ("Show", "Starting…"));
        s.handle(&Event::Stats {
            peers: 1,
            done: 1,
            total: 4,
            rate: 0,
        });
        assert_eq!(s.status, "Starting…"); // not playing yet
        let q = s.handle(&Event::Ready { port: 9 }).unwrap();
        assert_eq!(
            q,
            [
                QueueEntry {
                    name: "E2".into(),
                    target: "http://127.0.0.1:9/file/1".into()
                },
                QueueEntry {
                    name: "E10".into(),
                    target: "http://127.0.0.1:9/file/3".into()
                },
            ]
        );
        assert_eq!(s.status, "Buffering…");
        s.handle(&Event::Stats {
            peers: 1,
            done: 2,
            total: 4,
            rate: 0,
        });
        assert_eq!((s.status.as_str(), s.progress()), ("Downloading", 0.5));
    }

    #[test]
    fn helpers() {
        assert!(
            is_torrent("MAGNET:?xt=urn")
                && is_torrent("/a/b.Torrent")
                && !is_torrent("http://a/b.mkv")
        );
        assert_eq!(speed(0), "Zero KB/s");
        assert_eq!(speed(12_345), "12 KB/s");
        assert_eq!(speed(1_500_000), "1.5 MB/s");
    }
}
