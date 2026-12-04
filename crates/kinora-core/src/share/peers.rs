//! Devices allowed to watch this library, and devices this one may watch (`peers.json`).
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Peer {
    pub id: String,
    pub name: String,
    pub fingerprint: String,
    pub added: DateTime<Utc>,
}

pub struct Peers {
    list: Vec<Peer>,
    file: PathBuf,
}

impl Peers {
    pub fn load(file: PathBuf) -> Self {
        Peers {
            list: crate::load_json(&file),
            file,
        }
    }
    pub fn all(&self) -> &[Peer] {
        &self.list
    }
    pub fn get(&self, id: &str) -> Option<&Peer> {
        self.list.iter().find(|p| p.id == id)
    }
    pub fn by_fingerprint(&self, fp: &str) -> Option<&Peer> {
        self.list.iter().find(|p| p.fingerprint == fp)
    }
    /// Adds `p`, replacing a peer with the same id; saves.
    pub fn add(&mut self, p: Peer) {
        self.list.retain(|q| q.id != p.id);
        self.list.push(p);
        crate::log_err(crate::save_json(&self.file, &self.list));
    }
    pub fn remove(&mut self, id: &str) -> Option<Peer> {
        let i = self.list.iter().position(|p| p.id == id)?;
        let p = self.list.remove(i);
        crate::log_err(crate::save_json(&self.file, &self.list));
        Some(p)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn add_replace_remove_and_persist() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("peers.json");
        let mut p = Peers::load(file.clone());
        let peer = |name: &str| Peer {
            id: "abc".into(),
            name: name.into(),
            fingerprint: "f1".into(),
            added: chrono::Utc::now(),
        };
        p.add(peer("Old name"));
        p.add(peer("PC"));
        assert_eq!(Peers::load(file.clone()).all().len(), 1);
        assert_eq!(
            Peers::load(file.clone()).by_fingerprint("f1").unwrap().name,
            "PC"
        );
        assert!(p.remove("abc").is_some());
        assert!(Peers::load(file).all().is_empty());
    }
}
