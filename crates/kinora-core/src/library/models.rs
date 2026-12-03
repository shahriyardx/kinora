use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Movie,
    Series,
    /// Anything that is not a film or an episode (recordings, downloads, phone clips): no lookup, a frame as picture.
    Video,
}

impl Kind {
    pub fn as_str(self) -> &'static str {
        match self {
            Kind::Movie => "movie",
            Kind::Series => "series",
            Kind::Video => "video",
        }
    }
}

/// What a watched folder holds: decides how its videos are filed.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FolderKind {
    /// Films and episodes by their file names (TMDB lookup); a file that looks like neither is a Video.
    #[default]
    Auto,
    /// Everything is a film or an episode.
    Media,
    /// Everything is a Video: no lookup, a frame from the file as its picture.
    Videos,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum MatchStatus {
    #[default]
    Pending,
    Matched,
    NotFound,
}

/// One playable file: a movie file, or one episode.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    pub path: String,
    pub season: Option<i32>,
    pub episode: Option<i32>,
    pub name: Option<String>,
    pub overview: Option<String>,
    pub still_file: Option<String>,
    #[serde(default)]
    pub position: f64,
    #[serde(default)]
    pub duration: f64,
    #[serde(default, deserialize_with = "optional_legacy_date")]
    pub last_played: Option<DateTime<Utc>>,
    #[serde(default)]
    pub watched: bool,
}

impl Item {
    pub fn fraction(&self) -> f64 {
        if self.duration > 0.0 {
            (self.position / self.duration).min(1.0)
        } else {
            0.0
        }
    }
    pub fn in_progress(&self) -> bool {
        self.position > 30.0 && self.fraction() < 0.92
    }
    /// "S1E2" (no zero padding, as on Mac).
    pub fn code(&self) -> Option<String> {
        Some(format!("S{}E{}", self.season?, self.episode?))
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Title {
    pub id: Uuid,
    pub kind: Kind,
    pub name: String,
    pub year: Option<i32>,
    #[serde(rename = "tmdbID")]
    pub tmdb_id: Option<i64>,
    #[serde(default)]
    pub status: MatchStatus,
    #[serde(default)]
    pub overview: String,
    pub rating: Option<f64>,
    #[serde(default)]
    pub genres: Vec<String>,
    #[serde(default)]
    pub cast: Vec<String>,
    pub poster_file: Option<String>,
    pub backdrop_file: Option<String>,
    pub items: Vec<Item>,
    /// Filed as a film by a guess from its name: a failed TMDB lookup moves it to Videos.
    #[serde(default)]
    pub auto: bool,
    #[serde(default)]
    pub added: Option<DateTime<Utc>>,
}

impl Title {
    pub fn new(kind: Kind, name: String, year: Option<i32>, items: Vec<Item>) -> Self {
        Title {
            id: Uuid::new_v4(),
            kind,
            name,
            year,
            tmdb_id: None,
            status: MatchStatus::Pending,
            overview: String::new(),
            rating: None,
            genres: vec![],
            cast: vec![],
            poster_file: None,
            backdrop_file: None,
            items,
            auto: false,
            added: Some(Utc::now()),
        }
    }

    pub fn last_played(&self) -> Option<DateTime<Utc>> {
        self.items.iter().filter_map(|i| i.last_played).max()
    }

    pub fn all_watched(&self) -> bool {
        !self.items.is_empty() && self.items.iter().all(|i| i.watched)
    }

    /// Item to play when the card is clicked: in-progress first (most recent), then first unwatched, then the first.
    pub fn resume_item(&self) -> Option<&Item> {
        self.items
            .iter()
            .filter(|i| i.in_progress())
            .max_by_key(|i| i.last_played.unwrap_or(DateTime::<Utc>::MIN_UTC))
            .or_else(|| self.items.iter().find(|i| !i.watched))
            .or(self.items.first())
    }
}

/// A movie or series saved from TMDB to watch later. Poster is stored on disk so the wishlist works offline.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WishItem {
    #[serde(rename = "tmdbID")]
    pub tmdb_id: i64,
    pub kind: Kind,
    pub name: String,
    pub year: Option<i32>,
    #[serde(default)]
    pub overview: String,
    pub rating: Option<f64>,
    pub poster_file: Option<String>,
    #[serde(deserialize_with = "legacy_date")]
    pub added: DateTime<Utc>,
}

impl WishItem {
    /// "movie-603".
    pub fn id(&self) -> String {
        format!("{}-{}", self.kind.as_str(), self.tmdb_id)
    }
}

/// One playable entry from an M3U playlist (an IPTV channel or a VOD file).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Channel {
    pub id: Uuid,
    pub name: String,
    pub url: String,
    pub logo: Option<String>,
    pub group: Option<String>,
    /// #EXTINF duration of -1 (or 0) means a live stream.
    #[serde(default = "yes")]
    pub live: bool,
}

