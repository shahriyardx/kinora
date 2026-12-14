//! The user's collection, saved as `library.json` (port of Library.swift).
//!
//! Metadata lookup: the UI runs, in a tokio task, `next_pending()` → `enrich_title()` → `apply_enriched()`
//! (saves) until `next_pending()` is None or `enrich_title` errors (stop the run and show the error text;
//! `Error::Offline` displays the offline notice). `enrich_pending()` does that loop in one call for callers
//! that can lend `&mut Library` across awaits. Retry on launch, on "Refresh Metadata" and every 10 minutes
//! while titles are pending.

pub mod folders;
pub mod models;
pub mod wishlist;

use crate::library::models::{FolderKind, Item, Kind, MatchStatus, Title};
use crate::services::tmdb::{Tmdb, year_of};
use crate::share::progress::ProgressUpdate;
use crate::util::natural_cmp;
use crate::metadata::parser;
use crate::Result;
use chrono::Utc;
use std::path::{MAIN_SEPARATOR_STR, Path, PathBuf};
use uuid::Uuid;

pub struct Library {
    titles: Vec<Title>,
    file: PathBuf,
}

impl Library {
    /// Loads `file` (usually `paths::library_file()`); a missing or broken file gives an empty library.
    pub fn load(file: PathBuf) -> Self {
        Library {
            titles: crate::load_json(&file),
            file,
        }
    }

    pub fn titles(&self) -> &[Title] {
        &self.titles
    }
    pub fn title(&self, id: Uuid) -> Option<&Title> {
        self.titles.iter().find(|t| t.id == id)
    }
    pub fn title_containing(&self, path: &str) -> Option<&Title> {
        self.titles
            .iter()
            .find(|t| t.items.iter().any(|i| i.path == path))
    }

    /// Atomic write (temp file + rename).
    pub fn save(&self) -> Result<()> {
        crate::save_json(&self.file, &self.titles)
    }

    /// Adds video files (from `expand_all`) filed by name; known paths are skipped.
    pub fn add(&mut self, files: &[PathBuf]) {
        self.add_as(files, FolderKind::Auto);
    }

    /// `add` with the filing chosen by the folder the files came from.
    pub fn add_as(&mut self, files: &[PathBuf], how: FolderKind) {
        for f in files {
            if self.title_containing(&path_str(f)).is_none() {
                self.insert(f, how);
            }
        }
        crate::log_err(self.save());
    }

    /// Brings the library in line with watched folders (as found by `scan`): new videos are added, and
    /// (optionally) items whose files were deleted are dropped. A folder that is not there right now (an
    /// unmounted drive) is not in `scanned`, so its titles are never pruned by mistake. Returns (added, removed).
    // ponytail: the removal check stats each stored file here (on the caller's thread); fine for local disks.
    pub fn sync(
        &mut self,
        scanned: &[(String, Vec<PathBuf>)],
        kinds: &std::collections::HashMap<String, FolderKind>,
        remove_missing: bool,
    ) -> (usize, usize) {
        let (mut added, mut removed) = (0, 0);
        for (folder, found) in scanned {
            let new: Vec<PathBuf> = found
                .iter()
                .filter(|f| self.title_containing(&path_str(f)).is_none())
                .cloned()
                .collect();
            if !new.is_empty() {
                added += new.len();
                self.add_as(&new, kinds.get(folder).copied().unwrap_or_default());
            }
            if !remove_missing {
                continue;
            }
            // Stored paths may be symlink-resolved, so accept either spelling of the folder.
            let real = std::fs::canonicalize(folder)
                .map(|p| path_str(&p))
                .unwrap_or_else(|_| folder.clone());
            let prefixes: Vec<String> = [folder.clone(), real]
                .into_iter()
                .map(|p| {
                    if p.ends_with(MAIN_SEPARATOR_STR) {
                        p
                    } else {
                        p + MAIN_SEPARATOR_STR
                    }
                })
                .collect();
            for t in &mut self.titles {
                let before = t.items.len();
                t.items.retain(|i| {
                    !(prefixes.iter().any(|p| i.path.starts_with(p))
                        && !Path::new(&i.path).exists())
                });
                removed += before - t.items.len();
            }
        }
        if removed > 0 {
            self.titles.retain(|t| !t.items.is_empty());
            crate::log_err(self.save());
        }
        (added, removed)
    }

