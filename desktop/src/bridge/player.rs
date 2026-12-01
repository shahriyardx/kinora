//! The mpv player exposed to QML (port of MPVPlayer.swift plus the queue and stop logic of AppModel.swift).
use std::ffi::CString;
use super::settings::{plugin_paths, settings, update, update_quiet};
use super::thumbs::Thumbnailer;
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
        /// A learned intro for this file's season (kinora_core::intros): Skip Intro over
        /// [introStart, introEnd). introEnd is 0 when there is none.
        #[qproperty(f64, intro_start, cxx_name = "introStart")]
        #[qproperty(f64, intro_end, cxx_name = "introEnd")]
        /// Changes when a new scrub preview is ready at image://thumbs/<thumb>; 0 = none.
        #[qproperty(i32, thumb)]
        #[qproperty(QString, eq_preset, cxx_name = "eqPreset")]
        #[qproperty(bool, normalize)]
        type Player = super::PlayerRust;

        /// Throttled playback progress (moves > 5 s, end of file, stop) for the library.
        #[qsignal]
        fn progress(self: Pin<&mut Player>, target: &QString, position: f64, duration: f64);
        /// Playback stopped and the queue was cleared.
        #[qsignal]
        fn stopped(self: Pin<&mut Player>);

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
        /// Sets and saves the equalizer preset and loudness normalization.
        #[qinvokable]
        #[cxx_name = "setAudioFx"]
        fn set_audio_fx(self: Pin<&mut Player>, eq_preset: &QString, normalize: bool);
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
    intros: Option<kinora_core::intros::Intros>,
    intro_key: Option<String>,
    /// Position when a user seek started, and whether playback has restarted since: the next
    /// time-pos is where it landed (see `learn_intro`).
    seek_from: Option<f64>,
    seek_landed: bool,
}

enum Ev {
    Prop(String, Val),
    FileLoaded,
    VideoReconfig,
    PlaybackRestart,
    Seek,
    Failed(i32),
    Error(String),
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
            ("eof-reached", Format::Flag), ("chapter", Format::Int64),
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

/// mpv's string value of property `name` ("" when unset). Blocks until mpv's core answers, so it
/// must not run on the GUI thread during playback (see `Player::set_str`).
fn read_string(ctx: usize, name: &str) -> String {
    let Ok(n) = CString::new(name) else { return String::new() };
    // SAFETY: `ctx` is a live mpv handle (see `read_later`); the returned string is freed by mpv_free.
    unsafe {
        let p = libmpv2_sys::mpv_get_property_string(ctx as *mut libmpv2_sys::mpv_handle, n.as_ptr());
        if p.is_null() {
            return String::new();
        }
        let s = std::ffi::CStr::from_ptr(p).to_string_lossy().into_owned();
        libmpv2_sys::mpv_free(p.cast());
        s
    }
}

impl qobject::Player {
    fn mpv(&self) -> Option<&Mpv> {
        self.rust().mpv.as_ref()
    }

    // Never wait for mpv's core on this (GUI) thread: the core can be waiting for the video output,
    // which waits for Qt's render thread, which waits for this thread to request the next frame
    // (MpvItem's update callback). So writes are asynchronous and the automatic reads run on a
    // worker thread (`read_later`). Only reads the user triggers from a menu stay synchronous.

    fn set_str(&self, name: &str, value: &str) {
        let Some(m) = self.mpv() else { return };
        let (Ok(n), Ok(v)) = (CString::new(name), CString::new(value)) else { return };
        let mut p = v.as_ptr();
        // SAFETY: mpv copies the name and the string before returning.
        unsafe {
            libmpv2_sys::mpv_set_property_async(
                m.ctx.as_ptr(), 0, n.as_ptr(), libmpv2_sys::mpv_format_MPV_FORMAT_STRING,
                (&mut p as *mut *const std::ffi::c_char).cast(),
            );
        }
    }

    fn string(&self, name: &str) -> String {
        self.mpv().map(|m| read_string(m.ctx.as_ptr() as usize, name)).unwrap_or_default()
    }