fn yes() -> bool {
    true
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Playlist {
    pub id: Uuid,
    pub name: String,
    /// Where it came from, so it can be refreshed: an http(s) URL or a file path.
    pub source: String,
    #[serde(default)]
    pub channels: Vec<Channel>,
    #[serde(deserialize_with = "legacy_date")]
    pub updated: DateTime<Utc>,
    /// Channels played lately, newest first, by URL (ids change when the playlist is downloaded again).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub played: Vec<Played>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Played {
    pub url: String,
    pub at: DateTime<Utc>,
}

impl Playlist {
    /// Distinct group names, sorted.
    pub fn groups(&self) -> Vec<String> {
        let mut g: Vec<String> = self
            .channels
            .iter()
            .filter_map(|c| c.group.clone())
            .collect();
        g.sort();
        g.dedup();
        g
    }
}

// Swift JSONEncoder stores Date as seconds from 2001-01-01. Desktop writes RFC 3339.
#[derive(Deserialize)]
#[serde(untagged)]
enum StoredDate {
    Desktop(DateTime<Utc>),
    Swift(f64),
}

impl StoredDate {
    fn into_date<E: serde::de::Error>(self) -> Result<DateTime<Utc>, E> {
        match self {
            Self::Desktop(date) => Ok(date),
            Self::Swift(seconds) => {
                let unix = seconds + 978_307_200.0;
                let whole = unix.floor();
                DateTime::from_timestamp(whole as i64, ((unix - whole) * 1e9) as u32)
                    .ok_or_else(|| E::custom("Invalid Swift date"))
            }
        }
    }
}

fn legacy_date<'de, D: serde::Deserializer<'de>>(d: D) -> Result<DateTime<Utc>, D::Error> {
    StoredDate::deserialize(d)?.into_date()
}

fn optional_legacy_date<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<DateTime<Utc>>, D::Error> {
    Option::<StoredDate>::deserialize(d)?.map(StoredDate::into_date).transpose()
}

#[cfg(test)]
#[test]
fn reads_swift_watch_progress() {
    let item: Item = serde_json::from_str(r#"{"path":"/movie.mkv","position":55,"lastPlayed":1.5}"#).unwrap();
    assert_eq!(item.position, 55.0);
    assert_eq!(item.last_played.unwrap().timestamp_millis(), 978_307_201_500);
    let desktop: Item = serde_json::from_value(serde_json::to_value(&item).unwrap()).unwrap();
    assert_eq!(item, desktop);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn item_helpers() {
        let mut i = Item {
            position: 600.0,
            duration: 6000.0,
            season: Some(1),
            episode: Some(2),
            ..Default::default()
        };
        assert!(i.in_progress());
        assert_eq!(i.code().as_deref(), Some("S1E2"));
        i.position = 20.0;
        assert!(!i.in_progress());
        i.position = 5600.0;
        assert!(!i.in_progress());
        assert_eq!(Item::default().fraction(), 0.0);
    }

    #[test]
    fn title_round_trips_as_json() {
        let mut t = Title::new(
            Kind::Series,
            "X".into(),
            None,
            vec![Item {
                path: "/a".into(),
                ..Default::default()
            }],
        );
        t.items[0].last_played = Some(Utc::now());
        let s = serde_json::to_string(&t).unwrap();
        assert!(s.contains("\"kind\":\"series\"") && s.contains("\"status\":\"pending\""));
        assert_eq!(serde_json::from_str::<Title>(&s).unwrap(), t);
    }
}