    fn insert(&mut self, path: &Path, how: FolderKind) {
        let p = parser::parse(path);
        // Auto: an episode code means a series, a year means a film (the lookup may still say otherwise), and a
        // name with neither (IMG_4821, Screen recording) is a plain video.
        let (kind, auto) = match how {
            FolderKind::Videos => (Kind::Video, false),
            FolderKind::Media => (p.kind(), false),
            FolderKind::Auto if p.season.is_some() => (Kind::Series, false),
            FolderKind::Auto if p.year.is_some() && !has_date(path) => (Kind::Movie, true),
            FolderKind::Auto => (Kind::Video, false),
        };
        if kind == Kind::Video {
            let item = Item { path: path_str(path), ..Default::default() };
            self.titles.push(Title::new(Kind::Video, video_name(path), None, vec![item]));
            return;
        }
        let item = Item {
            path: path_str(path),
            season: p.season,
            episode: p.episode,
            ..Default::default()
        };
        let found = self.titles.iter_mut().find(|t| {
            t.kind == kind
                && t.name.to_lowercase() == p.name.to_lowercase()
                && (kind == Kind::Series || t.year == p.year)
        });
        match found {
            Some(t) => {
                t.items.push(item);
                t.items.sort_by(|a, b| {
                    (a.season.unwrap_or(0), a.episode.unwrap_or(0), &a.path).cmp(&(
                        b.season.unwrap_or(0),
                        b.episode.unwrap_or(0),
                        &b.path,
                    ))
                });
            }
            None => {
                let mut t = Title::new(kind, p.name, p.year, vec![item]);
                t.auto = auto;
                self.titles.push(t);
            }
        }
    }

    /// A file downloaded from a paired device, as `item` of `title` (that device's details): it joins
    /// the title with the same kind and TMDB ID (when one has none: the same name and year), else `title`
    /// is added with only this item. Nothing when the file is in the library already.
    pub fn add_downloaded(&mut self, title: &Title, item: Item) {
        if self.title_containing(&item.path).is_some() {
            return;
        }
        // The rule `share::merge` joins titles by.
        let same = |t: &&mut Title| {
            t.kind == title.kind
                && match (t.tmdb_id, title.tmdb_id) {
                    (Some(a), Some(b)) => a == b,
                    _ => t.name.eq_ignore_ascii_case(&title.name) && t.year == title.year,
                }
        };
        match self.titles.iter_mut().find(same) {
            Some(t) => {
                t.items.push(item);
                t.items.sort_by(|a, b| {
                    (a.season.unwrap_or(0), a.episode.unwrap_or(0), &a.path).cmp(&(
                        b.season.unwrap_or(0),
                        b.episode.unwrap_or(0),
                        &b.path,
                    ))
                });
            }
            None => self.titles.push(Title {
                id: Uuid::new_v4(),
                items: vec![item],
                added: Some(chrono::Utc::now()),
                ..title.clone()
            }),
        }
        crate::log_err(self.save());
    }

    /// "Move to Videos": drops the lookup data; the file stays, now filed as a plain video.
    pub fn move_to_videos(&mut self, id: Uuid) {
        let Some(t) = self.titles.iter_mut().find(|t| t.id == id) else { return };
        let name = t.items.first().map_or_else(|| t.name.clone(), |i| video_name(Path::new(&i.path)));
        *t = Title { id: t.id, items: std::mem::take(&mut t.items), added: t.added, ..Title::new(Kind::Video, name, None, vec![]) };
        for i in &mut t.items {
            i.name = None;
            i.overview = None;
            i.season = None;
            i.episode = None;
        }
        crate::log_err(self.save());
    }

    /// A watched folder changed type: its existing titles follow (Videos → plain videos, Media → films and
    /// series, Auto → plain videos filed again by name, so switching back from Videos undoes it). Start an
    /// enrichment run afterwards.
    pub fn refile_folder(&mut self, folder: &str, how: FolderKind) {
        let prefix = if folder.ends_with(MAIN_SEPARATOR_STR) { folder.to_string() } else { format!("{folder}{MAIN_SEPARATOR_STR}") };
        let ids: Vec<Uuid> = self
            .titles
            .iter()
            .filter(|t| !t.items.is_empty() && t.items.iter().all(|i| i.path.starts_with(&prefix)))
            .filter(|t| match how {
                FolderKind::Videos => t.kind != Kind::Video,
                FolderKind::Media | FolderKind::Auto => t.kind == Kind::Video,
            })
            .map(|t| t.id)
            .collect();
        for id in ids {
            match how {
                FolderKind::Videos => self.move_to_videos(id),
                _ => self.refile(id, how),
            }
        }
    }

    /// "Move to Movies or Series": files the video by its name again and queues the lookup (start a run afterwards).
    pub fn move_to_media(&mut self, id: Uuid) {
        self.refile(id, FolderKind::Media);
    }

    fn refile(&mut self, id: Uuid, how: FolderKind) {
        let Some(old) = self.titles.iter().position(|t| t.id == id) else { return };
        let t = self.titles.remove(old);
        for i in &t.items {
            self.insert(Path::new(&i.path), how);
        }
        crate::log_err(self.save());
    }

    pub fn remove(&mut self, id: Uuid) {
        self.titles.retain(|t| t.id != id);
        crate::log_err(self.save());
    }

    /// Drops the items with these paths (their files were deleted); a title left with none goes too.
    pub fn remove_items(&mut self, paths: &[String]) {
        for t in &mut self.titles {
            t.items.retain(|i| !paths.contains(&i.path));
        }
        self.titles.retain(|t| !t.items.is_empty());
        crate::log_err(self.save());
    }

