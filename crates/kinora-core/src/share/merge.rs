//! Joins the local library with the cached libraries of paired devices. Pure functions.
use crate::library::models::{Item, Kind, MatchStatus, Title};
use crate::share::export::{WireItem, WireLibrary, WireTitle};

/// A title of the joined library. `item_devices[i]` is where `title.items[i]` is
/// (None = this device); `devices` are its distinct values, this device first.
#[derive(Clone, Debug, PartialEq)]
pub struct Merged {
    pub title: Title,
    pub item_devices: Vec<Option<String>>,
    pub devices: Vec<Option<String>>,
}

/// "kinora://<peer>/<item>"
pub fn remote_path(peer: &str, item: &str) -> String {
    format!("kinora://{peer}/{item}")
}

/// The inverse of `remote_path`.
pub fn parse_remote(path: &str) -> Option<(&str, &str)> {
    let (peer, item) = path.strip_prefix("kinora://")?.split_once('/')?;
    (!peer.is_empty() && !item.is_empty()).then_some((peer, item))
}

/// Local titles first, in order. A remote title joins one with the same kind (not Video) and the
/// same TMDB ID, or, when one of them has none, the same name and year (a downloaded copy may
/// have been looked up here since); a joined movie keeps the copy it has, a joined series gains only missing
/// episodes.
pub fn merge(local: &[Title], peers: &[(String, WireLibrary)]) -> Vec<Merged> {
    let mut out: Vec<Merged> = local
        .iter()
        .map(|t| Merged {
            title: t.clone(),
            item_devices: vec![None; t.items.len()],
            devices: vec![],
        })
        .collect();
    for (peer, lib) in peers {
        for w in &lib.titles {
            let items: Vec<Item> = w.items.iter().map(|i| item(peer, i)).collect();
            let same = |m: &Merged| {
                m.title.kind == w.kind
                    && match (m.title.tmdb_id, w.tmdb_id) {
                        (Some(a), Some(b)) => a == b,
                        _ => m.title.name.eq_ignore_ascii_case(&w.name) && m.title.year == w.year,
                    }
            };
            let joined = match w.kind {
                Kind::Video => None,
                _ => out.iter().position(same),
            };
            let Some(k) = joined else {
                let n = items.len();
                out.push(Merged {
                    title: title(w, items),
                    item_devices: vec![Some(peer.clone()); n],
                    devices: vec![],
                });
                continue;
            };
            let m = &mut out[k];
            match w.kind {
                Kind::Series => {
                    // Only a full season + episode identifies an episode; anything else is kept.
                    for i in items {
                        let ep = i.season.zip(i.episode);
                        let have = |x: &Item| ep.is_some() && x.season.zip(x.episode) == ep;
                        if !m.title.items.iter().any(have) {
                            m.title.items.push(i);
                            m.item_devices.push(Some(peer.clone()));
                        }
                    }
                    sort_episodes(m);
                }
                _ if m.title.items.is_empty() => {
                    m.item_devices = vec![Some(peer.clone()); items.len()];
                    m.title.items = items;
                }
                _ => {}
            }
        }
    }
    for m in &mut out {
        for d in &m.item_devices {
            if !m.devices.contains(d) {
                m.devices.push(d.clone());
            }
        }
        m.devices.sort_by_key(|d| d.is_some()); // stable: this device first
    }
    out
}

fn sort_episodes(m: &mut Merged) {
    let key = |i: &Item| (i.season.unwrap_or(i32::MAX), i.episode.unwrap_or(i32::MAX));
    let mut pairs: Vec<_> = std::mem::take(&mut m.title.items)
        .into_iter()
        .zip(std::mem::take(&mut m.item_devices))
        .collect();
    pairs.sort_by_key(|(i, _)| key(i));
    (m.title.items, m.item_devices) = pairs.into_iter().unzip();
}

fn item(peer: &str, w: &WireItem) -> Item {
    Item {
        path: remote_path(peer, &w.id),
        season: w.season,
        episode: w.episode,
        name: w.name.clone(),
        overview: w.overview.clone(),
        still_file: w.still_file.clone(),
        position: w.position,
        duration: w.duration,
        last_played: w.last_played,
        watched: w.watched,
    }
}