    /// Queues an mpv command; false only when the arguments are invalid.
    fn cmd(&self, args: &[&str]) -> bool {
        let Some(m) = self.mpv() else { return false };
        let Ok(owned) = args.iter().map(|a| CString::new(*a)).collect::<Result<Vec<_>, _>>() else { return false };
        if owned.is_empty() {
            return false;
        }
        let mut ptrs: Vec<*const std::ffi::c_char> = owned.iter().map(|a| a.as_ptr()).collect();
        ptrs.push(std::ptr::null());
        // SAFETY: mpv copies the arguments before returning.
        unsafe { libmpv2_sys::mpv_command_async(m.ctx.as_ptr(), 0, ptrs.as_mut_ptr()) >= 0 }
    }

    /// Reads `names` on a worker thread and hands the values (same order) to `done` on this thread.
    fn read_later(&self, names: &'static [&'static str], done: impl FnOnce(Pin<&mut Self>, Vec<String>) + Send + 'static) {
        let Some(m) = self.mpv() else { return };
        // The handle stays valid: mpv lives until the process ends (`main` exits without tearing it down).
        let ctx = m.ctx.as_ptr() as usize;
        let thread = self.qt_thread();
        std::thread::spawn(move || {
            let values = names.iter().map(|n| read_string(ctx, n)).collect();
            let _ = thread.queue(move |p| done(p, values));
        });
    }

    /// Pushes the settings into mpv (MPVPlayer.applyPrefs), skipping options that did not change.
    pub fn apply_prefs(mut self: Pin<&mut Self>) {
        let opts = kinora_core::prefs::mpv_options(&settings());
        for (k, v) in &opts {
            if !self.rust().applied.iter().any(|(ak, av)| ak == k && av == v) {
                self.set_str(k, v);
            }
        }
        self.as_mut().rust_mut().applied = opts;
    }

    fn drain_events(mut self: Pin<&mut Self>) {
        let mut evs = Vec::new();
        if let Some(mpv) = self.mpv() {
            while let Some(ev) = mpv.wait_event(0.0) {
                evs.push(match ev {
                    Ok(Event::PropertyChange { name, change, .. }) => Ev::Prop(
                        name.to_owned(),
                        match change {
                            PropertyData::Double(v) => Val::Double(v),
                            PropertyData::Flag(v) => Val::Flag(v),
                            PropertyData::Int64(v) => Val::Int(v),
                            PropertyData::Str(v) | PropertyData::OsdStr(v) => Val::Str(v.to_owned()),
                            PropertyData::None => Val::None,
                        },
                    ),
                    Ok(Event::LogMessage { prefix, level, text, .. }) => {
                        eprintln!("mpv: {prefix}: {}", text.trim_end());
                        if level != "error" && level != "fatal" {
                            continue;
                        }
                        Ev::Error(text.trim().to_owned())
                    }
                    Ok(Event::FileLoaded) => Ev::FileLoaded,
                    Ok(Event::VideoReconfig) => Ev::VideoReconfig,
                    Ok(Event::PlaybackRestart) => Ev::PlaybackRestart,
                    Ok(Event::Seek) => Ev::Seek,
                    // libmpv2 reports an end-file error as Err.
                    Err(libmpv2::Error::Raw(code)) => Ev::Failed(code),
                    _ => continue,
                });
            }
        }
        for ev in evs {
            match ev {
                Ev::Prop(name, v) => self.as_mut().property(&name, v),
                Ev::Error(text) => self.as_mut().rust_mut().last_error = text,
                Ev::PlaybackRestart => {
                    let mut r = self.as_mut().rust_mut();
                    r.file_ready = !r.loading;
                    r.seek_landed = r.seek_from.is_some();
                }
                Ev::Seek => {
                    // Only seeks while a file plays (not the resume seek while loading).
                    if self.rust().file_ready && !self.rust().loading && self.rust().seek_from.is_none() {
                        let from = *self.position();
                        self.as_mut().rust_mut().seek_from = Some(from);
                    }
                }
                Ev::FileLoaded => {
                    self.as_mut().rust_mut().loading = false;
                    self.set_str("start", "none");
                    self.set_str("pause", "no");
                    self.set_str("speed", &settings().default_speed.to_string());
                    self.as_mut().refresh_tags();
                    self.as_mut().refresh_info();
                }
                Ev::VideoReconfig => self.as_mut().refresh_info(),
                Ev::Failed(code) => {
                    let mut why = self.rust().last_error.clone();
                    if why.is_empty() {
                        // SAFETY: mpv returns a static string for any code.
                        why = unsafe { std::ffi::CStr::from_ptr(libmpv2_sys::mpv_error_string(code)) }
                            .to_string_lossy()
                            .into_owned();
                    }
                    let name = self.name().to_string();
                    self.as_mut().set_failure(QString::from(&format!("Could not play “{name}”: {why}.")));
                    self.as_mut().stop();
                }
            }
        }
        self.sync_system();
    }

