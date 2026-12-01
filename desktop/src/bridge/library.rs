//! The library for QML (port of Library.swift's UI side and AppModel's open/play/folder logic):
//! titles, metadata lookup, palettes, Fix Match, watched folders and routing of opened files.
use super::player::{self, Entry, normalize_target};
use super::settings::{settings, update};
use super::{streams, torrents};
use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{QList, QString, QStringList};
use kinora_core::folders::{self, FolderWatcher};
use kinora_core::library::{self, Library as Store};
use kinora_core::models::{Item, Kind, Title};
use kinora_core::palette::{self, Palette};
use kinora_core::{paths, tmdb::Tmdb};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};
use uuid::Uuid;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qstringlist.h");
        type QStringList = cxx_qt_lib::QStringList;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// JSON array of titles (library.json fields plus lastPlayedMs, continuing, resume and, per item,
        /// fraction, inProgress, code, label).
        #[qproperty(QString, titles)]
        /// Offline or TMDB error text from the last metadata lookup; "" when fine.
        #[qproperty(QString, notice)]
        #[qproperty(bool, enriching)]
        /// JSON object: title id → {accent, tint} (after `wantPalette`).
        #[qproperty(QString, palettes)]
        /// file: URL of the images folder, ending in "/": poster URL = images + posterFile.
        #[qproperty(QString, images, READ, CONSTANT)]
        /// "Up to date" or "N added, M removed" after the last folder sync.
        #[qproperty(QString, sync_summary, cxx_name = "syncSummary")]
        /// Time of the last folder sync in ms since 1970, 0 = never.
        #[qproperty(f64, last_sync, cxx_name = "lastSync")]
        /// Fix Match: TMDB search results as JSON [{id, name, year, overview}], and the error text.
        #[qproperty(QString, matches)]
        #[qproperty(QString, match_error, cxx_name = "matchError")]
        type Library = super::LibraryRust;

        /// Another launch handed over (or had nothing to open): bring the window to the front.
        #[qsignal]
        #[cxx_name = "raiseWindow"]
        fn raise_window(self: Pin<&mut Library>);

        /// Opens files, folders and links from drops, dialogs, the command line and other launches.
        #[qinvokable]
        fn open(self: Pin<&mut Library>, targets: &QStringList);
        /// Open URL: a pasted link or path (AppModel.openLink).
        #[qinvokable]
        #[cxx_name = "openLink"]
        fn open_link(self: Pin<&mut Library>, text: &QString);
        /// "Add to Library…": adds without playing. Returns the folders among `targets` (to offer watching them).
        #[qinvokable]
        fn add(self: Pin<&mut Library>, targets: &QStringList) -> QStringList;
        /// Plays item `path` of title `id` ("" = the title's resume item) with all its items as the queue.
        #[qinvokable]
        fn play(self: Pin<&mut Library>, id: &QString, path: &QString, from_start: bool);
        #[qinvokable]
        #[cxx_name = "updateProgress"]
        fn update_progress(self: Pin<&mut Library>, path: &QString, position: f64, duration: f64);
        #[qinvokable]
        fn remove(self: Pin<&mut Library>, id: &QString);
        #[qinvokable]
        #[cxx_name = "setWatched"]
        fn set_watched(self: Pin<&mut Library>, id: &QString, watched: bool);
        /// Toolbar "Refresh Metadata": not-found titles get another try.
        #[qinvokable]
        fn refresh(self: Pin<&mut Library>);
        /// "Refresh All Metadata and Artwork".
        #[qinvokable]
        #[cxx_name = "refreshAll"]
        fn refresh_all(self: Pin<&mut Library>);
        #[qinvokable]
        #[cxx_name = "clearImages"]
        fn clear_images(self: Pin<&mut Library>);
        #[qinvokable]
        #[cxx_name = "resetProgress"]
        fn reset_progress(self: Pin<&mut Library>);
        /// Looks up pending titles, one at a time (no-op without a TMDB key or while running).
        #[qinvokable]
        fn enrich(self: Pin<&mut Library>);
        /// Fix Match: searches TMDB for `query` with the kind of title `id`; fills `matches`/`matchError`.
        #[qinvokable]
        fn search(self: Pin<&mut Library>, id: &QString, query: &QString);
        #[qinvokable]
        fn rematch(self: Pin<&mut Library>, id: &QString, tmdb_id: i64);
        /// Computes the poster colours of title `id` into `palettes` (once).
        #[qinvokable]
        #[cxx_name = "wantPalette"]
        fn want_palette(self: Pin<&mut Library>, id: &QString);
        #[qinvokable]
        fn watch(self: Pin<&mut Library>, folder: &QString);
        #[qinvokable]
        fn unwatch(self: Pin<&mut Library>, folder: &QString);
        #[qinvokable]
        #[cxx_name = "scanNow"]
        fn scan_now(self: Pin<&mut Library>);
    }

    impl cxx_qt::Threading for Library {}
    impl cxx_qt::Initialize for Library {}
}

