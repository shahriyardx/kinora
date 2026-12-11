//! Where a video downloaded from a paired device goes, and under which name.
use crate::library::models::Kind;
use crate::metadata::parser::is_video;
use std::path::{Path, PathBuf};

/// Subtitle files served and downloaded next to a video.
pub const SUBTITLE_EXTENSIONS: [&str; 5] = ["srt", "ass", "ssa", "vtt", "sub"];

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
    if cleaned.is_empty() {
        return "Untitled".into();
    }
    // Names Windows keeps for devices (CON, NUL.srt, com1.mkv) cannot be files there.
    let stem = cleaned.split('.').next().unwrap_or_default().to_ascii_uppercase();
    let device = ["CON", "PRN", "AUX", "NUL"].contains(&stem.as_str())
        || (stem.len() == 4
            && (stem.starts_with("COM") || stem.starts_with("LPT"))
            && stem.as_bytes()[3].is_ascii_digit());
    if device { format!("_{cleaned}") } else { cleaned.into() }
}

/// A subtitle's file name from the other device made safe; None unless it is a subtitle file
/// (the other device names it, so it could be anything else: a program, a shortcut).
pub fn subtitle_name(name: &str) -> Option<String> {
    let name = safe_name(name);
    let ext = Path::new(&name).extension()?.to_str()?;
    SUBTITLE_EXTENSIONS.iter().any(|s| ext.eq_ignore_ascii_case(s)).then_some(name)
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
/// videos straight in `base`. The other device's file name is kept when it is a video file
/// (subtitles next to it then match it); otherwise "Name (Year).mkv" or "Name S01E02.mkv".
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
    let file = Some(safe_name(t.file))
        .filter(|f| !t.file.trim().is_empty() && is_video(Path::new(f)))
        .unwrap_or_else(|| match (t.season, t.episode) {
            (Some(s), Some(e)) => format!("{title} S{s:02}E{e:02}.mkv"),
            _ => format!("{title}.mkv"),
        });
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
        assert_eq!(safe_name("NUL.srt"), "_NUL.srt");
        assert_eq!(safe_name("com1.mkv"), "_com1.mkv");
        assert_eq!(safe_name("Console.mkv"), "Console.mkv");
    }

    #[test]
    fn only_videos_and_subtitles_keep_their_names() {
        let base = Path::new("/dl");
        assert_eq!(path(base, &target(Kind::Movie, None, "setup.exe")), Path::new("/dl/Who Me Part 2 (2020)/Who Me Part 2 (2020).mkv"));
        assert_eq!(path(base, &target(Kind::Video, None, "run.desktop")), Path::new("/dl/Who Me Part 2.mkv"));
        assert_eq!(subtitle_name("Film.en.SRT").as_deref(), Some("Film.en.SRT"));
        assert_eq!(subtitle_name("Film.lnk"), None);
        assert_eq!(subtitle_name("desktop.ini"), None);
        assert_eq!(subtitle_name("../Film.srt").as_deref(), Some("Film.srt"));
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