    /// Media keys, Now Playing and keep-awake follow playback (MediaSession.push, AppModel.updateAwake).
    fn sync_system(mut self: Pin<&mut Self>) {
        let now = NowPlaying {
            active: *self.active(),
            title: self.name().to_string(),
            duration: *self.duration(),
            paused: *self.paused(),
            position: *self.position(),
        };
        let state = (now.active, now.paused);
        if state != self.rust().awake_for {
            if now.active && self.rust().media.is_none() {
                let thread = self.qt_thread();
                let media = MediaKeys::new(move |e| {
                    let _ = thread.queue(move |p| p.media_event(e));
                });
                self.as_mut().rust_mut().media = media;
            }
            let wanted = now.active && !now.paused && settings().keep_awake;
            let mut r = self.as_mut().rust_mut();
            r.awake_for = state;
            if wanted != r.awake.is_some() {
                r.awake = wanted.then(KeepAwake::new);
            }
        }
        if let Some(m) = self.as_mut().rust_mut().media.as_mut() {
            m.update(&now);
        }
    }

    fn media_event(self: Pin<&mut Self>, e: MediaControlEvent) {
        let step = |d: SeekDirection, s: f64| if matches!(d, SeekDirection::Forward) { s } else { -s };
        match e {
            MediaControlEvent::Play => self.set_str("pause", "no"),
            MediaControlEvent::Pause => self.set_str("pause", "yes"),
            MediaControlEvent::Toggle => self.toggle_pause(),
            MediaControlEvent::Next => self.next(),
            MediaControlEvent::Previous => self.previous(),
            MediaControlEvent::SetPosition(MediaPosition(t)) => self.seek(t.as_secs_f64()),
            MediaControlEvent::Seek(d) => self.seek_by(step(d, 10.0)),
            MediaControlEvent::SeekBy(d, t) => self.seek_by(step(d, t.as_secs_f64())),
            _ => {}
        }
    }

    fn intros(self: Pin<&mut Self>) -> &mut kinora_core::intros::Intros {
        self.rust_mut()
            .get_mut()
            .intros
            .get_or_insert_with(|| kinora_core::intros::Intros::load(kinora_core::paths::data_dir().join("intros.json")))
    }

    /// After a user seek lands at `t`: an early forward jump of an intro's length becomes this
    /// season's learned intro (Skip Intro in its other episodes).
    fn learn_intro(mut self: Pin<&mut Self>, t: f64) {
        let Some(from) = self.as_mut().rust_mut().seek_from.take() else { return };
        self.as_mut().rust_mut().seek_landed = false;
        let (Some(key), Some(intro)) = (self.rust().intro_key.clone(), kinora_core::intros::learned(from, t)) else { return };
        self.as_mut().intros().set(&key, intro);
        self.as_mut().set_intro_start(intro.0);
        self.set_intro_end(intro.1);
    }

