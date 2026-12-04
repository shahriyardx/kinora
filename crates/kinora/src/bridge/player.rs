//! The mpv player exposed to QML (port of MPVPlayer.swift plus the queue and stop logic of AppModel.swift).
use std::ffi::CString;
use super::settings::{plugin_paths, settings, update, update_quiet};
use super::share;
use super::thumbs::Thumbnailer;
use kinora_core::share::merge;
use crate::platform::keep_awake::KeepAwake;
use crate::platform::media_keys::{MediaControlEvent, MediaKeys, MediaPosition, NowPlaying, SeekDirection};
use core::pin::Pin;
use cxx_qt::{CxxQtThread, CxxQtType, Threading};
use cxx_qt_lib::{QList, QString, QStringList, QUrl};
use libmpv2::{Format, Mpv, events::Event, events::PropertyData};
use serde::{Deserialize, Serialize};
use std::sync::OnceLock;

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
        /// Raw `mpv_handle*` for the video item.
        #[qproperty(u64, handle)]
        /// Something is playing (or loading): the player view is shown.
        #[qproperty(bool, active)]
        /// Opening the file or stream, or refilling the network cache: show a spinner.
        #[qproperty(bool, waiting)]
        #[qproperty(f64, position)]
        #[qproperty(f64, duration)]
        #[qproperty(bool, paused)]
        #[qproperty(f64, volume)]
        #[qproperty(bool, muted)]
        #[qproperty(f64, speed)]
        /// Current chapter index, -1 when none.
        #[qproperty(i32, chapter)]
        /// mpv `track-list` as JSON (objects with id, type, title, lang, selected, ...).
        #[qproperty(QString, tracks)]
        /// mpv `chapter-list` as JSON (objects with title, time).
        #[qproperty(QString, chapters)]
        #[qproperty(QString, media_info, cxx_name = "mediaInfo")]
        #[qproperty(QString, tag_title, cxx_name = "tagTitle")]
        #[qproperty(QString, tag_artist, cxx_name = "tagArtist")]
        #[qproperty(QString, tag_album, cxx_name = "tagAlbum")]
        /// "Could not play …" after a playback error; QML clears it after showing it.
        #[qproperty(QString, failure)]
        /// The queue as JSON: [{name, target, start, live}].
        #[qproperty(QString, queue)]
        #[qproperty(i32, queue_index, cxx_name = "queueIndex")]
        /// Name, target and live flag of the current queue entry.
        #[qproperty(QString, name)]
        #[qproperty(QString, target)]
        #[qproperty(bool, live)]
        /// Position we resumed from (> 0): the player offers "Start Over". QML sets it to 0 to hide.
        #[qproperty(f64, resume_offer, cxx_name = "resumeOffer")]
        /// A learned intro for this file's season (kinora_core::playback::intros): Skip Intro over
        /// [introStart, introEnd). introEnd is 0 when there is none.
        #[qproperty(f64, intro_start, cxx_name = "introStart")]
        #[qproperty(f64, intro_end, cxx_name = "introEnd")]
        /// Changes when a new scrub preview is ready at image://thumbs/<thumb>; 0 = none.
        #[qproperty(i32, thumb)]
        #[qproperty(QString, eq_preset, cxx_name = "eqPreset")]
        #[qproperty(bool, normalize)]
        #[qproperty(bool, night)]
        /// Plugins are loaded: keys without an action go to mpv.
        #[qproperty(bool, plugins)]
        /// Items plugins added to the right-click menu, as JSON [{id, label, checked}] (checked: true,
        /// false or null for a plain item). Choosing one sends `script-message <id>`.
        #[qproperty(QString, plugin_menu, cxx_name = "pluginMenu")]
        type Player = super::PlayerRust;

        /// Throttled playback progress (moves > 5 s, end of file, stop) for the library.
        #[qsignal]
        fn progress(self: Pin<&mut Player>, target: &QString, position: f64, duration: f64);
        /// Playback stopped and the queue was cleared.
        #[qsignal]
        fn stopped(self: Pin<&mut Player>);
        /// A file on a paired device stopped because the device can no longer be reached. `queue`
        /// and `index` play it again from `position` (Try again).
        #[qsignal]
        fn unreachable(self: Pin<&mut Player>, device: &QString, position: f64, queue: &QString, index: i32);
        /// A plugin asked for a notice (`script-message kinora-toast <text> [icon]`).
        #[qsignal]
        fn toast(self: Pin<&mut Player>, text: &QString, icon: &QString);

        /// Plays files, paths or URLs as a new queue.
        #[qinvokable]
        #[cxx_name = "openFiles"]
        fn open_files(self: Pin<&mut Player>, targets: &QStringList);
        /// Plays `entries` (JSON [{name, target, start?, live?}]) starting at `index`.
        #[qinvokable]
        #[cxx_name = "playQueue"]
        fn play_queue(self: Pin<&mut Player>, entries: &QString, index: i32);
        #[qinvokable]
        fn jump(self: Pin<&mut Player>, index: i32);
        #[qinvokable]
        fn next(self: Pin<&mut Player>);
        #[qinvokable]
        fn previous(self: Pin<&mut Player>);
        #[qinvokable]
        fn stop(self: Pin<&mut Player>);
        /// Loads enabled plugins that are not loaded yet. True when a loaded one was turned off:
        /// mpv cannot unload a script, so that needs a restart.
        #[qinvokable]
        #[cxx_name = "loadPlugins"]
        fn load_plugins(self: Pin<&mut Player>) -> bool;
        /// On quit: saves the position and volume and sends mpv nothing (see `shutdown`).
        #[qinvokable]
        fn shutdown(self: Pin<&mut Player>);
        #[qinvokable]
        #[cxx_name = "togglePause"]
        fn toggle_pause(self: Pin<&mut Player>);
        #[qinvokable]
        fn seek(self: Pin<&mut Player>, seconds: f64);
        #[qinvokable]
        #[cxx_name = "seekBy"]
        fn seek_by(self: Pin<&mut Player>, seconds: f64);
        /// Sets any mpv property from its string form.
        #[qinvokable]
        fn set(self: Pin<&mut Player>, name: &QString, value: &QString);
        /// Reads any mpv property as a string ("" when unavailable).
        #[qinvokable]
        fn get(self: &Player, name: &QString) -> QString;
        /// Runs an mpv command, e.g. ["cycle", "mute"]. Returns false on error.
        #[qinvokable]
        fn command(self: &Player, args: &QStringList) -> bool;
        /// Adds and selects a subtitle file (path or file: URL).
        #[qinvokable]
        #[cxx_name = "addSubtitle"]
        fn add_subtitle(self: &Player, file: &QString);
        /// Re-applies the settings to mpv (only options whose value changed).
        #[qinvokable]
        #[cxx_name = "applyPrefs"]
        fn apply_prefs(self: Pin<&mut Player>);
        /// Sets and saves the equalizer preset, loudness normalization and night mode.
        #[qinvokable]
        #[cxx_name = "setAudioFx"]
        fn set_audio_fx(self: Pin<&mut Player>, eq_preset: &QString, normalize: bool, night: bool);
        /// Saves the current frame to Pictures/Kinora; `stamp` is "yyyy-MM-dd HH.mm.ss".
        /// Returns the file path, or "" on failure.
        #[qinvokable]
        fn screenshot(self: &Player, name: &QString, stamp: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "showInFolder"]
        fn show_in_folder(self: &Player);
        /// Asks for a scrub preview at `seconds`; `thumb` changes when it is ready.
        #[qinvokable]
        #[cxx_name = "requestThumb"]
        fn request_thumb(self: &Player, seconds: f64);
        /// "intro", "credits" or "" for a chapter title (Skip Intro / Skip Credits).
        #[qinvokable]
        #[cxx_name = "chapterKind"]
        fn chapter_kind(self: &Player, title: &QString) -> QString;
        /// Called by the video item once mpv can draw. Loads anything opened before that.
        #[qinvokable]
        #[cxx_name = "videoReady"]
        fn video_ready(self: Pin<&mut Player>);
    }

    impl cxx_qt::Threading for Player {}
    impl cxx_qt::Initialize for Player {}
}

