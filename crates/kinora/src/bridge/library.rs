//! The library for QML (port of Library.swift's UI side and AppModel's open/play/folder logic):
//! titles, metadata lookup, palettes, Fix Match, watched folders and routing of opened files.
use super::player::{self, Entry, normalize_target};
use super::settings::{settings, update};
use super::{share, streams, torrents};
use kinora_core::share::progress::ProgressUpdate;
use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{QList, QString, QStringList};
use kinora_core::library::folders::{self, FolderWatcher};
use kinora_core::library::{self, Library as Store};
use kinora_core::library::models::{FolderKind, Item, Kind, Title};
use kinora_core::metadata::palette::{self, Palette};
use kinora_core::share::merge::{self, Merged};
use kinora_core::{paths, services::tmdb::Tmdb};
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
        /// What "Delete" of title `id` (only `path` when it is not "") would move to the Trash:
        /// JSON {files, bytes}. Only files on this device.
        #[qinvokable]
        #[cxx_name = "deleteInfo"]
        fn delete_info(self: &Library, id: &QString, path: &QString) -> QString;
        /// Moves those files and their subtitles to the Trash and drops them from the library;
        /// "" or why some could not be moved.
        #[qinvokable]
        #[cxx_name = "deleteFiles"]
        fn delete_files(self: Pin<&mut Library>, id: &QString, path: &QString) -> QString;
        /// "Move to Videos": the title becomes a plain video (no lookup, a frame as its picture).
        #[qinvokable]
        #[cxx_name = "moveToVideos"]
        fn move_to_videos(self: Pin<&mut Library>, id: &QString);
        /// "Move to Movies or Series": the video is filed by its name and looked up.
        #[qinvokable]
        #[cxx_name = "moveToMedia"]
        fn move_to_media(self: Pin<&mut Library>, id: &QString);
        /// What a watched folder holds ("auto", "media" or "videos"); its existing titles follow.
        #[qinvokable]
        #[cxx_name = "setFolderKind"]
        fn set_folder_kind(self: Pin<&mut Library>, folder: &QString, kind: &QString);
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
    /// The titles QML shows: this library joined with paired devices' libraries.
    shown: Vec<Merged>,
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
            shown: Vec::new(),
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
            match kinora_core::streams::torrent::download_torrent_file(&t).await {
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
    // Videos: the folder they sit in (a filter chip) and when they were added (sort).
    v["folder"] = t.items.first().and_then(|i| Path::new(&i.path).parent()).and_then(Path::file_name).map_or(String::new(), |f| f.to_string_lossy().into()).into();
    v["addedMs"] = t.added.map_or(0, |d| d.timestamp_millis()).into();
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

/// Paired device id → (name, online).
type Devices = HashMap<String, (String, bool)>;

/// An item on a paired device that is off (or no longer paired) cannot play.
fn offline(device: &Option<String>, devices: &Devices) -> bool {
    device.as_ref().is_some_and(|id| !devices.get(id).is_some_and(|d| d.1))
}

/// A merged title as QML sees it: `title_json` plus `devices` (ids, "" = this device), `remote` (all
/// files on other devices), `deviceName` (their names), `offline` (nothing can play now) and, per
/// item, `device`, `deviceName` and `offline`.
fn merged_json(m: &Merged, devices: &Devices) -> Value {
    let mut v = title_json(&m.title);
    let name = |d: &Option<String>| d.as_ref().map_or(String::new(), |id| devices.get(id).map_or("another device".into(), |d| d.0.clone()));
    let remote = !m.devices.is_empty() && !m.devices.contains(&None);
    v["devices"] = m.devices.iter().map(|d| d.clone().unwrap_or_default()).collect::<Vec<_>>().into();
    v["remote"] = remote.into();
    v["deviceName"] = if remote { m.devices.iter().map(name).collect::<Vec<_>>().join(", ") } else { String::new() }.into();
    v["offline"] = (!m.item_devices.is_empty() && m.item_devices.iter().all(|d| offline(d, devices))).into();
    for (j, d) in m.item_devices.iter().enumerate() {
        let iv = &mut v["items"][j];
        iv["device"] = d.clone().unwrap_or_default().into();
        iv["deviceName"] = name(d).into();
        iv["offline"] = offline(d, devices).into();
        if d.is_some() {
            iv["file"] = "".into(); // the path is only "kinora://<device>/<item>"
        }
    }
    if remote && m.title.kind == Kind::Video {
        v["folder"] = v["deviceName"].clone();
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

/// Publishes the titles again (paired devices' libraries changed). Any thread.
pub fn republish_later() {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(|l| l.publish());
    }
}

/// A file downloaded from a paired device joins the library as `item` of `title`. Any thread.
pub fn add_downloaded_later(title: kinora_core::library::models::Title, item: kinora_core::library::models::Item) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |mut l| {
            l.as_mut().rust_mut().store.add_downloaded(&title, item);
            l.as_mut().publish();
            l.enrich(); // a title the other device had not looked up
        });
    }
}

/// Item `old` is now file `new` (a compressed copy). Any thread.
pub fn replace_path_later(old: String, new: String) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |mut l| {
            l.as_mut().rust_mut().store.replace_path(&old, &new);
            l.publish();
        });
    }
}

/// Watch progress a paired device sent for local file `path`. Any thread.
pub fn apply_remote_progress_later(path: String, u: kinora_core::share::progress::ProgressUpdate) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |mut l| {
            if l.as_mut().rust_mut().store.apply_remote_progress(&path, &u) {
                l.publish();
            }
        });
    }
}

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

mod edit;
mod import;
mod metadata;
mod watching;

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

    #[test]
    fn merged_titles_name_their_devices() {
        let ep = |path: &str, e| Item { path: path.into(), season: Some(1), episode: Some(e), ..Default::default() };
        let t = Title::new(Kind::Series, "Show".into(), None, vec![ep("/s/a.mkv", 1), ep("kinora://pc/ab", 2)]);
        let m = Merged { title: t.clone(), item_devices: vec![None, Some("pc".into())], devices: vec![None, Some("pc".into())] };
        let mut devices = Devices::from([("pc".to_string(), ("PC".to_string(), true))]);
        let v = merged_json(&m, &devices);
        assert_eq!(v["devices"], json!(["", "pc"]));
        assert_eq!((v["remote"].clone(), v["offline"].clone(), v["deviceName"].clone()), (json!(false), json!(false), json!("")));
        assert_eq!((v["items"][1]["device"].clone(), v["items"][1]["deviceName"].clone()), (json!("pc"), json!("PC")));
        assert_eq!(v["items"][0]["deviceName"], "");
        devices.get_mut("pc").unwrap().1 = false;
        let v = merged_json(&m, &devices);
        assert_eq!((v["offline"].clone(), v["items"][1]["offline"].clone(), v["items"][0]["offline"].clone()), (json!(false), json!(true), json!(false)));
        // All files on the PC, which is off: greyed, labelled.
        let r = Merged { title: Title::new(Kind::Movie, "Film".into(), None, vec![ep("kinora://pc/cd", 1)]), item_devices: vec![Some("pc".into())], devices: vec![Some("pc".into())] };
        let v = merged_json(&r, &devices);
        assert_eq!((v["remote"].clone(), v["offline"].clone(), v["deviceName"].clone()), (json!(true), json!(true), json!("PC")));
    }
}
