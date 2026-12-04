//! Per-file choices: the audio and subtitle track, delays and speed the user picked come back next time.

use super::*;
use kinora_core::playback::file_prefs::{FilePrefs, applicable};

impl qobject::Player {
    fn file_prefs(self: Pin<&mut Self>) -> &mut FilePrefs {
        self.rust_mut()
            .get_mut()
            .file_prefs
            .get_or_insert_with(|| FilePrefs::load(kinora_core::paths::data_dir().join("file-prefs.json")))
    }

    /// The user set a remembered property (`Player.set`). Only while a file plays: not for streams.
    pub(super) fn remember(mut self: Pin<&mut Self>, prop: &str, value: &str) {
        if !self.rust().file_ready || self.rust().loading || *self.live() {
            return;
        }
        let target = self.target().to_string();
        self.as_mut().file_prefs().set(&target, prop, value);
    }

    /// On FILE_LOADED: applies what was saved for this file, once its tracks are known.
    pub(super) fn restore_file_prefs(mut self: Pin<&mut Self>) {
        let target = self.target().to_string();
        if *self.live() || self.as_mut().file_prefs().get(&target).is_none() {
            return;
        }
        self.read_later(&["track-list"], move |mut p, v| {
            if p.target().to_string() != target {
                return; // another file started meanwhile
            }
            let Some(saved) = p.as_mut().file_prefs().get(&target).cloned() else { return };
            for (k, val) in applicable(&saved, &v[0]) {
                p.set_str(k, val);
            }
        });
    }
}