    fn property(mut self: Pin<&mut Self>, name: &str, v: Val) {
        match (name, v) {
            ("time-pos", Val::Double(_)) if self.rust().loading => {}
            ("time-pos", Val::Double(t)) => {
                if self.rust().seek_landed {
                    self.as_mut().learn_intro(t);
                }
                // Publishing every frame re-renders the whole UI. 4 Hz is plenty.
                if (t - self.position()).abs() >= 0.25 {
                    self.as_mut().set_position(t);
                }
                if self.rust().file_ready && (t - self.rust().last_saved).abs() > 5.0 {
                    let (target, d) = (self.target().clone(), *self.duration());
                    {
                        // Going back to this entry later resumes here, like the library does (Item.inProgress).
                        let mut r = self.as_mut().rust_mut();
                        r.last_saved = t;
                        let i = r.queue_index as usize;
                        if let Some(e) = r.entries.get_mut(i).filter(|e| e.library) {
                            e.start = if t > 30.0 && d > 0.0 && t / d < 0.92 { t } else { 0.0 };
                        }
                    }
                    self.as_mut().progress(&target, t, d);
                }
            }
            ("duration", Val::Double(d)) => self.set_duration(d),
            ("duration", Val::None) => self.set_duration(0.0),
            ("pause", Val::Flag(b)) => self.set_paused(b),
            ("mute", Val::Flag(b)) => self.set_muted(b),
            ("volume", Val::Double(v)) => {
                self.as_mut().set_volume(v);
                // Dragging the slider sends many changes: save once it settles (and on stop).
                let n = {
                    let mut r = self.as_mut().rust_mut();
                    r.volume_changes += 1;
                    r.volume_changes
                };
                let thread = self.qt_thread();
                crate::RT.spawn(async move {
                    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
                    let _ = thread.queue(move |p| {
                        if p.rust().volume_changes == n {
                            p.save_volume();
                        }
                    });
                });
            }
            ("speed", Val::Double(v)) => self.set_speed(v),
            ("chapter", Val::Int(c)) => self.set_chapter(c as i32),
            ("chapter", Val::None) => self.set_chapter(-1),
            ("track-list", Val::Str(s)) => self.set_tracks(QString::from(&s)),
            ("chapter-list", Val::Str(s)) => self.set_chapters(QString::from(&s)),
            ("eof-reached", Val::Flag(true)) if self.rust().file_ready => {
                // Save "finished" before auto-advance changes the current entry.
                let (target, d) = (self.target().clone(), *self.duration());
                self.as_mut().progress(&target, d, d);
                self.as_mut().forget_if_finished(true);
                self.advance();
            }
            _ => {}
        }
    }

    fn refresh_tags(self: Pin<&mut Self>) {
        const NAMES: &[&str] = &["metadata/by-key/title", "media-title", "metadata/by-key/artist", "metadata/by-key/album"];
        self.read_later(NAMES, |mut p, v| {
            let title = if v[0].is_empty() { &v[1] } else { &v[0] };
            p.as_mut().set_tag_title(QString::from(title));
            p.as_mut().set_tag_artist(QString::from(&v[2]));
            p.set_tag_album(QString::from(&v[3]));
        });
    }

    fn refresh_info(self: Pin<&mut Self>) {
        const NAMES: &[&str] =
            &["video-params/h", "video-codec", "video-params/colormatrix", "video-params/gamma", "audio-params/hr-channels"];
        self.read_later(NAMES, |p, v| {
            let mut parts = Vec::new();
            if let Ok(h) = v[0].parse::<i64>() {
                parts.push(if h >= 2000 { "4K".to_owned() } else { format!("{h}p") });
            }
            if let Some(c) = v[1].split(' ').next().filter(|c| !c.is_empty()) {
                parts.push(c.to_uppercase());
            }
            if v[2] == "bt.2020-ncl" || v[3] == "pq" {
                parts.push("HDR".to_owned());
            }
            if !v[4].is_empty() {
                parts.push(v[4].clone());
            }
            p.set_media_info(QString::from(&parts.join(" · ")));
        });
    }

    fn load(mut self: Pin<&mut Self>, target: String, start: f64) {
        if !self.rust().video_ready {
            self.as_mut().rust_mut().pending = Some((target, start));
            return;
        }
        self.set_str("pause", "no"); // keep-open leaves mpv paused at the end of the previous file
        {
            let mut r = self.as_mut().rust_mut();
            r.file_ready = false;
            r.loading = true;
            r.last_saved = start;
            r.last_error.clear();
        }
        self.as_mut().set_failure(QString::default());
        self.as_mut().set_duration(0.0);
        self.as_mut().set_position(start);
        // The `start` option instead of loadfile's per-file options: their index argument needs mpv 0.38+.
        // It is reset on FILE_LOADED so later files do not inherit it.
        self.set_str("start", &if start > 5.0 { start.to_string() } else { "0".into() });
        self.cmd(&["loadfile", &target, "replace"]);
        let key = kinora_core::intros::key(&target);
        let intro = key.as_deref().and_then(|k| self.as_mut().intros().get(k));
        {
            let mut r = self.as_mut().rust_mut();
            r.intro_key = key;
            r.seek_from = None;
            r.seek_landed = false;
        }
        self.as_mut().set_intro_start(intro.map_or(0.0, |i| i.0));
        self.as_mut().set_intro_end(intro.map_or(0.0, |i| i.1));
    }