/// Lets other threads (single instance listener) reach the player.
pub static THREAD: OnceLock<CxxQtThread<qobject::Player>> = OnceLock::new();

#[derive(Serialize, Deserialize, Clone)]
pub struct Entry {
    pub name: String,
    pub target: String,
    /// Where to start (resume position); > 5 s offers "Start Over".
    #[serde(default)]
    pub start: f64,
    #[serde(default)]
    pub live: bool,
    /// A library item: its resume position is tracked while it plays.
    #[serde(default)]
    pub library: bool,
}

#[derive(Default)]
pub struct PlayerRust {
    handle: u64,
    active: bool,
    waiting: bool,
    position: f64,
    duration: f64,
    paused: bool,
    volume: f64,
    muted: bool,
    speed: f64,
    chapter: i32,
    tracks: QString,
    chapters: QString,
    media_info: QString,
    tag_title: QString,
    tag_artist: QString,
    tag_album: QString,
    failure: QString,
    queue: QString,
    queue_index: i32,
    name: QString,
    target: QString,
    live: bool,
    resume_offer: f64,
    thumb: i32,
    eq_preset: QString,
    normalize: bool,
    night: bool,
    plugins: bool,
    plugin_menu: QString,

    mpv: Option<Mpv>,
    thumbs: Option<Thumbnailer>,
    video_ready: bool,
    pending: Option<(String, f64)>,
    entries: Vec<Entry>,
    /// True once mpv has started playing (after the resume seek). Earlier time-pos values are not real progress.
    file_ready: bool,
    /// From `loadfile` until mpv reports the new file loaded: events still queued for the previous
    /// file (a seek's restart, its time-pos) must not count as progress of the new one.
    loading: bool,
    last_saved: f64,
    last_error: String,
    /// mpv options as last applied from the settings.
    applied: Vec<(String, String)>,
    media: Option<MediaKeys>,
    awake: Option<KeepAwake>,
    /// (active, paused) when keep-awake was last decided.
    awake_for: (bool, bool),
    /// Bumped on every volume change; the save runs once it has been quiet for 500 ms.
    volume_changes: u64,
    intro_start: f64,
    intro_end: f64,
    /// Learned intros (loaded on first use) and this file's season key.
    intros: Option<kinora_core::playback::intros::Intros>,
    file_prefs: Option<kinora_core::playback::file_prefs::FilePrefs>,
    intro_key: Option<String>,
    /// Position when a user seek started, and whether playback has restarted since: the next
    /// time-pos is where it landed (see `learn_intro`).
    seek_from: Option<f64>,
    seek_landed: bool,
    /// Plugin script paths given to mpv (at start and by `load_plugins`).
    scripts: Vec<String>,
    menu: Vec<serde_json::Value>,
}