fn title(w: &WireTitle, items: Vec<Item>) -> Title {
    Title {
        id: w.id,
        kind: w.kind,
        name: w.name.clone(),
        year: w.year,
        tmdb_id: w.tmdb_id,
        // Never Pending: metadata belongs to the owning device.
        status: if w.tmdb_id.is_some() {
            MatchStatus::Matched
        } else {
            MatchStatus::NotFound
        },
        overview: w.overview.clone(),
        rating: w.rating,
        genres: w.genres.clone(),
        cast: w.cast.clone(),
        poster_file: w.poster_file.clone(),
        backdrop_file: w.backdrop_file.clone(),
        items,
        auto: false,
        added: w.added,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::models::{Item, Kind};
    use crate::share::export::{self, Shared};

    fn item(path: &str, se: Option<(i32, i32)>) -> Item {
        Item {
            path: path.into(),
            season: se.map(|s| s.0),
            episode: se.map(|s| s.1),
            ..Default::default()
        }
    }
    fn title(kind: Kind, name: &str, tmdb: Option<i64>, items: Vec<Item>) -> Title {
        let mut t = Title::new(kind, name.into(), None, items);
        t.tmdb_id = tmdb;
        t
    }
    fn remote(titles: Vec<Title>) -> Vec<(String, WireLibrary)> {
        vec![("pc".to_string(), export::library(&titles, Shared::ALL))]
    }

    #[test]
    fn same_movie_keeps_the_local_copy() {
        let local = vec![title(
            Kind::Movie,
            "Film",
            Some(1),
            vec![item("/l/film.mkv", None)],
        )];
        let m = merge(
            &local,
            &remote(vec![title(
                Kind::Movie,
                "Film",
                Some(1),
                vec![item("/r/film.mkv", None)],
            )]),
        );
        assert_eq!(m.len(), 1);
        assert_eq!(m[0].title.items.len(), 1);
        assert_eq!(m[0].title.items[0].path, "/l/film.mkv");
        assert_eq!(
            (m[0].item_devices.clone(), m[0].devices.clone()),
            (vec![None], vec![None])
        );
    }

    #[test]
    fn remote_only_movie_is_appended() {
        let r = title(
            Kind::Movie,
            "Other",
            Some(5),
            vec![item("/r/other.mkv", None)],
        );
        let id = r.id;
        let m = merge(&[], &remote(vec![r]));
        assert_eq!(m.len(), 1);
        assert_eq!(m[0].title.id, id);
        assert_eq!(m[0].devices, vec![Some("pc".to_string())]);
        assert_eq!(
            m[0].title.items[0].path,
            format!("kinora://pc/{}", export::item_id("/r/other.mkv"))
        );
    }

    #[test]
    fn series_episodes_join_and_local_wins() {
        let local = vec![title(
            Kind::Series,
            "Show",
            Some(2),
            vec![item("/l/s1e1.mkv", Some((1, 1)))],
        )];
        let r = title(
            Kind::Series,
            "Show",
            Some(2),
            vec![
                item("/r/s1e1.mkv", Some((1, 1))),
                item("/r/s2e1.mkv", Some((2, 1))),
            ],
        );
        let m = merge(&local, &remote(vec![r]));
        assert_eq!(m.len(), 1);
        let codes: Vec<_> = m[0].title.items.iter().map(|i| i.code().unwrap()).collect();
        assert_eq!(codes, ["S1E1", "S2E1"]);
        assert_eq!(m[0].title.items[0].path, "/l/s1e1.mkv");
        assert_eq!(m[0].item_devices, vec![None, Some("pc".to_string())]);
        assert_eq!(m[0].devices, vec![None, Some("pc".to_string())]);
    }

    #[test]
    fn episodes_without_season_or_episode_are_never_joined() {
        let local = vec![title(
            Kind::Series,
            "Show",
            Some(2),
            vec![
                item("/l/special.mkv", None),
                item("/l/s1e1.mkv", Some((1, 1))),
            ],
        )];
        let mut partial = item("/r/s1.mkv", None);
        partial.season = Some(1);
        let r = title(
            Kind::Series,
            "Show",
            Some(2),
            vec![item("/r/extra.mkv", None), partial],
        );
        let m = merge(&local, &remote(vec![r]));
        assert_eq!(
            m[0].title.items.len(),
            4,
            "both kept next to the local ones"
        );
        let pc = Some("pc".to_string());
        assert_eq!(m[0].item_devices.iter().filter(|d| **d == pc).count(), 2);
    }

    #[test]
    fn titles_without_tmdb_join_by_name_and_year() {
        let local = vec![title(
            Kind::Movie,
            "Film",
            None,
            vec![item("/l/film.mkv", None)],
        )];
        let m = merge(
            &local,
            &remote(vec![title(
                Kind::Movie,
                "Film",
                None,
                vec![item("/r/film.mkv", None)],
            )]),
        );
        assert_eq!(m.len(), 1, "same name and year: a downloaded copy hides the other device's");
        assert_eq!(m[0].title.items[0].path, "/l/film.mkv");
        let mut other_year = title(Kind::Movie, "film", None, vec![item("/r/film.mkv", None)]);
        other_year.year = Some(1999);
        assert_eq!(merge(&local, &remote(vec![other_year])).len(), 2);
        let with_id = title(Kind::Movie, "Film", Some(3), vec![item("/r/film.mkv", None)]);
        assert_eq!(merge(&local, &remote(vec![with_id])).len(), 1, "only one has a TMDB ID");
        let mut local_id = local.clone();
        local_id[0].tmdb_id = Some(4);
        assert_eq!(merge(&local_id, &remote(vec![title(Kind::Movie, "Film", Some(3), vec![item("/r/f.mkv", None)])])).len(), 2);
        let v = title(Kind::Video, "Clip", Some(9), vec![item("/l/c.mp4", None)]);
        let m = merge(std::slice::from_ref(&v), &remote(vec![v.clone()]));
        assert_eq!(m.len(), 2, "videos never join");
    }

    #[test]
    fn remote_paths() {
        assert_eq!(parse_remote(&remote_path("pc", "ab")), Some(("pc", "ab")));
        assert_eq!(parse_remote("/home/x.mkv"), None);
        assert_eq!(parse_remote("kinora://pc"), None);
    }
}