/// Music is played straight away and kept out of the movie library (AppModel.audioExtensions).
const AUDIO: [&str; 10] = ["mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "aiff", "alac", "wma"];

pub struct LibraryRust {
    titles: QString,
    notice: QString,
    enriching: bool,
    palettes: QString,
    images: QString,
    sync_summary: QString,
    last_sync: f64,
    matches: QString,
    match_error: QString,

    store: Store,
    /// None while being computed.
    colours: HashMap<Uuid, Option<Palette>>,
    watcher: Option<FolderWatcher>,
    /// A frame-grabbing run is going (see `grab_frames`).
    framing: bool,
    /// Files no frame could be taken from this session; not tried again.
    no_frame: HashSet<String>,
}

impl Default for LibraryRust {
    fn default() -> Self {
        Self {
            titles: QString::from("[]"),
            notice: QString::default(),
            enriching: false,
            palettes: QString::from("{}"),
            images: QString::from(&dir_url(&paths::images_dir())),
            sync_summary: QString::default(),
            last_sync: 0.0,
            matches: QString::from("[]"),
            match_error: QString::default(),
            store: Store::load(paths::library_file()),
            colours: HashMap::new(),
            watcher: None,
            framing: false,
            no_frame: HashSet::new(),
        }
    }
}

/// Image file name for a frame of the video at `path` (FNV-1a of the path: stable across runs).
fn frame_name(path: &str) -> String {
    let h = path.bytes().fold(0xcbf2_9ce4_8422_2325u64, |h, b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3));
    format!("frame_{h:016x}.jpg")
}

fn dir_url(p: &Path) -> String {
    let s = p.to_string_lossy().replace('\\', "/");
    format!("file://{}{s}/", if s.starts_with('/') { "" } else { "/" })
}

fn ext(t: &str) -> String {
    Path::new(t).extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default()
}

fn list(l: &QStringList) -> Vec<String> {
    let l: QList<QString> = l.into();
    l.iter().map(|t| normalize_target(&t.to_string())).filter(|t| !t.is_empty()).collect()
}

/// Extension of a link's path, without query or fragment ("https://x/tv.m3u?a=1" → "m3u").
fn url_ext(link: &str) -> String {
    let rest = link.split_once("://").map_or(link, |(_, r)| r);
    let path = rest.split(['?', '#']).next().unwrap_or("").split_once('/').map_or("", |(_, p)| p);
    ext(path)
}

/// AppModel.openLink: magnet → torrent; http(s) .torrent → download, then torrent; .m3u/.m3u8 → saved to
/// Streams when it is a channel list, else played (HLS); anything else is played, named after its host.
fn open_link(t: String) {
    let lower = t.to_lowercase();
    if lower.starts_with("magnet:") {
        return torrents::start_later(t);
    }
    if lower.ends_with(".torrent") && lower.starts_with("http") {
        crate::RT.spawn(async move {
            match kinora_core::torrent::download_torrent_file(&t).await {
                Ok(f) => torrents::start_later(f.to_string_lossy().into_owned()),
                Err(e) => torrents::fail_later(e.to_string()),
            }
        });
        return;
    }
    if ["m3u", "m3u8"].contains(&url_ext(&t).as_str()) {
        return streams::import_later(t, true);
    }
    with_player(move |p| p.open_targets(vec![t]));
}

fn with_player(f: impl FnOnce(Pin<&mut player::qobject::Player>) + Send + 'static) {
    if let Some(t) = player::THREAD.get() {
        let _ = t.queue(f);
    }
}

/// "S1E2 · Episode name" for episodes, else the title name (AppModel.label).
fn label(t: &Title, i: &Item) -> String {
    match i.code() {
        Some(code) => format!("{code} · {}", i.name.as_deref().unwrap_or(&t.name)),
        None => t.name.clone(),
    }
}

