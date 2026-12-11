//! Where a video downloaded from a paired device goes, and under which name.
use crate::library::models::Kind;
use std::path::{Path, PathBuf};

/// `name` made safe as one file or folder name on every system: no path separators or characters
/// Windows refuses, no leading or trailing dots or spaces; "Untitled" when nothing is left.
pub fn safe_name(name: &str) -> String {
    let cleaned: String = name
        .chars()
        .map(|c| match c {
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' => ' ',
            c if c.is_control() => ' ',
            c => c,
        })
        .collect();
    let cleaned = cleaned.split_whitespace().collect::<Vec<_>>().join(" ");
    let cleaned = cleaned.trim_matches(|c: char| c == '.' || c == ' ');
    if cleaned.is_empty() { "Untitled".into() } else { cleaned.into() }
}

/// What is being downloaded: the title's kind, name and year, and the episode's season and number.
pub struct Target<'a> {
    pub kind: Kind,
    pub name: &'a str,
    pub year: Option<i32>,
    pub season: Option<i32>,
    pub episode: Option<i32>,
    /// The file name on the other device; empty when it did not send one.
    pub file: &'a str,
}

/// The download's path in `base`: films in "Name (Year)/", episodes in "Name/Season 01/", plain
/// videos straight in `base`. The other device's file name is kept (subtitles next to it match it);
/// without one, "Name (Year).mkv" or "Name S01E02.mkv".
pub fn path(base: &Path, t: &Target) -> PathBuf {
    let title = safe_name(&match (t.kind, t.year) {
        (Kind::Movie, Some(y)) => format!("{} ({y})", t.name),
        _ => t.name.to_string(),
    });
    let folder = match t.kind {
        Kind::Movie => base.join(&title),
        Kind::Series => match t.season {
            Some(s) => base.join(&title).join(format!("Season {s:02}")),
            None => base.join(&title),
        },
        Kind::Video => base.to_path_buf(),
    };
    let file = if t.file.trim().is_empty() {
        match (t.season, t.episode) {
            (Some(s), Some(e)) => format!("{title} S{s:02}E{e:02}.mkv"),
            _ => format!("{title}.mkv"),
        }
    } else {
        safe_name(t.file)
    };
    folder.join(file)
}

/// The default download folders: "Kinora/Movies" and "Kinora/Series" in the system's videos folder
/// (Linux ~/Videos, Windows Videos, Mac ~/Movies).
pub fn default_folder(series: bool) -> PathBuf {
    let videos = dirs::video_dir()
        .or_else(|| dirs::home_dir().map(|h| h.join("Videos")))
        .unwrap_or_else(|| PathBuf::from("."));
    videos.join("Kinora").join(if series { "Series" } else { "Movies" })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn target(kind: Kind, season: Option<i32>, file: &str) -> Target<'_> {
        Target { kind, name: "Who? Me: Part 2", year: Some(2020), season, episode: Some(3), file }
    }

    #[test]
    fn names_are_safe_everywhere() {
        assert_eq!(safe_name("a/b\\c:d*e?f\"g<h>i|j"), "a b c d e f g h i j");
        assert_eq!(safe_name("..  ."), "Untitled");
        assert_eq!(safe_name(" .hidden. "), "hidden");
        assert_eq!(safe_name("../../etc/passwd"), "etc passwd");
    }

    #[test]
    fn films_episodes_and_videos_get_their_folders() {
        let base = Path::new("/dl");
        assert_eq!(path(base, &target(Kind::Movie, None, "f.mkv")), Path::new("/dl/Who Me Part 2 (2020)/f.mkv"));
        assert_eq!(
            path(base, &target(Kind::Series, Some(1), "Show.S01E03.mp4")),
            Path::new("/dl/Who Me Part 2/Season 01/Show.S01E03.mp4")
        );
        assert_eq!(path(base, &target(Kind::Series, Some(1), "")), Path::new("/dl/Who Me Part 2/Season 01/Who Me Part 2 S01E03.mkv"));
        assert_eq!(path(base, &target(Kind::Video, None, "clip.mp4")), Path::new("/dl/clip.mp4"));
        // A file name from the other device never leaves its folder.
        assert_eq!(path(base, &target(Kind::Video, None, "../x.mkv")), Path::new("/dl/x.mkv"));
    }
}