    /// Plays entry `index` of `entries` from `start` seconds (AppModel.play / playStream).
    pub fn play_entries(mut self: Pin<&mut Self>, entries: Vec<Entry>, index: usize, start: f64) {
        let Some(e) = entries.get(index).cloned() else { return };
        self.as_mut().set_queue(QString::from(&serde_json::to_string(&entries).unwrap_or_default()));
        self.as_mut().rust_mut().entries = entries;
        self.as_mut().set_queue_index(index as i32);
        self.as_mut().set_name(QString::from(&e.name));
        self.as_mut().set_target(QString::from(&e.target));
        self.as_mut().set_live(e.live);
        self.as_mut().set_resume_offer(if start > 5.0 { start } else { 0.0 });
        self.as_mut().set_active(true);
        if let Some(t) = &self.rust().thumbs {
            t.use_target((!e.live).then(|| e.target.clone()));
        }
        self.as_mut().load(e.target, start);
        self.sync_system();
    }

    /// Opens targets as a new queue; used for the command line, drops, dialogs and the second instance.
    pub fn open_targets(self: Pin<&mut Self>, targets: Vec<String>) {
        let entries: Vec<Entry> = targets.into_iter().filter(|t| !t.is_empty()).map(entry_for).collect();
        self.play_entries(entries, 0, 0.0);
    }

    pub fn open_files(self: Pin<&mut Self>, targets: &QStringList) {
        let list: QList<QString> = targets.into();
        self.open_targets(list.iter().map(|t| normalize_target(&t.to_string())).collect());
    }

    pub fn play_queue(self: Pin<&mut Self>, entries: &QString, index: i32) {
        let Ok(entries) = serde_json::from_str::<Vec<Entry>>(&entries.to_string()) else { return };
        let i = index.max(0) as usize;
        let start = entries.get(i).map_or(0.0, |e| e.start);
        self.play_entries(entries, i, start);
    }

    /// Leaving the current entry: if it ended (or got past 92 %), Previous/Up Next starts it from the beginning.
    fn forget_if_finished(mut self: Pin<&mut Self>, ended: bool) {
        let (p, d) = (*self.position(), *self.duration());
        if ended || (d > 0.0 && p / d >= 0.92) {
            let mut r = self.as_mut().rust_mut();
            let i = r.queue_index as usize;
            if let Some(e) = r.entries.get_mut(i) {
                e.start = 0.0;
            }
        }
    }

    fn save_volume(&self) {
        let (v, s) = (*self.volume(), settings());
        if s.remember_volume && (s.last_volume - v).abs() > 0.01 {
            update_quiet(|s| s.last_volume = v);
        }
    }

    pub fn jump(mut self: Pin<&mut Self>, index: i32) {
        self.as_mut().forget_if_finished(false);
        let entries = self.rust().entries.clone();
        if let Some(e) = usize::try_from(index).ok().and_then(|i| entries.get(i)) {
            let start = e.start;
            self.play_entries(entries, index as usize, start);
        }
    }

    pub fn chapter_kind(&self, title: &QString) -> QString {
        QString::from(kinora_core::util::chapter_kind(&title.to_string()))
    }

    pub fn next(self: Pin<&mut Self>) {
        let i = *self.queue_index();
        self.jump(i + 1);
    }

    pub fn previous(self: Pin<&mut Self>) {
        let i = *self.queue_index();
        self.jump(i - 1);
    }

    /// When a file ends: next queue entry if wanted, else stop.
    fn advance(self: Pin<&mut Self>) {
        let more = (*self.queue_index() as usize) + 1 < self.rust().entries.len();
        if settings().autoplay_next && more && !*self.live() {
            self.next();
        } else {
            self.stop();
        }
    }

    /// Quit while playing. Every mpv command waits for mpv's core; while it stops playback the core
    /// waits for the video thread, which waits for Qt's render thread, which during quit waits for
    /// this (GUI) thread: a deadlock. So only save; the process ends right after (`main`).
    pub fn shutdown(mut self: Pin<&mut Self>) {
        self.save_volume();
        if self.rust().file_ready && *self.duration() > 0.0 {
            let (target, p, d) = (self.target().clone(), *self.position(), *self.duration());
            self.as_mut().progress(&target, p, d);
        }
    }

