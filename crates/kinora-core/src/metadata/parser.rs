//! Guesses title, year, season and episode from a file name (port of FilenameParser.swift).

use crate::library::models::Kind;
use regex::Regex;
use std::path::Path;
use std::sync::LazyLock;

pub const VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "mp4", "m4v", "avi", "mov", "wmv", "flv", "webm", "ts", "m2ts", "mpg", "mpeg", "ogv",
    "3gp", "vob",
];

#[derive(Clone, Debug, PartialEq)]
pub struct Parsed {
    pub name: String,
    pub year: Option<i32>,
    pub season: Option<i32>,
    pub episode: Option<i32>,
}

impl Parsed {
    pub fn kind(&self) -> Kind {
        if self.season.is_some() {
            Kind::Series
        } else {
            Kind::Movie
        }
    }
}

static EPISODE: LazyLock<[Regex; 2]> = LazyLock::new(|| {
    [
        Regex::new(r"(?i)\bS(\d{1,2})[ ]?E(\d{1,3})\b").unwrap(),
        Regex::new(r"(?i)\b(\d{1,2})x(\d{2,3})\b").unwrap(),
    ]
});
static YEAR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\b(19|20)\d{2}\b").unwrap());
static JUNK: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\b(480p|576p|720p|1080p|1440p|2160p|4k|uhd|bluray|blu-ray|brrip|bdrip|web-?dl|web-?rip|hdrip|dvdrip|hdtv|x26[45]|h26[45]|hevc|remux|hdr10?\+?|dv|extended|unrated|proper|repack)\b").unwrap()
});
static BRACKETS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\[[^\]]*\]").unwrap());
static SEPARATORS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[._]").unwrap());
static PUNCT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[()\-]").unwrap());

pub fn is_video(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| VIDEO_EXTENSIONS.contains(&e.to_lowercase().as_str()))
}

pub fn parse(path: &Path) -> Parsed {
    let stem = path
        .file_stem()
        .map(|s| s.to_string_lossy())
        .unwrap_or_default();
    let base = BRACKETS.replace_all(&stem, " ");
    let base = SEPARATORS.replace_all(&base, " ").into_owned();

    for re in EPISODE.iter() {
        if let Some(c) = re.captures(&base)
            && let (Ok(s), Ok(e)) = (c[1].parse(), c[2].parse())
        {
            let mut name = clean(&base[..c.get(0).unwrap().start()]);
            if name.is_empty() {
                name = folder_name(path);
            }
            let (name, year) = split_year(&name);
            return Parsed {
                name,
                year,
                season: Some(s),
                episode: Some(e),
            };
        }
    }
    // Movie: the year is the last 4-digit year before the quality tags ("Blade Runner 2049 2017 2160p").
    let head = &base[..JUNK.find(&base).map_or(base.len(), |m| m.start())];
    let mut cut = head.len();
    let mut year = None;
    if let Some(m) = YEAR.find_iter(head).filter(|m| m.start() > 0).last() {
        cut = m.start();
        year = m.as_str().parse().ok();
    }
    let mut name = clean(&base[..cut]);
    if name.is_empty() {
        name = clean(&base);
    }
    Parsed {
        name,
        year,
        season: None,
        episode: None,
    }
}

/// Show name from the folder, skipping a "Season N" folder.
fn folder_name(path: &Path) -> String {
    let mut dir = path.parent();
    let last = |d: Option<&Path>| {
        d.and_then(|d| d.file_name())
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default()
    };
    if last(dir).to_lowercase().starts_with("season") {
        dir = dir.and_then(Path::parent);
    }
    clean(&SEPARATORS.replace_all(&last(dir), " "))
}

fn split_year(s: &str) -> (String, Option<i32>) {
    match YEAR.find_iter(s).last() {
        Some(m) if m.start() > 0 => (
            clean(&format!("{}{}", &s[..m.start()], &s[m.end()..])),
            m.as_str().parse().ok(),
        ),
        _ => (s.to_string(), None),
    }
}

fn clean(s: &str) -> String {
    PUNCT
        .replace_all(s, " ")
        .split(' ')
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses() {
        type Case<'a> = (&'a str, &'a str, Option<i32>, Option<i32>, Option<i32>);
        let cases: [Case; 6] = [
            (
                "Blade.Runner.2049.2017.2160p.UHD.BluRay.x265.mkv",
                "Blade Runner 2049",
                Some(2017),
                None,
                None,
            ),
            (
                "The Matrix (1999) 1080p.mp4",
                "The Matrix",
                Some(1999),
                None,
                None,
            ),
            (
                "Dune.Part.Two.1080p.WEB-DL.mkv",
                "Dune Part Two",
                None,
                None,
                None,
            ),
            (
                "Breaking.Bad.S02E05.720p.mkv",
                "Breaking Bad",
                None,
                Some(2),
                Some(5),
            ),
            (
                "Planet Earth 2006 - 1x03 - Jungles.avi",
                "Planet Earth",
                Some(2006),
                Some(1),
                Some(3),
            ),
            (
                "[Group] Some_Show_S01E10 [1080p].mkv",
                "Some Show",
                None,
                Some(1),
                Some(10),
            ),
        ];
        for (file, name, year, season, episode) in cases {
            let p = parse(Path::new(&format!("/m/{file}")));
            assert_eq!(
                p,
                Parsed {
                    name: name.into(),
                    year,
                    season,
                    episode
                },
                "{file}"
            );
        }
    }

    #[test]
    fn episode_name_falls_back_to_folder() {
        let p = parse(Path::new("/tv/The Wire/Season 3/S03E04.mkv"));
        assert_eq!(p.name, "The Wire");
        assert_eq!(p.season, Some(3));
        assert_eq!(p.kind(), Kind::Series);
    }

    #[test]
    fn video_extensions() {
        assert!(is_video(Path::new("/a/B.MKV")));
        assert!(!is_video(Path::new("/a/b.srt")));
    }
}
