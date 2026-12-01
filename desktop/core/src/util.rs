use std::cmp::Ordering;

/// Finder-style order: case-insensitive, digit runs compared as numbers ("Ep 2" < "Ep 10").
pub fn natural_cmp(a: &str, b: &str) -> Ordering {
    let (mut x, mut y) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (x.peek().copied(), y.peek().copied()) {
            (None, None) => return a.cmp(b),
            (None, _) => return Ordering::Less,
            (_, None) => return Ordering::Greater,
            (Some(c), Some(d)) if c.is_ascii_digit() && d.is_ascii_digit() => {
                let n: String = std::iter::from_fn(|| x.next_if(char::is_ascii_digit)).collect();
                let m: String = std::iter::from_fn(|| y.next_if(char::is_ascii_digit)).collect();
                let (n, m) = (n.trim_start_matches('0'), m.trim_start_matches('0'));
                let o = n.len().cmp(&m.len()).then_with(|| n.cmp(m));
                if o != Ordering::Equal {
                    return o;
                }
            }
            (Some(c), Some(d)) => {
                let o = c.to_lowercase().cmp(d.to_lowercase());
                if o != Ordering::Equal {
                    return o;
                }
                x.next();
                y.next();
            }
        }
    }
}

/// 0:00, 1:05, 1:02:05.
pub fn format_time(t: f64) -> String {
    if !t.is_finite() || t < 0.0 {
        return "0:00".into();
    }
    let s = t as i64;
    let (h, m, sec) = (s / 3600, s % 3600 / 60, s % 60);
    if h > 0 {
        format!("{h}:{m:02}:{sec:02}")
    } else {
        format!("{m}:{sec:02}")
    }
}

/// Turns a name from a server or file (subtitle, image path, URL segment) into a single
/// safe file name on every platform: path separators, characters Windows forbids
/// (`: ? * " < > |`) and control characters become `-`, and names that would point elsewhere (`""`, `.`, `..`, leading dots) fall back to `fallback`.
pub fn safe_file_name(name: &str, fallback: &str) -> String {
    let cleaned: String = name
        .chars()
        .map(|c| if "/\\:?*\"<>|".contains(c) || c.is_control() { '-' } else { c })
        .collect();
    let cleaned = cleaned.trim().trim_start_matches('.').to_string();
    if cleaned.is_empty() { fallback.to_string() } else { cleaned }
}

/// What a chapter is, from its title, for the Skip Intro / Skip Credits button: "intro" (intro, opening, recap,
/// "OP1" …), "credits" (credits, ending, outro, "ED" …) or "" for anything else. "OP"/"ED" count only in
/// capitals, so a chapter named "Ed's Story" stays a normal chapter.
pub fn chapter_kind(title: &str) -> &'static str {
    let words: Vec<&str> = title.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).collect();
    let has = |names: &[&str], short: &str| {
        words.iter().any(|w| {
            names.contains(&w.to_lowercase().as_str())
                || w.trim_end_matches(|c: char| c.is_ascii_digit()) == short
        })
    };
    if has(&["intro", "opening", "recap", "previously"], "OP") {
        "intro"
    } else if has(&["credits", "ending", "outro", "endcredits"], "ED") {
        "credits"
    } else {
        ""
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chapter_kinds() {
        for t in ["Intro", "Opening", "OP", "OP1", "Opening Song", "Recap", "Previously on…", "intro"] {
            assert_eq!(chapter_kind(t), "intro", "{t}");
        }
        for t in ["Credits", "End Credits", "Ending", "ED", "ED2 - Song", "Outro"] {
            assert_eq!(chapter_kind(t), "credits", "{t}");
        }
        for t in ["", "Chapter 1", "Ed's Story", "Operation", "Introduction to Algebra", "The End", "Episode"] {
            assert_eq!(chapter_kind(t), "", "{t}");
        }
    }

    #[test]
    fn time_formatting() {
        assert_eq!(format_time(0.0), "0:00");
        assert_eq!(format_time(65.0), "1:05");
        assert_eq!(format_time(3725.0), "1:02:05");
        assert_eq!(format_time(f64::NAN), "0:00");
    }

    #[test]
    fn natural_order() {
        let mut v = vec!["Ep 10.mkv", "ep 2.mkv", "Ep 1.mkv", "Alpha.mkv"];
        v.sort_by(|a, b| natural_cmp(a, b));
        assert_eq!(v, ["Alpha.mkv", "Ep 1.mkv", "ep 2.mkv", "Ep 10.mkv"]);
    }

    #[test]
    fn safe_file_name_stays_in_folder() {
        assert_eq!(safe_file_name("a/b", "x"), "a-b");
        assert_eq!(safe_file_name("..\\..\\evil.srt", "x"), "-..-evil.srt");
        assert_eq!(safe_file_name("../../etc/passwd", "x"), "-..-etc-passwd");
        assert_eq!(safe_file_name("..", "x"), "x");
        assert_eq!(safe_file_name("", "x"), "x");
        assert_eq!(safe_file_name("C:evil", "x"), "C-evil");
        assert_eq!(safe_file_name("What? *\"Now\" <1|2>", "x"), "What- --Now- -1-2-");
    }
}
