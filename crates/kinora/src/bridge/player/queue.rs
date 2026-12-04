//! What is playing and what is next: loading files, the queue, stop.

use super::*;

impl qobject::Player {
    pub(super) fn load(mut self: Pin<&mut Self>, target: String, start: f64) {
        if !self.rust().video_ready {
            // The video surface is still being made (first play after launch): spin meanwhile.
            self.as_mut().set_waiting(true);
            self.as_mut().rust_mut().pending = Some((target, start));
            return;
        }
        // A paired device's file plays through the local relay, which starts on first use.
        let Some(url) = share::mpv_target(&target) else {
            self.as_mut().set_waiting(true);
            let thread = self.qt_thread();
            crate::RT.spawn(async move {
                let ok = share::start_relay().await;
                let _ = thread.queue(move |mut p| {
                    if p.target().to_string() != target {
                        return; // something else was opened meanwhile
                    }
                    if ok {
                        p.load(target, start);
                    } else {
                        let name = p.name().to_string();
                        p.as_mut().set_failure(QString::from(&format!("Could not play “{name}”: the connection to the other device could not start.")));
                        p.stop();
                    }
                });
            });
            return;
        };
        self.set_str("pause", "no"); // keep-open leaves mpv paused at the end of the previous file
        {
            let mut r = self.as_mut().rust_mut();
            r.file_ready = false;
            r.loading = true;
            r.last_saved = start;
            r.last_error.clear();
        }
        self.as_mut().set_failure(QString::default());
        self.as_mut().set_waiting(true);
        self.as_mut().set_duration(0.0);
        self.as_mut().set_position(start);
        // The `start` option instead of loadfile's per-file options: their index argument needs mpv 0.38+.
        // It is reset on FILE_LOADED so later files do not inherit it.
        self.set_str("start", &if start > 5.0 { start.to_string() } else { "0".into() });
        self.cmd(&["loadfile", &url, "replace"]);
        let key = kinora_core::playback::intros::key(&target);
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
            // No scrub previews for a paired device's file: they would read it a second time over the network.
            t.use_target((!e.live && !is_remote(&e.target)).then(|| e.target.clone()));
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
    pub(super) fn forget_if_finished(mut self: Pin<&mut Self>, ended: bool) {
        let (p, d) = (*self.position(), *self.duration());
        if ended || (d > 0.0 && p / d >= 0.92) {
            let mut r = self.as_mut().rust_mut();
            let i = r.queue_index as usize;
            if let Some(e) = r.entries.get_mut(i) {
                e.start = 0.0;
            }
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

    pub fn next(self: Pin<&mut Self>) {
        let i = *self.queue_index();
        self.jump(i + 1);
    }

    pub fn previous(self: Pin<&mut Self>) {
        let i = *self.queue_index();
        self.jump(i - 1);
    }

    /// When a file ends: next queue entry if wanted, else stop.
    pub(super) fn advance(self: Pin<&mut Self>) {
        let more = (*self.queue_index() as usize) + 1 < self.rust().entries.len();
        if settings().autoplay_next && more && !*self.live() {
            self.next();
        } else {
            self.stop();
        }
    }

    /// A paired device's file stopped because the device went away: keep the place (saved by `stop`)
    /// and offer to try again from there.
    pub(super) fn lost(mut self: Pin<&mut Self>) {
        let target = self.target().to_string();
        let Some((peer, _)) = merge::parse_remote(&target) else { return self.stop() };
        let device = share::device_name_of(peer);
        let position = *self.position();
        let index = *self.queue_index();
        let mut entries = self.rust().entries.clone();
        if let Some(e) = entries.get_mut(index as usize) {
            e.start = position;
        }
        let queue = serde_json::to_string(&entries).unwrap_or_default();
        self.as_mut().stop();
        self.unreachable(&QString::from(&device), position, &QString::from(&queue), index);
    }

    pub fn stop(mut self: Pin<&mut Self>) {
        self.save_volume();
        if self.rust().file_ready && *self.duration() > 0.0 {
            let (target, p, d) = (self.target().clone(), *self.position(), *self.duration());
            self.as_mut().progress(&target, p, d);
        }
        self.cmd(&["stop"]);
        self.as_mut().set_waiting(false);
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
}
