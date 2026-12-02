//! Hooks into the operating system: media keys, Now Playing, keep-awake.

use super::*;

impl qobject::Player {
    /// Media keys, Now Playing and keep-awake follow playback (MediaSession.push, AppModel.updateAwake).
    pub(super) fn sync_system(mut self: Pin<&mut Self>) {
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

    pub(super) fn media_event(self: Pin<&mut Self>, e: MediaControlEvent) {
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
}
