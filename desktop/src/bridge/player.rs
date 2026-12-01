//! The mpv player exposed to QML.
use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use libmpv2::{events::Event, Format, Mpv};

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
        #[qproperty(u64, handle)]
        #[qproperty(f64, position)]
        #[qproperty(f64, duration)]
        #[qproperty(bool, paused)]
        #[qproperty(QString, title)]
        type Player = super::PlayerRust;

        #[qinvokable]
        fn open(self: Pin<&mut Player>, target: &QString);
        #[qinvokable]
        #[cxx_name = "togglePause"]
        fn toggle_pause(self: Pin<&mut Player>);
        #[qinvokable]
        fn seek(self: Pin<&mut Player>, seconds: f64);
        /// Called by the video item once mpv can draw. Loads anything opened before that.
        #[qinvokable]
        #[cxx_name = "videoReady"]
        fn video_ready(self: Pin<&mut Player>);
    }

    impl cxx_qt::Threading for Player {}
    impl cxx_qt::Initialize for Player {}
}

#[derive(Default)]
pub struct PlayerRust {
    handle: u64,
    position: f64,
    duration: f64,
    paused: bool,
    title: QString,
    mpv: Option<Mpv>,
    video_ready: bool,
    pending: Option<String>,
}

enum Update {
    Position(f64),
    Duration(f64),
    Paused(bool),
    Title(String),
}

impl cxx_qt::Initialize for qobject::Player {
    fn initialize(mut self: Pin<&mut Self>) {
        let mut mpv = Mpv::with_initializer(|init| {
            init.set_option("vo", "libmpv")?;
            init.set_option("hwdec", "auto-safe")?;
            init.set_option("keep-open", "yes")?;
            init.set_option("osc", "no")?;
            init.set_option("input-default-bindings", "yes")?;
            init.set_option("input-builtin-bindings", "no")?;
            init.set_option("input-vo-keyboard", "no")?;
            if std::env::args().any(|a| a == "--mute") {
                init.set_option("mute", "yes")?;
            }
            Ok(())
        })
        .expect("could not start mpv");
        mpv.observe_property("time-pos", Format::Double, 0).ok();
        mpv.observe_property("duration", Format::Double, 0).ok();
        mpv.observe_property("pause", Format::Flag, 0).ok();
        mpv.observe_property("media-title", Format::String, 0).ok();
        let thread = self.qt_thread();
        mpv.set_wakeup_callback(move || {
            let _ = thread.queue(|p: Pin<&mut qobject::Player>| p.drain_events());
        });
        let handle = mpv.ctx.as_ptr() as u64;
        self.as_mut().rust_mut().mpv = Some(mpv);
        self.set_handle(handle);
    }
}

impl qobject::Player {
    fn drain_events(mut self: Pin<&mut Self>) {
        let mut updates = Vec::new();
        if let Some(mpv) = self.rust().mpv.as_ref() {
            while let Some(ev) = mpv.wait_event(0.0) {
                if let Ok(Event::PropertyChange { name, change, .. }) = ev {
                    use libmpv2::events::PropertyData::*;
                    match (name, change) {
                        ("time-pos", Double(v)) => updates.push(Update::Position(v)),
                        ("duration", Double(v)) => updates.push(Update::Duration(v)),
                        ("pause", Flag(v)) => updates.push(Update::Paused(v)),
                        ("media-title", Str(v)) => updates.push(Update::Title(v.to_owned())),
                        _ => {}
                    }
                }
            }
        }
        for u in updates {
            match u {
                Update::Position(v) => self.as_mut().set_position(v),
                Update::Duration(v) => self.as_mut().set_duration(v),
                Update::Paused(v) => self.as_mut().set_paused(v),
                Update::Title(v) => self.as_mut().set_title(QString::from(&v)),
            }
        }
    }

    fn mpv(&self) -> Option<&Mpv> {
        self.rust().mpv.as_ref()
    }

    pub fn open(mut self: Pin<&mut Self>, target: &QString) {
        let target = target.to_string();
        if !self.rust().video_ready {
            self.as_mut().rust_mut().pending = Some(target);
            return;
        }
        if let Some(mpv) = self.mpv() {
            let _ = mpv.set_property("pause", false);
            let _ = mpv.command("loadfile", &[&target, "replace"]);
        }
    }

    pub fn video_ready(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().video_ready = true;
        if let Some(t) = self.as_mut().rust_mut().pending.take() {
            self.open(&QString::from(&t));
        }
    }

    pub fn toggle_pause(self: Pin<&mut Self>) {
        if let Some(mpv) = self.mpv() {
            let _ = mpv.command("cycle", &["pause"]);
        }
    }

    pub fn seek(self: Pin<&mut Self>, seconds: f64) {
        if let Some(mpv) = self.mpv() {
            let _ = mpv.command("seek", &[&seconds.to_string(), "absolute"]);
        }
    }
}