    /// The file of item `old` is now `new` (a compressed copy): same title, progress and watched mark.
    pub fn replace_path(&mut self, old: &str, new: &str) {
        if let Some(i) = self.titles.iter_mut().flat_map(|t| t.items.iter_mut()).find(|i| i.path == old) {
            i.path = new.to_string();
            crate::log_err(self.save());
        }
    }

    /// Marks every item; un-watching also clears the position.
    pub fn set_watched(&mut self, id: Uuid, watched: bool) {
        let Some(t) = self.titles.iter_mut().find(|t| t.id == id) else {
            return;
        };
        for i in &mut t.items {
            i.watched = watched;
            if !watched {
                i.position = 0.0;
            }
        }
        crate::log_err(self.save());
    }

    /// Past 92% the item is watched and its position resets; playing past 30 s of a watched item un-watches it.
    pub fn update_progress(&mut self, path: &str, position: f64, duration: f64) {
        if duration <= 0.0 {
            return;
        }
        let Some(i) = self
            .titles
            .iter_mut()
            .flat_map(|t| t.items.iter_mut())
            .find(|i| i.path == path)
        else {
            return;
        };
        i.position = position;
        i.duration = duration;
        i.last_played = Some(Utc::now());
        if position / duration > 0.92 {
            i.watched = true;
            i.position = 0.0;
        } else if position > 30.0 {
            i.watched = false; // rewatching a finished title
        }
        crate::log_err(self.save());
    }

    /// Watch progress from another device. Applied only when newer than this item's last_played
    /// and not more than 5 minutes in the future (a clock that is ahead would win every later
    /// update); the position is clamped into 0..=duration.
    pub fn apply_remote_progress(&mut self, path: &str, u: &ProgressUpdate) -> bool {
        if u.at > Utc::now() + chrono::Duration::minutes(5) {
            return false;
        }
        let position = u.position.clamp(0.0, u.duration.max(0.0));
        let Some(i) = self
            .titles
            .iter_mut()
            .flat_map(|t| t.items.iter_mut())
            .find(|i| i.path == path)
        else {
            return false;
        };
        if i.last_played.is_some_and(|t| t >= u.at) {
            return false;
        }
        match u.watched {
            Some(w) => {
                i.watched = w;
                i.position = if w { 0.0 } else { position };
            }
            None if u.duration <= 0.0 => return false,
            None => {
                i.position = position;
                i.duration = u.duration;
                if position / u.duration > 0.92 {
                    i.watched = true;
                    i.position = 0.0;
                } else if position > 30.0 {
                    i.watched = false;
                }
            }
        }
        i.last_played = Some(u.at);
        crate::log_err(self.save());
        true
    }

    /// "Clear Watch History".
    pub fn reset_progress(&mut self) {
        for i in self.titles.iter_mut().flat_map(|t| t.items.iter_mut()) {
            i.position = 0.0;
            i.watched = false;
            i.last_played = None;
        }
        crate::log_err(self.save());
    }

    /// "Refresh Metadata": every title is looked up again. Start an enrichment run afterwards.
    pub fn refresh_all(&mut self) {
        self.titles
            .iter_mut()
            .filter(|t| t.kind != Kind::Video)
            .for_each(|t| t.status = MatchStatus::Pending);
        crate::log_err(self.save());
    }

    /// Not-found titles get another try. Start an enrichment run afterwards.
    pub fn retry_unmatched(&mut self) {
        self.titles
            .iter_mut()
            .filter(|t| t.status == MatchStatus::NotFound && t.kind != Kind::Video)
            .for_each(|t| t.status = MatchStatus::Pending);
    }

    /// The next title waiting for metadata.
    pub fn next_pending(&self) -> Option<Title> {
        self.titles
            .iter()
            .find(|t| t.status == MatchStatus::Pending && t.kind != Kind::Video)
            .cloned()
    }

    /// Copies metadata from an `enrich_title`/`rematch` result onto the current title (matched by id; items by path),
    /// keeping progress made meanwhile, then saves.
    pub fn apply_enriched(&mut self, e: &Title) {
        let Some(t) = self.titles.iter_mut().find(|t| t.id == e.id) else {
            return;
        };
        // A film guessed from its name that TMDB does not know is a plain video after all.
        if e.status == MatchStatus::NotFound && t.auto && t.kind == Kind::Movie {
            t.kind = Kind::Video;
            t.auto = false;
            t.status = MatchStatus::Matched;
            if let Some(i) = t.items.first() {
                t.name = video_name(Path::new(&i.path));
            }
            t.year = None;
            crate::log_err(self.save());
            return;
        }
        t.tmdb_id = e.tmdb_id;
        t.name.clone_from(&e.name);
        t.year = e.year;
        t.status = e.status;
        t.overview.clone_from(&e.overview);
        t.rating = e.rating;
        t.genres.clone_from(&e.genres);
        t.cast.clone_from(&e.cast);
        t.poster_file.clone_from(&e.poster_file);
        t.backdrop_file.clone_from(&e.backdrop_file);
        for i in &mut t.items {
            if let Some(n) = e.items.iter().find(|n| n.path == i.path) {
                i.name.clone_from(&n.name);
                i.overview.clone_from(&n.overview);
                i.still_file.clone_from(&n.still_file);
            }
        }
        crate::log_err(self.save());
    }