enum Ev {
    Prop(String, Val),
    FileLoaded,
    VideoReconfig,
    PlaybackRestart,
    Seek,
    Failed(i32),
    Error(String),
    Message(Vec<String>),
}

enum Val {
    Double(f64),
    Flag(bool),
    Int(i64),
    Str(String),
    None,
}

pub fn format_time(t: f64) -> String {
    if !t.is_finite() || t < 0.0 {
        return "0:00".into();
    }
    let s = t as i64;
    let (h, m, sec) = (s / 3600, s % 3600 / 60, s % 60);
    if h > 0 { format!("{h}:{m:02}:{sec:02}") } else { format!("{m}:{sec:02}") }
}

/// What mpv opens: links as they are, `file:` URLs and relative paths as absolute paths.
pub fn normalize_target(t: &str) -> String {
    if t.starts_with("file:") {
        return QUrl::from(t).to_local_file().map_or(t.to_owned(), |p| p.to_string());
    }
    if t.contains("://") || t.starts_with("magnet:") {
        return t.to_owned();
    }
    std::path::absolute(t).map_or(t.to_owned(), |p| p.to_string_lossy().into_owned())
}

/// A library item on a paired device (`kinora://<device>/<item>`).
fn is_remote(target: &str) -> bool {
    kinora_core::share::merge::parse_remote(target).is_some()
}

/// Whether playback of `target` that failed or broke off ends in the "no longer reachable" dialog:
/// only for a paired device's file while `reachable` says that device is not; otherwise it is the usual
/// "Could not play" failure.
fn device_lost(target: &str, reachable: impl Fn(&str) -> bool) -> bool {
    merge::parse_remote(target).is_some_and(|(peer, _)| !reachable(peer))
}

fn entry_for(target: String) -> Entry {
    let name = match target.split_once("://") {
        Some((_, rest)) => rest.split('/').next().unwrap_or(&target).to_owned(),
        None => std::path::Path::new(&target)
            .file_stem()
            .map_or(target.clone(), |s| s.to_string_lossy().into_owned()),
    };
    Entry { name, target, start: 0.0, live: false, library: false }
}

