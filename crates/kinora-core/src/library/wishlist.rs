//! Movies and series saved from TMDB to watch later, in `wishlist.json` (port of Wishlist.swift).
//!
//! Adding: `let poster = tmdb.download_image(r.poster_path.as_deref(), "w500").await;`
//! then `wishlist.add(WishItem::from_result(&r, kind, poster))` on the owning thread.

use crate::library::models::{Kind, WishItem};
use crate::services::tmdb::SearchResult;
use std::path::PathBuf;

impl WishItem {
    pub fn from_result(r: &SearchResult, kind: Kind, poster_file: Option<String>) -> Self {
        WishItem {
            tmdb_id: r.id,
            kind,
            name: r.display_name().to_string(),
            year: r.year(),
            overview: r.overview.clone().unwrap_or_default(),
            rating: r.vote_average.filter(|v| *v > 0.0),
            poster_file,
            added: chrono::Utc::now(),
        }
    }
}

pub struct Wishlist {
    items: Vec<WishItem>,
    file: PathBuf,
}

impl Wishlist {
    pub fn load(file: PathBuf) -> Self {
        Wishlist {
            items: crate::load_json(&file),
            file,
        }
    }

    pub fn items(&self) -> &[WishItem] {
        &self.items
    }

    pub fn contains(&self, tmdb_id: i64, kind: Kind) -> bool {
        self.items
            .iter()
            .any(|i| i.tmdb_id == tmdb_id && i.kind == kind)
    }

    /// Inserts at the top; an entry with the same kind and id is not added twice.
    pub fn add(&mut self, item: WishItem) {
        if self.contains(item.tmdb_id, item.kind) {
            return;
        }
        self.items.insert(0, item);
        self.save();
    }

    pub fn remove(&mut self, tmdb_id: i64, kind: Kind) {
        self.items
            .retain(|i| !(i.tmdb_id == tmdb_id && i.kind == kind));
        self.save();
    }

    fn save(&self) {
        crate::log_err(crate::save_json(&self.file, &self.items));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn add_remove_and_persist() {
        let dir = tempfile::tempdir().unwrap();
        let f = dir.path().join("wishlist.json");
        let mut w = Wishlist::load(f.clone());
        let r: SearchResult = serde_json::from_str(
            r#"{"id":7,"title":"Heat","release_date":"1995-12-15","overview":"Cops and robbers","vote_average":8.2}"#,
        )
        .unwrap();
        w.add(WishItem::from_result(&r, Kind::Movie, None));
        w.add(WishItem::from_result(&r, Kind::Movie, None)); // adding twice keeps one entry
        assert_eq!(w.items().len(), 1);
        assert!(w.contains(7, Kind::Movie));
        assert!(!w.contains(7, Kind::Series)); // same TMDB id, different kind
        assert_eq!(Wishlist::load(f.clone()).items()[0].year, Some(1995));
        w.add(WishItem::from_result(&r, Kind::Series, None));
        assert_eq!(w.items()[0].id(), "series-7"); // newest on top
        w.remove(7, Kind::Movie);
        w.remove(7, Kind::Series);
        assert!(w.items().is_empty());
    }
}
