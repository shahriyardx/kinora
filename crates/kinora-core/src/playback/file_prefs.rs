//! Choices the user made while watching a file (audio and subtitle track, delays, speed), applied
//! again the next time it plays. Stored as `file-prefs.json` in the data folder:
//! { "<path>": { "<mpv property>": "<value>" } }.

use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;

/// The mpv properties remembered per file.
pub const PROPS: [&str; 5] = ["aid", "sid", "sub-delay", "audio-delay", "speed"];

// shortcut: entries are never pruned (a few dozen bytes per file); add pruning if the file grows large.
pub struct FilePrefs {
    map: HashMap<String, BTreeMap<String, String>>,
    file: PathBuf,
}

impl FilePrefs {
    pub fn load(file: PathBuf) -> Self {
        FilePrefs { map: crate::load_json(&file), file }
    }

    pub fn get(&self, target: &str) -> Option<&BTreeMap<String, String>> {
        self.map.get(target)
    }

    /// Saves `prop` = `value` for `target`; writes the file only when something changed.
    pub fn set(&mut self, target: &str, prop: &str, value: &str) {
        let props = self.map.entry(target.to_string()).or_default();
        if props.get(prop).map(String::as_str) == Some(value) {
            return;
        }
        props.insert(prop.to_string(), value.to_string());
        crate::log_err(crate::save_json(&self.file, &self.map));
    }
}

/// The saved properties that still fit the file. A track id must still exist in mpv's `track-list`
/// JSON (the file may have been replaced); "no" (track off) always fits.
pub fn applicable<'a>(saved: &'a BTreeMap<String, String>, track_list: &str) -> Vec<(&'a str, &'a str)> {
    let tracks: Vec<serde_json::Value> = serde_json::from_str(track_list).unwrap_or_default();
    let has = |kind: &str, id: &str| {
        tracks.iter().any(|t| t["type"] == kind && t["id"].as_i64().map(|i| i.to_string()).as_deref() == Some(id))
    };
    saved
        .iter()
        .filter(|(k, v)| match k.as_str() {
            "aid" => v.as_str() == "no" || has("audio", v),
            "sid" => v.as_str() == "no" || has("sub", v),
            k => PROPS.contains(&k),
        })
        .map(|(k, v)| (k.as_str(), v.as_str()))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saves_and_filters_by_tracks() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("file-prefs.json");
        let mut p = FilePrefs::load(file.clone());
        p.set("/a.mkv", "aid", "2");
        p.set("/a.mkv", "sid", "5");
        p.set("/a.mkv", "sub-delay", "0.5");
        let p = FilePrefs::load(file);
        let saved = p.get("/a.mkv").unwrap();
        assert_eq!(saved.len(), 3);
        assert!(p.get("/b.mkv").is_none());

        let tracks = r#"[{"type":"audio","id":1},{"type":"audio","id":2},{"type":"sub","id":1}]"#;
        assert_eq!(applicable(saved, tracks), [("aid", "2"), ("sub-delay", "0.5")]); // sub 5 is gone
        let mut off = BTreeMap::new();
        off.insert("sid".to_string(), "no".to_string());
        off.insert("vf".to_string(), "x".to_string()); // not a remembered property
        assert_eq!(applicable(&off, "[]"), [("sid", "no")]);
    }
}
