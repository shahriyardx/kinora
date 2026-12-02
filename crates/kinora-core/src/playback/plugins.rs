//! mpv scripts in the Plugins folder (port of Plugins.swift): a `name.lua` / `name.js` file, or a folder
//! with `main.lua` / `main.js` inside. Hidden entries are skipped.

use crate::util::natural_cmp;
use std::path::Path;

#[derive(Clone, Debug, PartialEq)]
pub struct Plugin {
    pub name: String,
    pub path: String,
}

/// Plugins in `dir` (`paths::plugins_dir()`), in natural name order.
pub fn discover(dir: &Path) -> Vec<Plugin> {
    let mut out: Vec<Plugin> = std::fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| {
            let p = e.path();
            let file_name = e.file_name().to_string_lossy().into_owned();
            if file_name.starts_with('.') {
                return None;
            }
            let path = p.to_string_lossy().into_owned();
            if p.is_dir() {
                ["main.lua", "main.js"]
                    .iter()
                    .any(|m| p.join(m).exists())
                    .then_some(Plugin {
                        name: file_name,
                        path,
                    })
            } else {
                let ext = p.extension()?.to_string_lossy().to_lowercase();
                let name = p.file_stem()?.to_string_lossy().into_owned();
                (ext == "lua" || ext == "js").then_some(Plugin { name, path })
            }
        })
        .collect();
    out.sort_by(|a, b| natural_cmp(&a.name, &b.name));
    out
}

/// Paths for mpv's `scripts` option at startup (join with ':' on Linux, ';' on Windows).
pub fn enabled_paths(dir: &Path, disabled: &[String]) -> Vec<String> {
    discover(dir)
        .into_iter()
        .filter(|p| !disabled.contains(&p.name))
        .map(|p| p.path)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scans_files_and_folders() {
        let d = tempfile::tempdir().unwrap();
        let w = |rel: &str| {
            let p = d.path().join(rel);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, b"").unwrap();
        };
        w("skip10.lua");
        w("Skip2.JS");
        w("bundle/main.js");
        w("empty/readme.txt");
        w(".hidden.lua");
        w("notes.txt");
        let names: Vec<String> = discover(d.path()).into_iter().map(|p| p.name).collect();
        assert_eq!(names, ["bundle", "Skip2", "skip10"]);
        let enabled = enabled_paths(d.path(), &["Skip2".into()]);
        assert_eq!(enabled.len(), 2);
        assert!(enabled[0].ends_with("bundle") && enabled[1].ends_with("skip10.lua"));
        assert!(discover(&d.path().join("missing")).is_empty());
    }
}