/// A title as QML sees it.
fn title_json(t: &Title) -> Value {
    let mut v = serde_json::to_value(t).unwrap_or_default();
    let resume = t.resume_item().map(|r| r.path.as_str());
    v["id"] = t.id.to_string().into();
    v["lastPlayedMs"] = t.last_played().map_or(0, |d| d.timestamp_millis()).into();
    // Mac "Continue Watching": something in progress, or a started series that is not finished.
    v["continuing"] = (t.items.iter().any(Item::in_progress)
        || (t.kind == Kind::Series && t.last_played().is_some() && !t.all_watched()))
    .into();
    v["allWatched"] = t.all_watched().into();
    v["resume"] = t.items.iter().position(|i| Some(i.path.as_str()) == resume).map_or(-1, |i| i as i64).into();
    for (j, i) in t.items.iter().enumerate() {
        let iv = &mut v["items"][j];
        iv["fraction"] = i.fraction().into();
        iv["inProgress"] = i.in_progress().into();
        iv["code"] = i.code().unwrap_or_default().into();
        iv["label"] = label(t, i).into();
        iv["file"] = Path::new(&i.path).file_name().map_or(String::new(), |f| f.to_string_lossy().into()).into();
    }
    v
}

fn now_ms() -> f64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0.0, |d| d.as_millis() as f64)
}

fn tmdb() -> Option<Tmdb> {
    let s = settings();
    let t = Tmdb::new(&s.tmdb_key, &s.tmdb_language, paths::images_dir());
    t.has_key().then_some(t)
}

impl cxx_qt::Initialize for qobject::Library {
    fn initialize(mut self: Pin<&mut Self>) {
        {
            // Under the lock so a hand-off arriving right now is either buffered or queued, never lost.
            let mut early = EARLY.lock().unwrap();
            let _ = THREAD.set(self.qt_thread());
            let targets = std::mem::take(&mut *early);
            if !targets.is_empty() {
                // Queued: runs once the QML has loaded and the player exists.
                let _ = self.qt_thread().queue(move |l| l.open_targets(targets));
            }
        }
        self.as_mut().publish();
        self.as_mut().rewatch();
        self.as_mut().enrich();
        // Folder sync 2 s after launch, then folders and metadata every 10 minutes.
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            tokio::time::sleep(Duration::from_secs(2)).await;
            let _ = thread.queue(|l| l.sync_folders());
            loop {
                tokio::time::sleep(Duration::from_secs(600)).await;
                let _ = thread.queue(|mut l| {
                    l.as_mut().sync_folders();
                    l.enrich();
                });
            }
        });
    }
}

static THREAD: std::sync::OnceLock<cxx_qt::CxxQtThread<qobject::Library>> = std::sync::OnceLock::new();

/// Targets handed over before the Library existed; opened when it starts.
static EARLY: std::sync::Mutex<Vec<String>> = std::sync::Mutex::new(Vec::new());

/// Opens targets from another thread (a second launch) and raises the window; no targets only raises it.
pub fn open_later(targets: Vec<String>) {
    let mut early = EARLY.lock().unwrap();
    match THREAD.get() {
        Some(t) => {
            let _ = t.queue(move |mut l| {
                l.as_mut().raise_window();
                if !targets.is_empty() {
                    l.open_targets(targets);
                }
            });
        }
        None => early.extend(targets),
    }
}

impl qobject::Library {
    fn publish(self: Pin<&mut Self>) {
        let all: Vec<Value> = self.rust().store.titles().iter().map(title_json).collect();
        self.set_titles(QString::from(&Value::Array(all).to_string()));
    }

    fn id(id: &QString) -> Uuid {
        Uuid::parse_str(&id.to_string()).unwrap_or_default()
    }