    /// Gives the episode at `path` a picture when it has none (a frame from the file), and its length when that is
    /// not known yet. Returns whether it changed.
    pub fn set_still(&mut self, path: &str, file: &str, length: f64) -> bool {
        let item = self
            .titles
            .iter_mut()
            .flat_map(|t| t.items.iter_mut())
            .find(|i| i.path == path && i.still_file.is_none());
        let Some(i) = item else { return false };
        i.still_file = Some(file.to_string());
        if i.duration <= 0.0 && length > 0.0 {
            i.duration = length;
        }
        crate::log_err(self.save());
        true
    }

    /// `apply_enriched` for a lookup that ran in the background: only while the title is still `Pending`, so a
    /// Fix Match (or anything else that settled it) made during the lookup wins. Returns whether it applied.
    pub fn apply_if_pending(&mut self, e: &Title) -> bool {
        let pending = self
            .title(e.id)
            .is_some_and(|t| t.status == MatchStatus::Pending);
        if pending {
            self.apply_enriched(e);
        }
        pending
    }

    /// "Clear Downloaded Images": forgets the image files and queues matched titles for another lookup, so
    /// their artwork downloads again. Start an enrichment run afterwards.
    pub fn forget_images(&mut self) {
        for t in &mut self.titles {
            t.poster_file = None;
            t.backdrop_file = None;
            t.items.iter_mut().for_each(|i| i.still_file = None);
            if t.status == MatchStatus::Matched && t.kind != Kind::Video {
                t.status = MatchStatus::Pending;
            }
        }
        crate::log_err(self.save());
    }

    /// Looks up every pending title, saving after each. Stops at the first error (offline, bad key) and returns it.
    /// Does nothing without a key.
    pub async fn enrich_pending(&mut self, tmdb: &Tmdb) -> Result<()> {
        if !tmdb.has_key() {
            return Ok(());
        }
        while let Some(t) = self.next_pending() {
            let e = enrich_title(tmdb, &t).await?;
            self.apply_enriched(&e);
        }
        Ok(())
    }
}

/// Finds a title on TMDB: search with the year, then without; prefer an exact normalized name (and year) match
/// over TMDB's popularity-ranked first hit. Returns the title updated with status `Matched` or `NotFound`.
pub async fn enrich_title(tmdb: &Tmdb, t: &Title) -> Result<Title> {
    // Matched before (Refresh All, Clear Downloaded Images): keep that entry, including a Fix Match choice.
    if let Some(id) = t.tmdb_id {
        return rematch(tmdb, t, id).await;
    }
    let mut hits = tmdb.search(&t.name, t.kind, t.year).await?;
    if hits.is_empty() && t.year.is_some() {
        hits = tmdb.search(&t.name, t.kind, None).await?;
    }
    let norm = |s: &str| {
        s.chars()
            .filter(|c| c.is_alphanumeric())
            .flat_map(char::to_lowercase)
            .collect::<String>()
    };
    let exact = hits.iter().find(|h| {
        norm(h.display_name()) == norm(&t.name) && (t.year.is_none() || h.year() == t.year)
    });
    match exact.or(hits.first()) {
        Some(best) => rematch(tmdb, t, best.id).await,
        None => Ok(Title {
            status: MatchStatus::NotFound,
            ..t.clone()
        }),
    }
}

/// Applies TMDB entry `tmdb_id` (also used by "Fix Match"): details, poster (w500), backdrop (w1280) and,
/// for series, episode names, overviews and stills (w300) for the seasons in the library.
pub async fn rematch(tmdb: &Tmdb, t: &Title, tmdb_id: i64) -> Result<Title> {
    let d = tmdb.detail(tmdb_id, t.kind).await?;
    let mut t = t.clone();
    t.poster_file = tmdb.download_image(d.poster_path.as_deref(), "w500").await;
    t.backdrop_file = tmdb
        .download_image(d.backdrop_path.as_deref(), "w1280")
        .await;
    t.tmdb_id = Some(d.id);
    if let Some(n) = d.title.or(d.name) {
        t.name = n;
    }
    t.year = year_of(d.release_date.as_deref().or(d.first_air_date.as_deref())).or(t.year);
    t.overview = d.overview.unwrap_or_default();
    t.rating = d.vote_average.filter(|v| *v > 0.0);
    t.genres = d
        .genres
        .unwrap_or_default()
        .into_iter()
        .map(|g| g.name)
        .collect();
    t.cast = d
        .credits
        .map(|c| c.cast.into_iter().take(8).map(|p| p.name).collect())
        .unwrap_or_default();
    t.status = MatchStatus::Matched;
    if t.kind == Kind::Series {
        let mut seasons: Vec<i32> = t.items.iter().filter_map(|i| i.season).collect();
        seasons.sort();
        seasons.dedup();
        for s in seasons {
            let n = crate::services::tmdb::season_for(s, &d.seasons).unwrap_or(s);
            let Ok(data) = tmdb.season(d.id, n).await else {
                continue;
            };
            for ep in data.episodes {
                let Some(i) = t
                    .items
                    .iter_mut()
                    .find(|i| i.season == Some(s) && i.episode == Some(ep.episode_number))
                else {
                    continue;
                };
                i.still_file = tmdb.download_image(ep.still_path.as_deref(), "w300").await;
                i.name = ep.name;
                i.overview = ep.overview;
            }
        }
    }
    Ok(t)
}

