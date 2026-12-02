//! Magnet links and .torrent files (port of Torrents.swift on top of kinora_core::streams::torrent): runs the
//! `kinora-torrent` helper and plays its files from the local address it serves them on.
use super::player::{self, Entry};
use super::settings::settings;
use core::pin::Pin;
use cxx_qt::{CxxQtThread, CxxQtType, Threading};
use cxx_qt_lib::QString;
use kinora_core::streams::torrent::{self, Event, State, Torrent};
use std::sync::OnceLock;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// A torrent is running (connecting or streaming).
        #[qproperty(bool, active)]
        /// Its files are playing (the helper is serving them).
        #[qproperty(bool, playing)]
        /// "name · status" while connecting.
        #[qproperty(QString, status)]
        /// "rate · N peers · %" while playing.
        #[qproperty(QString, badge)]
        type Torrents = super::TorrentsRust;

        /// A torrent error, shown as an alert.
        #[qsignal]
        fn failed(self: Pin<&mut Torrents>, message: &QString);

        /// Starts a magnet link or .torrent file, stopping the previous torrent.
        #[qinvokable]
        fn start(self: Pin<&mut Torrents>, source: &QString);
        /// Cancel, and on quit: stops the helper and deletes the download unless "keep" is on.
        #[qinvokable]
        fn stop(self: Pin<&mut Torrents>);
        /// The player stopped: stop the torrent it was streaming (one still connecting keeps going).
        #[qinvokable]
        #[cxx_name = "playerStopped"]
        fn player_stopped(self: Pin<&mut Torrents>);
    }

    impl cxx_qt::Threading for Torrents {}
    impl cxx_qt::Initialize for Torrents {}
}

#[derive(Default)]
pub struct TorrentsRust {
    active: bool,
    playing: bool,
    status: QString,
    badge: QString,

    torrent: Option<Torrent>,
    state: State,
    /// Events of stopped torrents that are still queued are ignored.
    run: u64,
}

static THREAD: OnceLock<CxxQtThread<qobject::Torrents>> = OnceLock::new();

/// Starts a torrent from any thread.
pub fn start_later(source: String) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |t| t.begin(&source));
    }
}

/// Shows a torrent error from any thread.
pub fn fail_later(message: String) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |t| t.failed(&QString::from(&message)));
    }
}

impl cxx_qt::Initialize for qobject::Torrents {
    fn initialize(self: Pin<&mut Self>) {
        let _ = THREAD.set(self.qt_thread());
    }
}

impl qobject::Torrents {
    pub fn start(self: Pin<&mut Self>, source: &QString) {
        self.begin(&source.to_string());
    }

    fn begin(mut self: Pin<&mut Self>, source: &str) {
        if *self.playing() {
            // Leave the old torrent's video before its server goes away, instead of reporting it as failed.
            if let Some(t) = player::THREAD.get() {
                let _ = t.queue(|p| p.stop());
            }
        }
        self.as_mut().stop();
        let (thread, run) = (self.qt_thread(), self.rust().run);
        let started = torrent::start(source, move |e| {
            let _ = thread.queue(move |t| t.event(run, e));
        });
        match started {
            Ok(t) => {
                let mut r = self.as_mut().rust_mut();
                r.torrent = Some(t);
                r.state = State::new();
                self.publish();
            }
            Err(e) => self.failed(&QString::from(&e.to_string())),
        }
    }

    fn event(mut self: Pin<&mut Self>, run: u64, e: Event) {
        if run != self.rust().run {
            return;
        }
        if let Event::Error(m) = e {
            self.as_mut().stop();
            return self.failed(&QString::from(&m));
        }
        if let Some(files) = self.as_mut().rust_mut().state.handle(&e) {
            let entries: Vec<Entry> =
                files.into_iter().map(|f| Entry { name: f.name, target: f.target, start: 0.0, live: false, library: false }).collect();
            if let Some(t) = player::THREAD.get() {
                let _ = t.queue(move |p| p.play_entries(entries, 0, 0.0));
            }
        }
        self.publish();
    }

    fn publish(mut self: Pin<&mut Self>) {
        let running = self.rust().torrent.is_some();
        let s = self.rust().state.clone();
        let status = if s.name.is_empty() { s.status.clone() } else { format!("{} · {}", s.name, s.status) };
        let badge = format!("{} · {} peers · {}%", torrent::speed(s.rate), s.peers, (s.progress() * 100.0) as i64);
        self.as_mut().set_active(running);
        self.as_mut().set_playing(running && s.playing);
        self.as_mut().set_status(QString::from(&status));
        self.set_badge(QString::from(&badge));
    }

    // ponytail: deletes the cache on the UI thread like the Mac app; move off it if huge downloads stall quitting.
    pub fn stop(mut self: Pin<&mut Self>) {
        let t = {
            let mut r = self.as_mut().rust_mut();
            r.run += 1;
            r.state = State::new();
            r.torrent.take()
        };
        if let Some(t) = t {
            t.stop(settings().keep_torrents);
        }
        self.publish();
    }

    pub fn player_stopped(self: Pin<&mut Self>) {
        if *self.playing() {
            self.stop();
        }
    }
}
