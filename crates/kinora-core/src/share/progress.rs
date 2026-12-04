//! Watch progress sent to the device that has the file.
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::PathBuf;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressUpdate {
    pub item: String,
    pub position: f64,
    pub duration: f64,
    #[serde(default)]
    pub watched: Option<bool>,
    pub at: DateTime<Utc>,
}

/// Updates for other devices' items that could not be sent yet (`outbox.json`), per peer id.
pub struct Outbox {
    pending: BTreeMap<String, Vec<ProgressUpdate>>,
    file: PathBuf,
}

impl Outbox {
    pub fn load(file: PathBuf) -> Self {
        Outbox {
            pending: crate::load_json(&file),
            file,
        }
    }

    /// Queues `u` for `peer`, keeping only the newest update per item; saves.
    pub fn push(&mut self, peer: &str, u: ProgressUpdate) {
        let list = self.pending.entry(peer.to_string()).or_default();
        match list.iter_mut().find(|x| x.item == u.item) {
            Some(x) if x.at > u.at => return,
            Some(x) => *x = u,
            None => list.push(u),
        }
        self.save();
    }

    /// Everything queued for `peer` (queue it again with `push` if sending fails); saves.
    pub fn take(&mut self, peer: &str) -> Vec<ProgressUpdate> {
        let list = self.pending.remove(peer).unwrap_or_default();
        if !list.is_empty() {
            self.save();
        }
        list
    }

    fn save(&self) {
        crate::log_err(crate::save_json(&self.file, &self.pending));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Duration;

    fn u(item: &str, position: f64, at: DateTime<Utc>) -> ProgressUpdate {
        ProgressUpdate {
            item: item.into(),
            position,
            duration: 100.0,
            watched: None,
            at,
        }
    }

    #[test]
    fn outbox_keeps_the_newest_per_item_and_persists() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("outbox.json");
        let t = Utc::now();
        let mut o = Outbox::load(file.clone());
        o.push("pc", u("a", 1.0, t));
        o.push("pc", u("a", 2.0, t + Duration::seconds(5)));
        o.push("pc", u("a", 0.5, t - Duration::seconds(5))); // older: ignored
        o.push("pc", u("b", 3.0, t));
        o.push("nas", u("c", 4.0, t));
        let mut o = Outbox::load(file.clone());
        let mut got = o.take("pc");
        got.sort_by(|x, y| x.item.cmp(&y.item));
        assert_eq!(
            got,
            vec![u("a", 2.0, t + Duration::seconds(5)), u("b", 3.0, t)]
        );
        assert!(o.take("pc").is_empty());
        let mut o = Outbox::load(file);
        assert!(o.take("pc").is_empty());
        assert_eq!(o.take("nas").len(), 1);
    }
}
