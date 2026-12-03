//! TMDB client and the on-disk image cache (port of TMDB.swift).

use crate::library::models::Kind;
use crate::{Result, msg};
use serde::Deserialize;
use serde::de::DeserializeOwned;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Deserialize)]
pub struct SearchResult {
    pub id: i64,
    pub title: Option<String>,
    pub name: Option<String>,
    pub release_date: Option<String>,
    pub first_air_date: Option<String>,
    pub poster_path: Option<String>,
    pub overview: Option<String>,
    pub vote_average: Option<f64>,
}

impl SearchResult {
    pub fn display_name(&self) -> &str {
        self.title
            .as_deref()
            .or(self.name.as_deref())
            .unwrap_or("Untitled")
    }
    pub fn year(&self) -> Option<i32> {
        year_of(
            self.release_date
                .as_deref()
                .or(self.first_air_date.as_deref()),
        )
    }
}

pub(crate) fn year_of(date: Option<&str>) -> Option<i32> {
    date?.get(..4)?.parse().ok()
}

#[derive(Clone, Debug, Deserialize)]
pub struct Named {
    pub name: String,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Credits {
    #[serde(default)]
    pub cast: Vec<Person>,
    #[serde(default)]
    pub crew: Vec<Person>,
}

/// A cast or crew member (or a series' creator).
#[derive(Clone, Debug, Deserialize)]
pub struct Person {
    pub name: String,
    pub character: Option<String>,
    pub job: Option<String>,
    pub profile_path: Option<String>,
}

/// `watch/providers`: per country code ("US"), where a title streams.
#[derive(Clone, Debug, Deserialize)]
pub struct Providers {
    #[serde(default)]
    pub results: std::collections::HashMap<String, RegionProviders>,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct RegionProviders {
    pub link: Option<String>,
    #[serde(default)]
    pub flatrate: Vec<Provider>,
    #[serde(default)]
    pub free: Vec<Provider>,
    #[serde(default)]
    pub ads: Vec<Provider>,
    #[serde(default)]
    pub rent: Vec<Provider>,
    #[serde(default)]
    pub buy: Vec<Provider>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Provider {
    pub provider_name: String,
    pub logo_path: Option<String>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Videos {
    pub results: Vec<Video>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Video {
    pub key: String,
    pub site: String,
    #[serde(rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub official: bool,
}

impl Detail {
    /// The YouTube link of the trailer, preferring an official one.
    pub fn trailer(&self) -> Option<String> {
        let v = self.videos.as_ref()?;
        let ok = |v: &&Video| v.site == "YouTube" && v.kind == "Trailer" && v.key.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
        let t = v.results.iter().filter(ok).max_by_key(|v| v.official)?;
        Some(format!("https://www.youtube.com/watch?v={}", t.key))
    }
}

#[derive(Clone, Debug, Deserialize)]
pub struct Detail {
    pub id: i64,
    pub title: Option<String>,
    pub name: Option<String>,
    pub overview: Option<String>,
    pub poster_path: Option<String>,
    pub backdrop_path: Option<String>,
    pub vote_average: Option<f64>,
    pub release_date: Option<String>,
    pub first_air_date: Option<String>,
    pub genres: Option<Vec<Named>>,
    pub credits: Option<Credits>,
    pub videos: Option<Videos>,
    pub tagline: Option<String>,
    pub status: Option<String>,
    pub vote_count: Option<i64>,
    /// Minutes (films).
    pub runtime: Option<i64>,
    /// Minutes per episode (series).
    #[serde(default)]
    pub episode_run_time: Vec<i64>,
    pub number_of_seasons: Option<i64>,
    pub number_of_episodes: Option<i64>,
    #[serde(default)]
    pub created_by: Vec<Person>,
    pub recommendations: Option<Page>,
    #[serde(rename = "watch/providers")]
    pub providers: Option<Providers>,
    /// TV only.
    #[serde(default)]
    pub seasons: Vec<SeasonInfo>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct SeasonInfo {
    pub season_number: i32,
    #[serde(default)]
    pub name: String,
}

/// TMDB's season for the files' season `local`. Release names follow the streaming service
/// ("Lupin S04" is Netflix's "Part 4"), while TMDB may number those parts differently ("Part 4" is
/// its season 3). So a season *named* "Part 4", "Volume 4" or "Season 4" wins; otherwise the same
/// number, when TMDB has it.
pub fn season_for(local: i32, seasons: &[SeasonInfo]) -> Option<i32> {
    let named = seasons.iter().find(|s| {
        let mut words = s.name.split_whitespace();
        matches!((words.next(), words.next(), words.next()),
            (Some(w), Some(n), None) if ["part", "volume", "vol.", "season", "book", "chapter"]
                .contains(&w.to_lowercase().as_str()) && n.parse() == Ok(local))
    });
    named
        .or_else(|| seasons.iter().find(|s| s.season_number == local))
        .map(|s| s.season_number)
}

#[derive(Clone, Debug, Deserialize)]
pub struct Episode {
    pub episode_number: i32,
    pub name: Option<String>,
    pub overview: Option<String>,
    pub still_path: Option<String>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Season {
    pub episodes: Vec<Episode>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Page {
    pub results: Vec<SearchResult>,
}

/// Cheap to clone; share one per key/language.
#[derive(Clone)]
pub struct Tmdb {
    http: reqwest::Client,
    key: String,
    language: String,
    images_dir: PathBuf,
}

fn kind_path(kind: Kind) -> &'static str {
    match kind {
        // Videos are never looked up; "movie" only keeps the match exhaustive.
        Kind::Movie | Kind::Video => "movie",
        Kind::Series => "tv",
    }
}

impl Tmdb {
    /// `language` is the `tmdbLanguage` setting ("en-US"); images go to `images_dir` (`paths::images_dir()`).
    pub fn new(key: &str, language: &str, images_dir: PathBuf) -> Self {
        Tmdb {
            http: crate::http_client(),
            key: key.trim().to_string(),
            language: language.to_string(),
            images_dir,
        }
    }

    pub fn has_key(&self) -> bool {
        !self.key.is_empty()
    }

    async fn get<T: DeserializeOwned>(&self, path: &str, query: &[(&str, &str)]) -> Result<T> {
        let mut req = self
            .http
            .get(format!("https://api.themoviedb.org/3/{path}"))
            .query(query)
            .query(&[("language", self.language.as_str())]);
        // v4 read tokens are long JWTs, v3 keys are 32 hex chars.
        req = if self.key.chars().count() > 40 {
            req.bearer_auth(&self.key)
        } else {
            req.query(&[("api_key", self.key.as_str())])
        };
        let resp = req.send().await?;
        if resp.status().as_u16() == 401 {
            return Err(msg("TMDB rejected the API key. Check it in Settings."));
        }
        Ok(serde_json::from_slice(&resp.bytes().await?)?)
    }

    pub async fn search(
        &self,
        query: &str,
        kind: Kind,
        year: Option<i32>,
    ) -> Result<Vec<SearchResult>> {
        let y = year.map(|y| y.to_string());
        let mut q = vec![("query", query)];
        if let Some(y) = &y {
            q.push((
                if kind == Kind::Movie {
                    "year"
                } else {
                    "first_air_date_year"
                },
                y,
            ));
        }
        Ok(self
            .get::<Page>(&format!("search/{}", kind_path(kind)), &q)
            .await?
            .results)
    }

    /// Settings' "Check and save": whether TMDB accepts the key.
    pub async fn check(&self) -> Result<()> {
        let _: serde_json::Value = self.get("authentication", &[]).await?;
        Ok(())
    }

    pub async fn trending(&self, kind: Kind) -> Result<Vec<SearchResult>> {
        Ok(self
            .get::<Page>(&format!("trending/{}/week", kind_path(kind)), &[])
            .await?
            .results)
    }

    /// Details with `append_to_response=credits`.
    pub async fn detail(&self, id: i64, kind: Kind) -> Result<Detail> {
        self.get(&format!("{}/{id}", kind_path(kind)), &[("append_to_response", "credits")]).await
    }

    /// Everything a details page shows: credits, trailers, similar titles and where it streams.
    pub async fn full_detail(&self, id: i64, kind: Kind) -> Result<Detail> {
        self.get(
            &format!("{}/{id}", kind_path(kind)),
            &[("append_to_response", "credits,videos,recommendations,watch/providers")],
        )
        .await
    }

    /// The country for "where to watch": the region part of the language setting ("en-US" → "US").
    pub fn region(&self) -> &str {
        self.language.split('-').nth(1).filter(|r| r.len() == 2).unwrap_or("US")
    }

    pub async fn season(&self, id: i64, n: i32) -> Result<Season> {
        self.get(&format!("tv/{id}/season/{n}"), &[]).await
    }

    /// Saves `https://image.tmdb.org/t/p/<size><path>` as `images/<size>_<path>` once and returns the file name.
    /// None when there is no path or the download fails (never an error, as on Mac).
    /// Sizes used: poster "w500", backdrop "w1280", still "w300".
    pub async fn download_image(&self, tmdb_path: Option<&str>, size: &str) -> Option<String> {
        let tmdb_path = tmdb_path?;
        let file = crate::util::safe_file_name(
            &format!("{size}_{}", tmdb_path.strip_prefix('/').unwrap_or(tmdb_path)),
            "image",
        );
        let dest = self.images_dir.join(&file);
        if dest.exists() {
            return Some(file);
        }
        let resp = self
            .http
            .get(format!("https://image.tmdb.org/t/p/{size}{tmdb_path}"))
            .send()
            .await
            .ok()?;
        if resp.status().as_u16() != 200 {
            return None;
        }
        let data = resp.bytes().await.ok()?;
        crate::write_atomic(&dest, &data).ok()?;
        Some(file)
    }

    pub fn images_dir(&self) -> &Path {
        &self.images_dir
    }
}

/// Deletes every cached poster, backdrop and still.
pub fn clear_images(images_dir: &Path) {
    for e in std::fs::read_dir(images_dir)
        .into_iter()
        .flatten()
        .flatten()
    {
        let _ = std::fs::remove_file(e.path());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn search_result_helpers() {
        let r: SearchResult =
            serde_json::from_str(r#"{"id":1,"name":"Dark","first_air_date":"2017-12-01"}"#)
                .unwrap();
        assert_eq!((r.display_name(), r.year()), ("Dark", Some(2017)));
        let r: SearchResult = serde_json::from_str(r#"{"id":2,"release_date":""}"#).unwrap();
        assert_eq!((r.display_name(), r.year()), ("Untitled", None));
    }

    #[tokio::test]
    async fn missing_image_path_is_none_and_cached_file_is_reused() {
        let dir = tempfile::tempdir().unwrap();
        let t = Tmdb::new("k", "en-US", dir.path().into());
        assert_eq!(t.download_image(None, "w500").await, None);
        std::fs::write(dir.path().join("w500_abc.jpg"), b"x").unwrap();
        assert_eq!(
            t.download_image(Some("/abc.jpg"), "w500").await.as_deref(),
            Some("w500_abc.jpg")
        );
        clear_images(dir.path());
        assert!(!dir.path().join("w500_abc.jpg").exists());
    }
}

#[cfg(test)]
mod season_tests {
    use super::{SeasonInfo, season_for};

    fn s(n: i32, name: &str) -> SeasonInfo {
        SeasonInfo { season_number: n, name: name.into() }
    }

    #[test]
    fn parts_map_by_name() {
        // TMDB's Lupin: season 1 holds Parts 1 and 2, then "Part 3" and "Part 4".
        let lupin = [s(1, "Season 1"), s(2, "Part 3"), s(3, "Part 4")];
        assert_eq!(season_for(1, &lupin), Some(1));
        assert_eq!(season_for(3, &lupin), Some(2));
        assert_eq!(season_for(4, &lupin), Some(3));
        assert_eq!(season_for(5, &lupin), None);
        // Ordinary shows: names match numbers; specials and odd names fall back to the number.
        let show = [s(0, "Specials"), s(1, "Season 1"), s(2, "The Return")];
        assert_eq!(season_for(1, &show), Some(1));
        assert_eq!(season_for(2, &show), Some(2));
        assert_eq!(season_for(0, &show), Some(0));
    }
}
