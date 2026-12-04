//! The library as other devices see it: shared categories only, items by opaque ID, no paths.
use crate::library::models::{Kind, Title};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use uuid::Uuid;

/// Which categories other devices may see and play.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Shared {
    pub movies: bool,
    pub series: bool,
    pub videos: bool,
}

impl Shared {
    pub const ALL: Shared = Shared {
        movies: true,
        series: true,
        videos: true,
    };
    pub fn includes(self, k: Kind) -> bool {
        match k {
            Kind::Movie => self.movies,
            Kind::Series => self.series,
            Kind::Video => self.videos,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WireItem {
    pub id: String,
    pub season: Option<i32>,
    pub episode: Option<i32>,
    pub name: Option<String>,
    pub overview: Option<String>,
    pub still_file: Option<String>,
    pub position: f64,
    pub duration: f64,
    pub last_played: Option<DateTime<Utc>>,
    pub watched: bool,
    /// File names of the subtitles next to the video (served by index).
    pub subs: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WireTitle {
    pub id: Uuid,
    pub kind: Kind,
    pub name: String,
    pub year: Option<i32>,
    #[serde(rename = "tmdbID")]
    pub tmdb_id: Option<i64>,
    pub overview: String,
    pub rating: Option<f64>,
    pub genres: Vec<String>,
    pub cast: Vec<String>,
    pub poster_file: Option<String>,
    pub backdrop_file: Option<String>,
    pub items: Vec<WireItem>,
    pub added: Option<DateTime<Utc>>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WireLibrary {
    /// Changes whenever the titles change (`GET /v1/library?since=<version>`).
    pub version: u64,
    pub titles: Vec<WireTitle>,
}

/// 16 hex characters of SHA-256 of the full path.
pub fn item_id(path: &str) -> String {
    Sha256::digest(path.as_bytes())
        .iter()
        .take(8)
        .map(|b| format!("{b:02x}"))
        .collect()
}

pub fn library(titles: &[Title], shared: Shared) -> WireLibrary {
    let titles: Vec<WireTitle> = titles
        .iter()
        .filter(|t| shared.includes(t.kind))
        .map(|t| WireTitle {
            id: t.id,
            kind: t.kind,
            name: t.name.clone(),
            year: t.year,
            tmdb_id: t.tmdb_id,
            overview: t.overview.clone(),
            rating: t.rating,
            genres: t.genres.clone(),
            cast: t.cast.clone(),
            poster_file: t.poster_file.clone(),
            backdrop_file: t.backdrop_file.clone(),
            added: t.added,
            items: t
                .items
                .iter()
                .map(|i| WireItem {
                    id: item_id(&i.path),
                    season: i.season,
                    episode: i.episode,
                    name: i.name.clone(),
                    overview: i.overview.clone(),
                    still_file: i.still_file.clone(),
                    position: i.position,
                    duration: i.duration,
                    last_played: i.last_played,
                    watched: i.watched,
                    subs: subtitles_next_to(Path::new(&i.path))
                        .iter()
                        .filter_map(|s| s.file_name()?.to_str().map(String::from))
                        .collect(),
                })
                .collect(),
        })
        .collect();
    let hash = Sha256::digest(serde_json::to_vec(&titles).unwrap_or_default());
    let version = u64::from_be_bytes(hash[..8].try_into().expect("8 bytes"));
    WireLibrary { version, titles }
}

/// The video file of a shared item; None for unknown IDs and unshared categories.
pub fn file_for(titles: &[Title], shared: Shared, item_id: &str) -> Option<PathBuf> {
    titles
        .iter()
        .filter(|t| shared.includes(t.kind))
        .flat_map(|t| &t.items)
        .find(|i| self::item_id(&i.path) == item_id)
        .map(|i| PathBuf::from(&i.path))
}

/// Subtitle `n` (in `subtitles_next_to` order) of a shared item.
pub fn subtitle_for(titles: &[Title], shared: Shared, item_id: &str, n: usize) -> Option<PathBuf> {
    subtitles_next_to(&file_for(titles, shared, item_id)?)
        .into_iter()
        .nth(n)
}

/// True only for image names the exported library itself refers to.
pub fn image_allowed(lib: &WireLibrary, name: &str) -> bool {
    let is = |f: &Option<String>| f.as_deref() == Some(name);
    lib.titles.iter().any(|t| {
        is(&t.poster_file) || is(&t.backdrop_file) || t.items.iter().any(|i| is(&i.still_file))
    })
}

/// Siblings whose name starts with the video's stem and ends in srt/ass/ssa/vtt/sub, sorted.
pub fn subtitles_next_to(video: &Path) -> Vec<PathBuf> {
    let (Some(dir), Some(stem)) = (video.parent(), video.file_stem().and_then(|s| s.to_str()))
    else {
        return vec![];
    };
    let Ok(entries) = std::fs::read_dir(dir) else {
        return vec![];
    };
    let mut subs: Vec<PathBuf> = entries
        .filter_map(|e| Some(e.ok()?.path()))
        .filter(|p| {
            let name = p.file_name().and_then(|n| n.to_str()).unwrap_or_default();
            let ext = p.extension().and_then(|e| e.to_str()).unwrap_or_default();
            name.starts_with(stem)
                && ["srt", "ass", "ssa", "vtt", "sub"]
                    .iter()
                    .any(|s| ext.eq_ignore_ascii_case(s))
        })
        .collect();
    subs.sort();
    subs
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::models::{Item, Kind, Title};
    fn item(path: &str) -> Item {
        Item {
            path: path.into(),
            ..Default::default()
        }
    }
    fn lib() -> Vec<Title> {
        vec![
            Title::new(
                Kind::Movie,
                "Film".into(),
                Some(2020),
                vec![item("/home/me/Films/Film.mkv")],
            ),
            Title::new(
                Kind::Video,
                "Clip".into(),
                None,
                vec![item("/home/me/Clips/clip.mp4")],
            ),
        ]
    }
    #[test]
    fn exported_json_has_ids_but_no_paths() {
        let l = library(&lib(), Shared::ALL);
        let json = serde_json::to_string(&l).unwrap();
        assert!(!json.contains("/home/me"), "{json}");
        assert_eq!(l.titles[0].items[0].id, item_id("/home/me/Films/Film.mkv"));
    }
    #[test]
    fn unshared_categories_are_hidden_and_not_served() {
        let shared = Shared {
            movies: true,
            series: true,
            videos: false,
        };
        let l = library(&lib(), shared);
        assert_eq!(l.titles.len(), 1);
        let clip = item_id("/home/me/Clips/clip.mp4");
        assert_eq!(file_for(&lib(), shared, &clip), None);
        assert_eq!(file_for(&lib(), shared, "0123456789abcdef"), None);
        assert_eq!(
            file_for(&lib(), Shared::ALL, &clip),
            Some("/home/me/Clips/clip.mp4".into())
        );
    }
    #[test]
    fn version_changes_with_content() {
        // One base library: `Title::new` gives each call new UUIDs, which are part of the content.
        let base = lib();
        let a = library(&base, Shared::ALL);
        let mut t = base.clone();
        t[0].items[0].position = 99.0;
        assert_eq!(a.version, library(&base, Shared::ALL).version);
        assert_ne!(a.version, library(&t, Shared::ALL).version);
    }
    #[test]
    fn images_only_from_the_library() {
        let mut t = lib();
        t[0].poster_file = Some("w500_abc.jpg".into());
        let l = library(&t, Shared::ALL);
        assert!(image_allowed(&l, "w500_abc.jpg"));
        assert!(!image_allowed(&l, "../../etc/passwd"));
        assert!(!image_allowed(&l, "other.jpg"));
    }
    #[test]
    fn subtitles_next_to_the_video() {
        let dir = tempfile::tempdir().unwrap();
        for f in [
            "Film.mkv",
            "Film.en.srt",
            "Film.ASS",
            "Other.srt",
            "Film.txt",
        ] {
            std::fs::write(dir.path().join(f), b"").unwrap();
        }
        let video = dir.path().join("Film.mkv");
        let subs = subtitles_next_to(&video);
        assert_eq!(
            subs,
            vec![dir.path().join("Film.ASS"), dir.path().join("Film.en.srt")]
        );
        let t = vec![Title::new(
            Kind::Movie,
            "Film".into(),
            None,
            vec![item(video.to_str().unwrap())],
        )];
        let id = item_id(video.to_str().unwrap());
        assert_eq!(
            library(&t, Shared::ALL).titles[0].items[0].subs,
            vec!["Film.ASS", "Film.en.srt"]
        );
        assert_eq!(
            subtitle_for(&t, Shared::ALL, &id, 1),
            Some(dir.path().join("Film.en.srt"))
        );
        assert_eq!(subtitle_for(&t, Shared::ALL, &id, 2), None);
    }
}