/// Videos in files and folders (`expand` of each). Disk only, so callers run it off the UI thread.
pub fn expand_all(paths: &[PathBuf]) -> Vec<PathBuf> {
    paths.iter().flat_map(|p| expand(p)).collect()
}

/// The disk part of a watched-folder sync: each folder that is there right now, with its videos.
pub fn scan(folders: &[String]) -> Vec<(String, Vec<PathBuf>)> {
    folders
        .iter()
        .filter(|f| Path::new(f).exists())
        .map(|f| (f.clone(), expand(Path::new(f))))
        .collect()
}

/// A file → itself if it is a video; a folder → its videos (recursive, hidden entries skipped), natural order.
pub fn expand(path: &Path) -> Vec<PathBuf> {
    if !path.exists() {
        return vec![];
    }
    if !path.is_dir() {
        return if parser::is_video(path) {
            vec![path.to_path_buf()]
        } else {
            vec![]
        };
    }
    let mut out = vec![];
    walk(path, &mut out);
    out.sort_by(|a, b| natural_cmp(&path_str(a), &path_str(b)));
    out
}

fn walk(dir: &Path, out: &mut Vec<PathBuf>) {
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        if e.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        let p = e.path();
        if e.file_type().is_ok_and(|t| t.is_dir()) {
            walk(&p, out);
        } else if parser::is_video(&p) {
            out.push(p);
        }
    }
}

/// A date in the file name ("2026-11-30", "30.11.2026") is a recording, and its year is not a release year.
fn has_date(path: &Path) -> bool {
    static DATE: std::sync::LazyLock<regex::Regex> =
        std::sync::LazyLock::new(|| regex::Regex::new(r"\b(\d{4}[-._]\d{2}[-._]\d{2}|\d{2}[-._]\d{2}[-._]\d{4})\b").unwrap());
    path.file_stem().is_some_and(|s| DATE.is_match(&s.to_string_lossy()))
}

/// A plain video's name: the file name without its extension (`_` read as a space).
pub fn video_name(path: &Path) -> String {
    let stem = path.file_stem().map_or_else(String::new, |s| s.to_string_lossy().replace('_', " "));
    if stem.trim().is_empty() { path_str(path) } else { stem }
}

