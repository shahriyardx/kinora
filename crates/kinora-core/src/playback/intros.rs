//! Learned intros. Files rarely mark their intro, so when the user skips forward early in an
//! episode (0:45 → 2:15), the other episodes of that season offer "Skip Intro" over the same
//! stretch. Stored as `intros.json` in the data folder: { "<folder>|S<season>": [start, end] }.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

/// The season an episode file belongs to: its folder plus the season from its name. None for
/// files that are not episodes.
pub fn key(path: &str) -> Option<String> {
    let p = Path::new(path);
    let season = crate::metadata::parser::parse(p).season?;
    Some(format!("{}|S{season}", p.parent()?.to_string_lossy()))
}

/// A forward jump that looks like skipping an intro: it starts in the first 10 minutes and jumps
/// 20 seconds to 3 minutes.
pub fn learned(before: f64, after: f64) -> Option<(f64, f64)> {
    let jump = after - before;
    ((0.0..=600.0).contains(&before) && (20.0..=180.0).contains(&jump)).then_some((before, after))
}

pub struct Intros {
    map: HashMap<String, (f64, f64)>,
    file: PathBuf,
}

impl Intros {
    pub fn load(file: PathBuf) -> Self {
        Intros { map: crate::load_json(&file), file }
    }

    pub fn get(&self, key: &str) -> Option<(f64, f64)> {
        self.map.get(key).copied()
    }

    pub fn set(&mut self, key: &str, intro: (f64, f64)) {
        self.map.insert(key.to_string(), intro);
        crate::log_err(crate::save_json(&self.file, &self.map));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn learns_early_forward_jumps_per_season() {
        assert_eq!(learned(45.0, 135.0), Some((45.0, 135.0)));
        assert_eq!(learned(0.0, 90.0), Some((0.0, 90.0)));
        assert_eq!(learned(45.0, 55.0), None); // a small nudge
        assert_eq!(learned(45.0, 600.0), None); // a jump far ahead
        assert_eq!(learned(1500.0, 1590.0), None); // late in the episode
        assert_eq!(learned(135.0, 45.0), None); // backwards
        assert_eq!(key("/tv/Lupin/Lupin.S04E02.1080p.mkv").as_deref(), Some("/tv/Lupin|S4"));
        assert_eq!(key("/films/Inception.2010.mkv"), None);

        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("intros.json");
        let mut i = Intros::load(file.clone());
        i.set("/tv/Lupin|S4", (45.0, 135.0));
        assert_eq!(Intros::load(file).get("/tv/Lupin|S4"), Some((45.0, 135.0)));
    }
}
