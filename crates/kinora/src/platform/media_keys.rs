//! Media keys and "Now Playing" (port of MediaSession.swift): MPRIS on Linux, System Media Transport Controls on Windows.
pub use souvlaki::{MediaControlEvent, MediaPosition, SeekDirection};
use souvlaki::{MediaControls, MediaMetadata, MediaPlayback, PlatformConfig};
use std::time::Duration;

/// What the system shows.
#[derive(Clone, Default, PartialEq)]
pub struct NowPlaying {
    pub active: bool,
    pub title: String,
    pub duration: f64,
    pub paused: bool,
    pub position: f64,
}

pub struct MediaKeys {
    controls: MediaControls,
    shown: NowPlaying,
}

impl MediaKeys {
    /// None when the system has no media controls (no D-Bus session, no window yet).
    pub fn new(on_event: impl Fn(MediaControlEvent) + Send + 'static) -> Option<Self> {
        #[cfg(windows)]
        let hwnd = match crate::bridge::native::ffi::kinora_window_id() {
            0 => return None,
            id => Some(id as *mut std::ffi::c_void),
        };
        #[cfg(not(windows))]
        let hwnd = None;
        // souvlaki's MPRIS thread panics without a session bus (e.g. a launch with an empty environment).
        #[cfg(target_os = "linux")]
        let _ = zbus::blocking::Connection::session().ok()?;
        let mut controls = MediaControls::new(PlatformConfig { display_name: "Kinora", dbus_name: "kinora", hwnd }).ok()?;
        controls.attach(on_event).ok()?;
        Some(Self { controls, shown: NowPlaying::default() })
    }

    /// Pushes `now` when something changed, or the position moved more than 5 s from the last push.
    pub fn update(&mut self, now: &NowPlaying) {
        let same = NowPlaying { position: self.shown.position, ..now.clone() } == self.shown;
        if same && (now.position - self.shown.position).abs() <= 5.0 {
            return;
        }
        if now.title != self.shown.title || now.duration != self.shown.duration || now.active != self.shown.active {
            let title = if now.title.is_empty() { "Kinora" } else { &now.title };
            let _ = self.controls.set_metadata(MediaMetadata {
                title: now.active.then_some(title),
                duration: (now.duration > 0.0).then(|| Duration::from_secs_f64(now.duration)),
                ..Default::default()
            });
        }
        let progress = Some(MediaPosition(Duration::from_secs_f64(now.position.max(0.0))));
        let _ = self.controls.set_playback(match (now.active, now.paused) {
            (false, _) => MediaPlayback::Stopped,
            (true, true) => MediaPlayback::Paused { progress },
            (true, false) => MediaPlayback::Playing { progress },
        });
        self.shown = now.clone();
    }
}