impl cxx_qt::Initialize for qobject::Player {
    fn initialize(mut self: Pin<&mut Self>) {
        let s = settings();
        let scripts = plugin_paths();
        let mut mpv = Mpv::with_initializer(|init| {
            for (k, v) in [
                ("vo", "libmpv"), ("keep-open", "yes"), ("input-default-bindings", "yes"),
                ("input-builtin-bindings", "no"), ("input-vo-keyboard", "no"), ("osc", "no"),
                ("sub-auto", "fuzzy"), ("volume-max", "200"), ("hr-seek", "default"), ("cache", "yes"),
                ("demuxer-max-bytes", "200MiB"), ("demuxer-max-back-bytes", "100MiB"),
                ("demuxer-readahead-secs", "30"), ("target-colorspace-hint", "yes"),
            ] {
                init.set_option(k, v)?;
            }
            if !scripts.is_empty() {
                // Scripts read their options as they start, inside this initializer: before `apply_prefs`.
                init.set_option("script-opts", kinora_core::playback::plugins::script_opts(&s.plugin_options).as_str())?;
                init.set_option("scripts", scripts.join(if cfg!(windows) { ";" } else { ":" }).as_str())?;
            }
            Ok(())
        })
        .expect("could not start mpv");
        // SAFETY: valid handle, static C string.
        unsafe { libmpv2_sys::mpv_request_log_messages(mpv.ctx.as_ptr(), c"warn".as_ptr()) };
        for (name, fmt) in [
            ("time-pos", Format::Double), ("duration", Format::Double), ("pause", Format::Flag),
            ("mute", Format::Flag), ("volume", Format::Double), ("speed", Format::Double),
            ("track-list", Format::String), ("chapter-list", Format::String),
            ("eof-reached", Format::Flag), ("chapter", Format::Int64), ("paused-for-cache", Format::Flag),
        ] {
            mpv.observe_property(name, fmt, 0).ok();
        }
        let thread = self.qt_thread();
        mpv.set_wakeup_callback(move || {
            let _ = thread.queue(|p: Pin<&mut qobject::Player>| p.drain_events());
        });
        let handle = mpv.ctx.as_ptr() as u64;
        let thread = self.qt_thread();
        let thumbs = Thumbnailer::new(move |has| {
            let _ = thread.queue(move |mut p: Pin<&mut qobject::Player>| {
                let n = if has { (*p.thumb()).max(0) + 1 } else { 0 };
                p.as_mut().set_thumb(n);
            });
        });
        {
            let mut r = self.as_mut().rust_mut();
            r.mpv = Some(mpv);
            r.thumbs = Some(thumbs);
            r.eq_preset = QString::from(&s.eq_preset);
            r.normalize = s.normalize_audio;
            r.plugins = !scripts.is_empty();
            r.plugin_menu = QString::from("[]");
            r.scripts = scripts;
            r.night = s.night_audio;
            r.paused = true;
            r.speed = 1.0;
            r.chapter = -1;
            r.queue = QString::from("[]");
            r.tracks = QString::from("[]");
            r.chapters = QString::from("[]");
        }
        self.as_mut().apply_prefs();
        self.set_str("volume", &s.start_volume().to_string());
        if std::env::args().any(|a| a == "--mute") {
            self.set_str("mute", "yes"); // for testing: video plays silently
        }
        let _ = THREAD.set(self.qt_thread());
        self.set_handle(handle);
    }
}

mod controls;
mod file_prefs;
mod intro;
mod plugins;
mod mpv;
mod queue;
mod system;

#[cfg(test)]
mod tests {
    #[test]
    fn names_and_times() {
        assert_eq!(super::format_time(3725.0), "1:02:05");
        assert_eq!(super::format_time(65.4), "1:05");
        assert_eq!(super::entry_for("/m/The Film.mkv".into()).name, "The Film");
        assert_eq!(super::entry_for("https://example.com/live/x.m3u8".into()).name, "example.com");
    }

    #[test]
    fn only_an_unreachable_device_is_lost() {
        let online = |peer: &str| peer == "pc";
        assert!(super::device_lost("kinora://attic/ab12", online));
        assert!(!super::device_lost("kinora://pc/ab12", online));
        assert!(!super::device_lost("/films/a.mkv", online));
        assert!(!super::device_lost("https://x.tv/a.m3u8", |_| false));
    }
}