    pub fn stop(mut self: Pin<&mut Self>) {
        self.save_volume();
        if self.rust().file_ready && *self.duration() > 0.0 {
            let (target, p, d) = (self.target().clone(), *self.position(), *self.duration());
            self.as_mut().progress(&target, p, d);
        }
        self.cmd(&["stop"]);
        if let Some(t) = &self.rust().thumbs {
            t.use_target(None);
        }
        {
            let mut r = self.as_mut().rust_mut();
            r.entries.clear();
            r.pending = None;
            r.file_ready = false;
        }
        self.as_mut().set_queue(QString::from("[]"));
        self.as_mut().set_queue_index(0);
        self.as_mut().set_resume_offer(0.0);
        self.as_mut().set_name(QString::default());
        self.as_mut().set_target(QString::default());
        self.as_mut().set_live(false);
        self.as_mut().set_active(false);
        self.as_mut().sync_system();
        self.stopped();
    }

    pub fn video_ready(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().video_ready = true;
        if let Some((t, s)) = self.as_mut().rust_mut().pending.take() {
            self.load(t, s);
        }
    }

    pub fn toggle_pause(self: Pin<&mut Self>) {
        self.cmd(&["cycle", "pause"]);
    }

    pub fn seek(self: Pin<&mut Self>, seconds: f64) {
        self.cmd(&["seek", &seconds.to_string(), "absolute"]);
    }

    pub fn seek_by(self: Pin<&mut Self>, seconds: f64) {
        // keyframe seeks overshoot short skips by seconds
        self.cmd(&["seek", &seconds.to_string(), "relative+exact"]);
    }

    pub fn set(self: Pin<&mut Self>, name: &QString, value: &QString) {
        self.set_str(&name.to_string(), &value.to_string());
    }

    pub fn get(&self, name: &QString) -> QString {
        QString::from(&self.string(&name.to_string()))
    }

    pub fn command(&self, args: &QStringList) -> bool {
        let list: QList<QString> = args.into();
        let args: Vec<String> = list.iter().map(|s| s.to_string()).collect();
        self.cmd(&args.iter().map(String::as_str).collect::<Vec<_>>())
    }

    pub fn add_subtitle(&self, file: &QString) {
        self.cmd(&["sub-add", &normalize_target(&file.to_string()), "select"]);
    }

    pub fn set_audio_fx(mut self: Pin<&mut Self>, eq_preset: &QString, normalize: bool) {
        self.as_mut().set_eq_preset(eq_preset.clone());
        self.as_mut().set_normalize(normalize);
        let eq = eq_preset.to_string();
        update(|s| {
            s.eq_preset = eq;
            s.normalize_audio = normalize;
        });
        self.apply_prefs();
    }

    pub fn screenshot(&self, name: &QString, stamp: &QString) -> QString {
        let dir = dirs::picture_dir()
            .or_else(|| dirs::home_dir().map(|h| h.join("Pictures")))
            .unwrap_or_default()
            .join("Kinora");
        let _ = std::fs::create_dir_all(&dir);
        // Every character Windows forbids is replaced; long titles are cut so the path stays valid.
        let safe: String = kinora_core::util::safe_file_name(&name.to_string(), "Kinora").chars().take(120).collect();
        let safe = safe.trim_end();
        let time = format_time(*self.position()).replace(':', ".");
        let file = dir.join(format!("{safe} {time} {stamp}.{}", settings().screenshot_format));
        let path = file.to_string_lossy().into_owned();
        if self.cmd(&["screenshot-to-file", &path, "video"]) { QString::from(&path) } else { QString::default() }
    }

    pub fn show_in_folder(&self) {
        let t = self.target().to_string();
        if std::path::Path::new(&t).exists() {
            let _ = opener::reveal(&t);
        }
    }

    pub fn request_thumb(&self, seconds: f64) {
        if let Some(t) = &self.rust().thumbs {
            t.request(seconds);
        }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn names_and_times() {
        assert_eq!(super::format_time(3725.0), "1:02:05");
        assert_eq!(super::format_time(65.4), "1:05");
        assert_eq!(super::entry_for("/m/The Film.mkv".into()).name, "The Film");
        assert_eq!(super::entry_for("https://example.com/live/x.m3u8".into()).name, "example.com");
    }
}
