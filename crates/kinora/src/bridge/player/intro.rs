//! Learned intros: remembers where the user skipped an intro in a season.

use super::*;

impl qobject::Player {
    pub(super) fn intros(self: Pin<&mut Self>) -> &mut kinora_core::playback::intros::Intros {
        self.rust_mut()
            .get_mut()
            .intros
            .get_or_insert_with(|| kinora_core::playback::intros::Intros::load(kinora_core::paths::data_dir().join("intros.json")))
    }

    /// After a user seek lands at `t`: an early forward jump of an intro's length becomes this
    /// season's learned intro (Skip Intro in its other episodes).
    pub(super) fn learn_intro(mut self: Pin<&mut Self>, t: f64) {
        let Some(from) = self.as_mut().rust_mut().seek_from.take() else { return };
        self.as_mut().rust_mut().seek_landed = false;
        let (Some(key), Some(intro)) = (self.rust().intro_key.clone(), kinora_core::playback::intros::learned(from, t)) else { return };
        self.as_mut().intros().set(&key, intro);
        self.as_mut().set_intro_start(intro.0);
        self.set_intro_end(intro.1);
    }
}