fn path_str(p: &Path) -> String {
    p.to_string_lossy().into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn downloads_join_their_title_or_bring_it() {
        let (mut lib, _d) = make();
        let mut show = Title::new(Kind::Series, "Show".into(), None, vec![]);
        show.tmdb_id = Some(7);
        let ep = |path: &str, e| Item { path: path.into(), season: Some(1), episode: Some(e), ..Default::default() };
        lib.add_downloaded(&show, ep("/dl/b.mkv", 2));
        lib.add_downloaded(&show, ep("/dl/a.mkv", 1));
        lib.add_downloaded(&show, ep("/dl/a.mkv", 1)); // already there
        assert_eq!(lib.titles().len(), 1);
        let t = &lib.titles()[0];
        assert_eq!((t.tmdb_id, t.name.as_str()), (Some(7), "Show"));
        assert_eq!(t.items.iter().map(|i| i.path.as_str()).collect::<Vec<_>>(), ["/dl/a.mkv", "/dl/b.mkv"]);
        assert_ne!(t.id, show.id, "a new id: the other device's title is not this one");
        // Without a TMDB ID, the same name and year join; a film of the same name does not.
        let film = Title::new(Kind::Movie, "Show".into(), Some(2020), vec![]);
        lib.add_downloaded(&film, Item { path: "/dl/f.mkv".into(), ..Default::default() });
        lib.add_downloaded(&film, Item { path: "/dl/g.mkv".into(), ..Default::default() });
        assert_eq!(lib.titles().len(), 2);
        assert_eq!(lib.titles()[1].items.len(), 2);
    }

    #[test]
    fn a_compressed_copy_keeps_its_place_and_progress() {
        let (mut lib, dir) = make();
        let film = touch(dir.path(), "Heat (1995).mp4");
        lib.add(std::slice::from_ref(&film));
        let old = path_str(&film);
        lib.update_progress(&old, 600.0, 6000.0);
        let new = path_str(&dir.path().join("Heat (1995) (compressed).mkv"));
        lib.replace_path(&old, &new);
        let item = &lib.titles()[0].items[0];
        assert_eq!((item.path.as_str(), item.position), (new.as_str(), 600.0));
        assert_eq!(lib.titles().len(), 1);
    }

    #[test]
    fn removing_items_drops_emptied_titles() {
        let (mut lib, _d) = make();
        let show = Title::new(Kind::Series, "Show".into(), None, vec![]);
        let ep = |p: &str, e| Item { path: p.into(), season: Some(1), episode: Some(e), ..Default::default() };
        lib.add_downloaded(&show, ep("/a.mkv", 1));
        lib.add_downloaded(&show, ep("/b.mkv", 2));
        lib.remove_items(&["/a.mkv".into()]);
        assert_eq!(lib.titles()[0].items.len(), 1);
        lib.remove_items(&["/b.mkv".into()]);
        assert!(lib.titles().is_empty());
    }

    fn make() -> (Library, TempDir) {
        let dir = tempfile::tempdir().unwrap();
        (Library::load(dir.path().join("library.json")), dir)
    }

    fn touch(dir: &Path, rel: &str) -> PathBuf {
        let p = dir.join(rel);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(&p, b"").unwrap();
        p
    }

    #[test]
    fn groups_episodes_into_one_sorted_series() {
        let (mut lib, dir) = make();
        for n in [3, 1, 2] {
            touch(dir.path(), &format!("Show/Season 1/Some.Show.S01E0{n}.mkv"));
        }
        lib.add(&expand_all(&[dir.path().join("Show")]));
        assert_eq!(lib.titles().len(), 1);
        assert_eq!(lib.titles()[0].kind, Kind::Series);
        assert_eq!(
            lib.titles()[0]
                .items
                .iter()
                .map(|i| i.episode.unwrap())
                .collect::<Vec<_>>(),
            [1, 2, 3]
        );
    }

    #[test]
    fn movie_and_duplicate_adds() {
        let (mut lib, dir) = make();
        let f = touch(dir.path(), "The.Matrix.1999.1080p.mkv");
        lib.add(std::slice::from_ref(&f));
        lib.add(&[f]);
        assert_eq!(lib.titles().len(), 1);
        assert_eq!(
            (lib.titles()[0].name.as_str(), lib.titles()[0].year),
            ("The Matrix", Some(1999))
        );
    }

    #[test]
    fn progress_resume_finish_and_rewatch() {
        let (mut lib, dir) = make();
        let f = touch(dir.path(), "Movie.2020.mkv");
        lib.add(std::slice::from_ref(&f));
        let path = path_str(&f);
        lib.update_progress(&path, 600.0, 6000.0);
        assert!(lib.titles()[0].items[0].in_progress());
        lib.update_progress(&path, 5900.0, 6000.0);
        let i = &lib.titles()[0].items[0];
        assert!(i.watched && i.position == 0.0);
        lib.update_progress(&path, 1200.0, 6000.0); // rewatch
        let i = &lib.titles()[0].items[0];
        assert!(!i.watched && i.in_progress());
    }

    #[test]
    fn remote_progress_applies_only_when_newer() {
        use crate::share::progress::ProgressUpdate;
        let (mut lib, dir) = make();
        let f = touch(dir.path(), "Movie.2020.mkv");
        lib.add(std::slice::from_ref(&f));
        let path = path_str(&f);
        let t = Utc::now();
        let u = |position: f64, watched: Option<bool>, at| ProgressUpdate {
            item: "x".into(),
            position,
            duration: 6000.0,
            watched,
            at,
        };
        assert!(lib.apply_remote_progress(&path, &u(600.0, None, t)));
        assert_eq!(lib.titles()[0].items[0].position, 600.0);
        assert_eq!(lib.titles()[0].items[0].last_played, Some(t));
        let older = t - chrono::Duration::seconds(10);
        assert!(!lib.apply_remote_progress(&path, &u(10.0, None, older)));
        assert!(!lib.apply_remote_progress(&path, &u(10.0, None, t)));
        assert_eq!(lib.titles()[0].items[0].position, 600.0);
        let newer = t + chrono::Duration::seconds(10);
        assert!(lib.apply_remote_progress(&path, &u(1200.0, Some(true), newer)));
        let i = &lib.titles()[0].items[0];
        assert!(i.watched && i.position == 0.0);
        assert!(!lib.apply_remote_progress("/nowhere.mkv", &u(1.0, None, newer)));
        assert!(Library::load(dir.path().join("library.json")).titles()[0].items[0].watched);
    }

    #[test]
    fn remote_progress_from_the_future_is_ignored_and_positions_are_clamped() {
        use crate::share::progress::ProgressUpdate;
        let (mut lib, dir) = make();
        let f = touch(dir.path(), "Movie.2020.mkv");
        lib.add(std::slice::from_ref(&f));
        let path = path_str(&f);
        let u = |position: f64, duration: f64, watched: Option<bool>, at| ProgressUpdate {
            item: "x".into(),
            position,
            duration,
            watched,
            at,
        };
        let now = Utc::now();
        // A clock 10 minutes ahead would win every later update: ignored.
        let ahead = now + chrono::Duration::minutes(10);
        assert!(!lib.apply_remote_progress(&path, &u(600.0, 6000.0, None, ahead)));
        assert_eq!(lib.titles()[0].items[0].last_played, None);
        // A minute ahead is normal skew.
        let t = now + chrono::Duration::minutes(1);
        assert!(lib.apply_remote_progress(&path, &u(-5.0, 6000.0, None, t)));
        assert_eq!(lib.titles()[0].items[0].position, 0.0);
        let t = t + chrono::Duration::seconds(1);
        assert!(lib.apply_remote_progress(&path, &u(9000.0, 6000.0, Some(false), t)));
        assert_eq!(lib.titles()[0].items[0].position, 6000.0);
        let t = t + chrono::Duration::seconds(1);
        assert!(!lib.apply_remote_progress(&path, &u(10.0, 0.0, None, t)));
        assert!(lib.apply_remote_progress(&path, &u(10.0, 0.0, Some(false), t)));
        assert_eq!(lib.titles()[0].items[0].position, 0.0);
    }

    #[test]
    fn resume_item_picks_in_progress_then_first_unwatched() {
        let (mut lib, dir) = make();
        for n in 1..=3 {
            touch(dir.path(), &format!("S/Show.S01E0{n}.mkv"));
        }
        lib.add(&expand_all(&[dir.path().join("S")]));
        let paths: Vec<String> = lib.titles()[0]
            .items
            .iter()
            .map(|i| i.path.clone())
            .collect();
        lib.update_progress(&paths[0], 99.0, 100.0); // E1 finished
        assert_eq!(lib.titles()[0].resume_item().unwrap().episode, Some(2));
        lib.update_progress(&paths[2], 300.0, 1000.0); // E3 in progress
        assert_eq!(lib.titles()[0].resume_item().unwrap().episode, Some(3));
    }

    #[test]
    fn persists_to_disk() {
        let (mut lib, dir) = make();
        touch(dir.path(), "Film.2018.mkv");
        lib.add(&[dir.path().join("Film.2018.mkv")]);
        assert_eq!(
            Library::load(dir.path().join("library.json"))
                .titles()
                .len(),
            1
        );
    }

    #[test]
    fn watched_remove_reset_and_apply_enriched() {
        let (mut lib, dir) = make();
        let f = touch(dir.path(), "Heat (1995).mkv");
        lib.add(std::slice::from_ref(&f));
        let id = lib.titles()[0].id;
        lib.update_progress(&path_str(&f), 600.0, 6000.0);
        lib.set_watched(id, false);
        assert_eq!(lib.titles()[0].items[0].position, 0.0);
        lib.set_watched(id, true);
        assert!(lib.titles()[0].all_watched());
        lib.reset_progress();
        assert!(!lib.titles()[0].items[0].watched && lib.titles()[0].last_played().is_none());

        let mut e = lib.next_pending().unwrap();
        e.status = MatchStatus::Matched;
        e.overview = "Cops and robbers".into();
        e.items[0].name = Some("Heat".into());
        lib.update_progress(&path_str(&f), 700.0, 6000.0); // progress made while the lookup ran is kept
        lib.apply_enriched(&e);
        let t = &lib.titles()[0];
        assert_eq!(
            (t.status, t.overview.as_str(), t.items[0].position),
            (MatchStatus::Matched, "Cops and robbers", 700.0)
        );
        assert!(lib.next_pending().is_none());

        // A lookup started while pending loses against a Fix Match that landed first.
        lib.refresh_all();
        let mut stale = lib.next_pending().unwrap();
        stale.overview = "stale".into();
        let mut fixed = stale.clone();
        fixed.status = MatchStatus::Matched;
        fixed.overview = "fixed".into();
        lib.apply_enriched(&fixed); // rematch always applies
        assert!(!lib.apply_if_pending(&stale));
        assert_eq!(lib.titles()[0].overview, "fixed");

        // Clearing images queues matched titles again and drops the deleted files.
        lib.titles[0].poster_file = Some("w500_x.jpg".into());
        lib.forget_images();
        let t = &lib.titles()[0];
        assert_eq!((t.status, t.poster_file.as_deref()), (MatchStatus::Pending, None));
        assert!(lib.apply_if_pending(&fixed));

        lib.refresh_all();
        assert!(lib.next_pending().is_some());
        lib.remove(id);
        assert!(lib.titles().is_empty());
    }

    #[test]
    fn expand_skips_hidden_and_non_video() {
        let dir = tempfile::tempdir().unwrap();
        touch(dir.path(), "a/Ep 10.mkv");
        touch(dir.path(), "a/Ep 2.mp4");
        touch(dir.path(), "a/notes.txt");
        touch(dir.path(), "a/.hidden.mkv");
        touch(dir.path(), ".cache/x.mkv");
        let names: Vec<String> = expand(dir.path())
            .iter()
            .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, ["Ep 2.mp4", "Ep 10.mkv"]);
    }

    // FolderSyncTests

    #[test]
    fn adds_new_files_and_prunes_deleted_ones() {
        let (mut lib, dir) = make();
        let folder = dir.path().join("watched");
        let a = touch(&folder, "Heat (1995).mkv");
        let folders = [path_str(&folder)];
        assert_eq!(lib.sync(&scan(&folders), &Default::default(), true).0, 1);
        touch(&folder, "Alien (1979).mp4");
        assert_eq!(lib.sync(&scan(&folders), &Default::default(), true), (1, 0)); // only the new file counts
        std::fs::remove_file(a).unwrap();
        assert_eq!(lib.sync(&scan(&folders), &Default::default(), true), (0, 1));
        assert_eq!(lib.titles().len(), 1);
    }

    #[test]
    fn offline_folder_is_never_pruned() {
        let (mut lib, dir) = make();
        let folder = dir.path().join("watched");
        touch(&folder, "Heat (1995).mkv");
        let folders = [path_str(&folder)];
        lib.sync(&scan(&folders), &Default::default(), true);
        std::fs::remove_dir_all(&folder).unwrap(); // like unplugging a drive
        assert_eq!(lib.sync(&scan(&folders), &Default::default(), true), (0, 0));
        assert_eq!(lib.titles().len(), 1);
    }

    #[test]
    fn keeps_missing_files_when_toggle_is_off() {
        let (mut lib, dir) = make();
        let folder = dir.path().join("watched");
        let f = touch(&folder, "Heat (1995).mkv");
        let folders = [path_str(&folder)];
        lib.sync(&scan(&folders), &Default::default(), false);
        std::fs::remove_file(f).unwrap();
        assert_eq!(lib.sync(&scan(&folders), &Default::default(), false), (0, 0));
        assert_eq!(lib.titles().len(), 1);
    }

    #[test]
    fn auto_files_by_name_and_folder_kind_overrides() {
        let (mut lib, dir) = make();
        let f = |n: &str| touch(dir.path(), n);
        lib.add(&[f("Inception.2010.1080p.mkv"), f("Show.S01E02.mkv"), f("IMG_4821.mov"), f("Screen recording 2026-11-30 at 14.22.mov")]);
        let kind = |lib: &Library, name: &str| lib.titles().iter().find(|t| t.name == name).map(|t| t.kind);
        assert_eq!(kind(&lib, "Inception"), Some(Kind::Movie));
        assert_eq!(kind(&lib, "Show"), Some(Kind::Series));
        // No year and no episode code: a plain video, named after its file (with the date left in).
        assert_eq!(kind(&lib, "IMG 4821"), Some(Kind::Video));
        assert_eq!(kind(&lib, "Screen recording 2026-11-30 at 14.22"), Some(Kind::Video));
        assert!(lib.titles().iter().find(|t| t.name == "Inception").unwrap().auto);
        // A folder marked Videos files even a film-looking name as a video; Media files everything as a film.
        lib.add_as(&[f("rec/Clip.2019.mp4")], FolderKind::Videos);
        lib.add_as(&[f("films/holiday.mp4")], FolderKind::Media);
        assert_eq!(kind(&lib, "Clip.2019"), Some(Kind::Video));
        assert_eq!(kind(&lib, "holiday"), Some(Kind::Movie));
    }

    #[test]
    fn unknown_guess_becomes_a_video_and_videos_skip_the_lookup() {
        let (mut lib, dir) = make();
        lib.add(&[touch(dir.path(), "Some.Home.Movie.2015.mkv")]);
        let t = lib.next_pending().expect("a film guess waits for TMDB");
        lib.apply_enriched(&Title { status: MatchStatus::NotFound, ..t });
        assert_eq!(lib.titles()[0].kind, Kind::Video);
        assert_eq!(lib.titles()[0].name, "Some.Home.Movie.2015");
        assert!(lib.next_pending().is_none(), "videos are never looked up");
        lib.refresh_all();
        assert!(lib.next_pending().is_none());
    }

    #[test]
    fn move_between_videos_and_movies() {
        let (mut lib, dir) = make();
        lib.add_as(&[touch(dir.path(), "Dune.2021.mkv")], FolderKind::Videos);
        let id = lib.titles()[0].id;
        lib.move_to_media(id);
        assert_eq!((lib.titles().len(), lib.titles()[0].kind, lib.titles()[0].name.as_str()), (1, Kind::Movie, "Dune"));
        assert!(lib.next_pending().is_some());
        let id = lib.titles()[0].id;
        lib.move_to_videos(id);
        assert_eq!(lib.titles()[0].kind, Kind::Video);
        assert_eq!(lib.titles()[0].tmdb_id, None);
    }

    #[test]
    fn folder_back_to_auto_restores_films() {
        let (mut lib, dir) = make();
        let folder = path_str(dir.path());
        lib.add_as(&[touch(dir.path(), "Dune.2021.mkv"), touch(dir.path(), "IMG_4821.mp4")], FolderKind::Auto);
        lib.refile_folder(&folder, FolderKind::Videos);
        assert!(lib.titles().iter().all(|t| t.kind == Kind::Video));
        lib.refile_folder(&folder, FolderKind::Auto);
        let kind = |lib: &Library, name: &str| lib.titles().iter().find(|t| t.name == name).map(|t| t.kind);
        assert_eq!(kind(&lib, "Dune"), Some(Kind::Movie));
        assert_eq!(kind(&lib, "IMG 4821"), Some(Kind::Video));
    }
}