    /// Routing of opened things (AppModel.open): links, music, torrents, playlists, then library files.
    pub fn open_targets(self: Pin<&mut Self>, targets: Vec<String>) {
        if let Some(link) = targets.iter().find(|t| t.contains("://") || t.starts_with("magnet:")) {
            return open_link(link.clone());
        }
        let audio: Vec<String> = targets.iter().filter(|t| AUDIO.contains(&ext(t).as_str())).cloned().collect();
        if !audio.is_empty() {
            return with_player(move |p| p.open_targets(audio));
        }
        if let Some(t) = targets.iter().find(|t| ext(t) == "torrent") {
            return torrents::start_later(t.clone());
        }
        if let Some(l) = targets.iter().find(|t| ["m3u", "m3u8"].contains(&ext(t).as_str())) {
            return streams::import_later(l.clone(), false);
        }
        // Folders can be huge (or on a slow drive): walk them off the UI thread.
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let files = library::expand_all(&targets.iter().map(PathBuf::from).collect::<Vec<_>>());
            let _ = thread.queue(move |l| l.opened(targets, files));
        });
    }

    /// Second half of `open_targets`, back on the Qt thread: adds the videos found and plays the first.
    fn opened(mut self: Pin<&mut Self>, targets: Vec<String>, files: Vec<PathBuf>) {
        self.as_mut().rust_mut().store.add(&files);
        self.as_mut().publish();
        self.as_mut().enrich();
        match files.first() {
            Some(f) => {
                let path = f.to_string_lossy().into_owned();
                if let Some(t) = self.rust().store.title_containing(&path) {
                    let id = QString::from(&t.id.to_string());
                    self.play(&id, &QString::from(&path), false);
                }
            }
            // Not a video we know: files and folders are ignored like on the Mac (a dropped .srt or .pdf is not
            // something to play); anything else (a device, a missing path) goes to mpv, which says why it fails.
            None => {
                let rest: Vec<String> = targets.into_iter().filter(|t| !Path::new(t).exists()).collect();
                if !rest.is_empty() {
                    with_player(move |p| p.open_targets(rest));
                }
            }
        }
    }

    pub fn open(self: Pin<&mut Self>, targets: &QStringList) {
        self.open_targets(list(targets));
    }

    pub fn open_link(self: Pin<&mut Self>, text: &QString) {
        let t = text.to_string().trim().to_owned();
        if t.contains("://") || t.to_lowercase().starts_with("magnet:") {
            open_link(t);
        } else if !t.is_empty() {
            // A pasted file path opens like a dropped file.
            self.open_targets(vec![normalize_target(&t)]);
        }
    }

    pub fn add(self: Pin<&mut Self>, targets: &QStringList) -> QStringList {
        let targets = list(targets);
        let folders = targets.iter().filter(|t| Path::new(t).is_dir()).map(QString::from).collect();
        let paths: Vec<PathBuf> = targets.into_iter().map(PathBuf::from).collect();
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let files = library::expand_all(&paths);
            let _ = thread.queue(move |mut l| {
                l.as_mut().rust_mut().store.add(&files);
                l.as_mut().publish();
                l.enrich();
            });
        });
        folders
    }

    pub fn play(self: Pin<&mut Self>, id: &QString, path: &QString, from_start: bool) {
        let Some(t) = self.rust().store.title(Self::id(id)) else { return };
        let path = path.to_string();
        let Some(item) = t.items.iter().find(|i| i.path == path).or(t.resume_item()) else { return };
        // Mac resumeMode: "resume" (with Start Over) or "restart".
        let resume = settings().resume_mode != "restart";
        let entries: Vec<Entry> = t
            .items
            .iter()
            .map(|i| Entry {
                name: label(t, i),
                target: i.path.clone(),
                start: if resume && i.in_progress() { i.position } else { 0.0 },
                live: false,
                library: true,
            })
            .collect();
        let index = t.items.iter().position(|i| i.path == item.path).unwrap_or(0);
        let start = if from_start { 0.0 } else { entries[index].start };
        with_player(move |p| p.play_entries(entries, index, start));
    }

    pub fn update_progress(mut self: Pin<&mut Self>, path: &QString, position: f64, duration: f64) {
        let path = path.to_string();
        if self.rust().store.title_containing(&path).is_some() {
            self.as_mut().rust_mut().store.update_progress(&path, position, duration);
            self.publish();
        }
    }

    pub fn remove(mut self: Pin<&mut Self>, id: &QString) {
        self.as_mut().rust_mut().store.remove(Self::id(id));
        self.publish();
    }

    pub fn set_watched(mut self: Pin<&mut Self>, id: &QString, watched: bool) {
        self.as_mut().rust_mut().store.set_watched(Self::id(id), watched);
        self.publish();
    }

    pub fn refresh(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().store.retry_unmatched();
        self.enrich();
    }

    pub fn refresh_all(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().store.refresh_all();
        self.as_mut().publish();
        self.enrich();
    }

    /// Deletes the images and looks matched titles up again so they download anew.
    pub fn clear_images(mut self: Pin<&mut Self>) {
        kinora_core::tmdb::clear_images(&paths::images_dir());
        let mut r = self.as_mut().rust_mut();
        r.store.forget_images();
        r.colours.clear();
        self.as_mut().set_palettes(QString::from("{}"));
        self.as_mut().publish();
        self.enrich();
    }

    pub fn reset_progress(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().store.reset_progress();
        self.publish();
    }

    pub fn enrich(mut self: Pin<&mut Self>) {
        if *self.enriching() {
            return;
        }
        let (Some(tmdb), Some(t)) = (tmdb(), self.rust().store.next_pending()) else {
            // Lookups done (or no key): episodes still without a picture get a frame of their own.
            self.grab_frames();
            return;
        };
        self.as_mut().set_enriching(true);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            // Run in its own task so even a panic ends in an error (and clears `enriching`).
            let r = crate::RT.spawn(async move { library::enrich_title(&tmdb, &t).await }).await;
            let r = r.unwrap_or_else(|e| Err(kinora_core::Error::Message(e.to_string())));
            let _ = thread.queue(move |mut l| {
                l.as_mut().set_enriching(false);
                match r {
                    Ok(e) => {
                        // Skipped when a Fix Match (or anything else) settled the title during the lookup.
                        if l.as_mut().rust_mut().store.apply_if_pending(&e) {
                            l.as_mut().rust_mut().colours.remove(&e.id);
                            l.as_mut().publish();
                        }
                        l.as_mut().set_notice(QString::default());
                        l.enrich();
                    }
                    // Stop the run on network or key errors; it is retried later.
                    Err(e) => l.set_notice(QString::from(&e.to_string())),
                }
            });
        });
    }

    /// Series episodes TMDB has no still for get a frame from the file itself, one at a time on a
    /// background thread. Frames are named after the file, so a later run reuses them.
    fn grab_frames(mut self: Pin<&mut Self>) {
        if self.rust().framing {
            return;
        }
        let r = self.rust();
        let todo: Vec<String> = r
            .store
            .titles()
            .iter()
            .filter(|t| t.kind == Kind::Series)
            .flat_map(|t| &t.items)
            .filter(|i| i.still_file.is_none() && !r.no_frame.contains(&i.path) && Path::new(&i.path).is_file())
            .map(|i| i.path.clone())
            .collect();
        if todo.is_empty() {
            return;
        }
        self.as_mut().rust_mut().framing = true;
        let thread = self.qt_thread();
        std::thread::spawn(move || {
            let dir = paths::images_dir();
            let _ = std::fs::create_dir_all(&dir);
            for path in todo {
                let name = frame_name(&path);
                let out = dir.join(&name);
                let ok = out.is_file() || super::thumbs::grab_frame(&path, &out);
                let _ = thread.queue(move |mut l| {
                    if !ok {
                        l.as_mut().rust_mut().no_frame.insert(path);
                    } else if l.as_mut().rust_mut().store.set_still(&path, &name) {
                        l.as_mut().publish();
                    }
                });
            }
            let _ = thread.queue(|mut l| l.as_mut().rust_mut().framing = false);
        });
    }

    fn apply(mut self: Pin<&mut Self>, e: &Title) {
        let mut r = self.as_mut().rust_mut();
        r.store.apply_enriched(e);
        r.colours.remove(&e.id);
        self.publish();
    }

    pub fn search(mut self: Pin<&mut Self>, id: &QString, query: &QString) {
        let kind = self.rust().store.title(Self::id(id)).map_or(Kind::Movie, |t| t.kind);
        let Some(tmdb) = tmdb() else {
            self.set_match_error(QString::from("Add your TMDB key in Settings first."));
            return;
        };
        self.as_mut().set_match_error(QString::default());
        let query = query.to_string();
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = tmdb.search(&query, kind, None).await;
            let _ = thread.queue(move |l| match r {
                Ok(hits) => {
                    let v: Vec<Value> = hits
                        .iter()
                        .map(|h| json!({"id": h.id, "name": h.display_name(), "year": h.year(), "overview": h.overview}))
                        .collect();
                    l.set_matches(QString::from(&Value::Array(v).to_string()));
                }
                Err(e) => l.set_match_error(QString::from(&e.to_string())),
            });
        });
    }

    pub fn rematch(self: Pin<&mut Self>, id: &QString, tmdb_id: i64) {
        let (Some(tmdb), Some(t)) = (tmdb(), self.rust().store.title(Self::id(id)).cloned()) else { return };
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = library::rematch(&tmdb, &t, tmdb_id).await;
            let _ = thread.queue(move |mut l| match r {
                Ok(e) => {
                    l.as_mut().apply(&e);
                    l.set_notice(QString::default());
                }
                Err(e) => l.set_notice(QString::from(&e.to_string())),
            });
        });
    }

    pub fn want_palette(mut self: Pin<&mut Self>, id: &QString) {
        let id = Self::id(id);
        let Some(t) = self.rust().store.title(id) else { return };
        let Some(file) = t.poster_file.clone().or(t.backdrop_file.clone()) else { return };
        if self.rust().colours.contains_key(&id) {
            return;
        }
        self.as_mut().rust_mut().colours.insert(id, None);
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let p = std::fs::read(paths::images_dir().join(file)).ok().and_then(|b| palette::from_image(&b));
            let _ = thread.queue(move |mut l| {
                l.as_mut().rust_mut().colours.insert(id, p);
                let map: serde_json::Map<String, Value> = l
                    .rust()
                    .colours
                    .iter()
                    .filter_map(|(k, p)| Some((k.to_string(), json!({"accent": p.as_ref()?.accent, "tint": p.as_ref()?.tint}))))
                    .collect();
                l.set_palettes(QString::from(&Value::Object(map).to_string()));
            });
        });
    }

    /// Restarts the folder watcher for the current watched folders.
    fn rewatch(mut self: Pin<&mut Self>) {
        let thread = self.qt_thread();
        let w = folders::watch(&settings().watched_folders, move || {
            let _ = thread.queue(|l| l.folders_changed());
        });
        self.as_mut().rust_mut().watcher = w.ok();
    }

    /// Sync now and again 30 s later (catches files that were still being copied).
    fn folders_changed(self: Pin<&mut Self>) {
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            tokio::time::sleep(Duration::from_secs(30)).await;
            let _ = thread.queue(|l| l.sync_folders());
        });
        self.sync_folders();
    }

    /// Scans the watched folders on a worker, then applies what it found here.
    fn sync_folders(self: Pin<&mut Self>) {
        let folders = settings().watched_folders;
        if folders.is_empty() {
            return;
        }
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let scanned = library::scan(&folders);
            let _ = thread.queue(move |l| l.synced(scanned));
        });
    }

    fn synced(mut self: Pin<&mut Self>, scanned: Vec<(String, Vec<PathBuf>)>) {
        let remove = settings().sync_remove_missing;
        let (added, removed) = self.as_mut().rust_mut().store.sync(&scanned, remove);
        let summary = if added == 0 && removed == 0 { "Up to date".into() } else { format!("{added} added, {removed} removed") };
        self.as_mut().set_sync_summary(QString::from(&summary));
        self.as_mut().set_last_sync(now_ms());
        if added + removed > 0 {
            self.as_mut().publish();
            self.enrich();
        }
    }

    pub fn watch(mut self: Pin<&mut Self>, folder: &QString) {
        let folder = normalize_target(&folder.to_string());
        if settings().watched_folders.contains(&folder) {
            return;
        }
        update(|s| s.watched_folders.push(folder));
        self.as_mut().rewatch();
        self.sync_folders();
    }

    pub fn unwatch(self: Pin<&mut Self>, folder: &QString) {
        let folder = folder.to_string();
        update(|s| s.watched_folders.retain(|f| *f != folder));
        self.rewatch();
    }

    pub fn scan_now(self: Pin<&mut Self>) {
        self.sync_folders();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn title_view_fields() {
        let mut t = Title::new(
            Kind::Series,
            "Show".into(),
            None,
            vec![
                Item { path: "/s/a.mkv".into(), season: Some(1), episode: Some(1), watched: true, ..Default::default() },
                Item { path: "/s/b.mkv".into(), season: Some(1), episode: Some(2), name: Some("Two".into()), ..Default::default() },
            ],
        );
        t.items[0].last_played = Some(Default::default());
        let v = title_json(&t);
        assert_eq!(v["resume"], 1);
        assert_eq!(v["continuing"], true);
        assert_eq!(v["items"][1]["label"], "S1E2 · Two");
        assert_eq!(v["items"][0]["label"], "S1E1 · Show");
        assert_eq!(v["items"][0]["file"], "a.mkv");
        assert_eq!(dir_url(Path::new("/d/images")), "file:///d/images/");
        assert_eq!(url_ext("https://x.tv/live/tv.M3U8?token=a/b.mp4"), "m3u8");
        assert_eq!(url_ext("https://x.m3u"), "");
        assert_eq!(url_ext("https://x/a.mkv#t=1"), "mkv");
        assert_eq!(dir_url(Path::new("C:\\K\\images")), "file:///C:/K/images/");
    }
}
