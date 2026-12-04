//! mpv scripts in the Plugins folder (port of Plugins.swift): a `name.lua` / `name.js` file, or a folder
//! with `main.lua` / `main.js` inside. Hidden entries are skipped. A folder may describe itself in
//! `plugin.json` (see `Manifest`).

use crate::util::natural_cmp;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq)]
pub struct Plugin {
    /// File stem or folder name; also mpv's script name, so `mp.options` reads `<name>-<key>` options.
    pub name: String,
    pub path: String,
    pub manifest: Manifest,
}

/// `plugin.json` in a plugin folder. Every field is optional.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Manifest {
    pub title: String,
    pub version: String,
    pub author: String,
    pub description: String,
    /// Shown in Settings → Plugins; the values reach the script as `script-opts`.
    pub options: Vec<PluginOption>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct PluginOption {
    pub key: String,
    pub label: String,
    /// "text", "number" or "bool" (values "yes" / "no", as `mp.options` reads them).
    #[serde(rename = "type")]
    pub kind: String,
    pub default: String,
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
                    .then(|| Plugin {
                        name: file_name,
                        manifest: crate::load_json(&p.join("plugin.json")),
                        path,
                    })
            } else {
                let ext = p.extension()?.to_string_lossy().to_lowercase();
                let name = p.file_stem()?.to_string_lossy().into_owned();
                (ext == "lua" || ext == "js").then_some(Plugin { name, path, manifest: Manifest::default() })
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

/// mpv's `script-opts` for the options set in Settings ({plugin: {key: value}}): `<plugin>-<key>=<value>`
/// pairs, each value length-quoted (`%n%`) so commas and brackets in it survive.
pub fn script_opts(options: &BTreeMap<String, BTreeMap<String, String>>) -> String {
    options
        .iter()
        .flat_map(|(plugin, opts)| opts.iter().map(move |(k, v)| format!("{plugin}-{k}=%{}%{v}", v.len())))
        .collect::<Vec<_>>()
        .join(",")
}

fn is_script(p: &Path) -> bool {
    p.is_file() && p.extension().is_some_and(|e| e.eq_ignore_ascii_case("lua") || e.eq_ignore_ascii_case("js"))
}

fn is_bundle(p: &Path) -> bool {
    p.is_dir() && ["main.lua", "main.js"].iter().any(|m| p.join(m).is_file())
}

fn copy_dir(from: &Path, to: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(to)?;
    for e in std::fs::read_dir(from)? {
        let e = e?;
        let dest = to.join(e.file_name());
        if e.file_type()?.is_dir() {
            copy_dir(&e.path(), &dest)?;
        } else {
            std::fs::copy(e.path(), dest)?;
        }
    }
    Ok(())
}

/// Copies a plugin into `dir`: a `.lua` / `.js` file, a folder with `main.lua` / `main.js`, or a
/// `.zip` of either (with the files at its top or inside one folder). A plugin of the same name is
/// replaced. Returns the plugin's name.
pub fn install(src: &Path, dir: &Path) -> crate::Result<String> {
    let bad = || crate::Error::Message("Not a plugin: choose a .lua or .js file, a folder with main.lua or main.js, or a .zip of one.".into());
    std::fs::create_dir_all(dir)?;
    let is_zip = src.is_file() && src.extension().is_some_and(|e| e.eq_ignore_ascii_case("zip"));
    // A hidden folder, so discovery skips it while it is being filled; named after the source so
    // several installs can run at once.
    let tmp = dir.join(format!(".installing-{}", src.file_name().unwrap_or_default().to_string_lossy()));
    let _ = std::fs::remove_dir_all(&tmp);
    let (from, name): (PathBuf, String) = if is_zip {
        let file = std::fs::File::open(src)?;
        let mut zip = zip::ZipArchive::new(file).map_err(|e| crate::Error::Message(format!("Could not open the zip: {e}")))?;
        // `extract` refuses entries that would land outside `tmp`.
        zip.extract(&tmp).map_err(|e| crate::Error::Message(format!("Could not unpack the zip: {e}")))?;
        let stem = src.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
        let entries: Vec<PathBuf> = std::fs::read_dir(&tmp)?
            .flatten()
            .map(|e| e.path())
            .filter(|p| !p.file_name().is_some_and(|n| n.to_string_lossy().starts_with('.') || n == "__MACOSX"))
            .collect();
        match entries.as_slice() {
            _ if is_bundle(&tmp) => (tmp.clone(), stem),
            [one] if is_bundle(one) || is_script(one) => (one.clone(), one.file_name().unwrap().to_string_lossy().into_owned()),
            _ => {
                let _ = std::fs::remove_dir_all(&tmp);
                return Err(bad());
            }
        }
    } else if is_script(src) || is_bundle(src) {
        (src.to_path_buf(), src.file_name().ok_or_else(bad)?.to_string_lossy().into_owned())
    } else {
        return Err(bad());
    };
    let dest = dir.join(&name);
    if dest.is_dir() {
        std::fs::remove_dir_all(&dest)?;
    } else if dest.exists() {
        std::fs::remove_file(&dest)?;
    }
    let done = if from.is_dir() { copy_dir(&from, &dest) } else { std::fs::copy(&from, &dest).map(|_| ()) };
    let _ = std::fs::remove_dir_all(&tmp);
    done?;
    Ok(discover(dir).into_iter().find(|p| Path::new(&p.path) == dest).map_or(name, |p| p.name))
}

/// Deletes the plugin `name` from `dir` (its file, or its folder with any data the plugin saved there).
pub fn remove(dir: &Path, name: &str) -> crate::Result<()> {
    let p = discover(dir)
        .into_iter()
        .find(|p| p.name == name)
        .ok_or_else(|| crate::Error::Message(format!("{name} is not installed.")))?;
    let path = Path::new(&p.path);
    if path.is_dir() { std::fs::remove_dir_all(path)? } else { std::fs::remove_file(path)? }
    Ok(())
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
        std::fs::write(d.path().join("bundle/plugin.json"), r#"{"title":"Bundle","options":[{"key":"n","type":"number","default":"3"}]}"#).unwrap();
        w("empty/readme.txt");
        w(".hidden.lua");
        w("notes.txt");
        let names: Vec<String> = discover(d.path()).into_iter().map(|p| p.name).collect();
        assert_eq!(names, ["bundle", "Skip2", "skip10"]);
        let found = discover(d.path());
        assert_eq!(found[0].manifest.title, "Bundle");
        assert_eq!(found[0].manifest.options[0].kind, "number");
        assert_eq!(found[1].manifest, Manifest::default());
        let enabled = enabled_paths(d.path(), &["Skip2".into()]);
        assert_eq!(enabled.len(), 2);
        assert!(enabled[0].ends_with("bundle") && enabled[1].ends_with("skip10.lua"));
        assert!(discover(&d.path().join("missing")).is_empty());
    }

    #[test]
    fn installs_files_folders_and_zips() {
        use std::io::Write;
        let src = tempfile::tempdir().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let plugins = dir.path().join("Plugins");
        let s = src.path();
        std::fs::write(s.join("one.lua"), b"--").unwrap();
        std::fs::create_dir_all(s.join("two")).unwrap();
        std::fs::write(s.join("two/main.js"), b"//").unwrap();
        let zip_of = |name: &str, files: &[&str]| {
            let path = s.join(name);
            let mut z = zip::ZipWriter::new(std::fs::File::create(&path).unwrap());
            for f in files {
                z.start_file(*f, zip::write::SimpleFileOptions::default()).unwrap();
                z.write_all(b"--").unwrap();
            }
            z.finish().unwrap();
            path
        };
        assert_eq!(install(&s.join("one.lua"), &plugins).unwrap(), "one");
        assert_eq!(install(&s.join("two"), &plugins).unwrap(), "two");
        assert_eq!(install(&zip_of("three.zip", &["main.lua", "plugin.json"]), &plugins).unwrap(), "three");
        assert_eq!(install(&zip_of("dl.zip", &["four/main.lua", "__MACOSX/x"]), &plugins).unwrap(), "four");
        assert_eq!(install(&zip_of("five.zip", &["five.lua"]), &plugins).unwrap(), "five");
        assert_eq!(install(&s.join("one.lua"), &plugins).unwrap(), "one"); // replacing is fine
        assert!(install(&zip_of("junk.zip", &["a.txt", "b.txt"]), &plugins).is_err());
        assert!(install(&s.join("missing.lua"), &plugins).is_err());
        let names: Vec<String> = discover(&plugins).into_iter().map(|p| p.name).collect();
        assert_eq!(names, ["five", "four", "one", "three", "two"]);
        remove(&plugins, "one").unwrap();
        remove(&plugins, "two").unwrap();
        assert!(remove(&plugins, "two").is_err());
        let names: Vec<String> = discover(&plugins).into_iter().map(|p| p.name).collect();
        assert_eq!(names, ["five", "four", "three"]);
        assert!(std::fs::read_dir(&plugins).unwrap().flatten().all(|e| !e.file_name().to_string_lossy().starts_with(".installing")));
    }

    #[test]
    fn script_opts_quote_values() {
        let mut o = BTreeMap::new();
        o.insert("sleep-timer".to_string(), BTreeMap::from([("minutes".to_string(), "15,30".to_string())]));
        o.insert("skip-black".to_string(), BTreeMap::from([("speed".to_string(), "8".to_string())]));
        assert_eq!(script_opts(&o), "skip-black-speed=%1%8,sleep-timer-minutes=%5%15,30");
        assert_eq!(script_opts(&BTreeMap::new()), "");
    }
}
