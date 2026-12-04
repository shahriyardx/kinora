//! The plugin store: a catalogue of plugins (`index.json`) published with the `plugins` release of
//! this repo by `.github/workflows/plugins.yml` (see `plugins/build-store.py`). Every listing
//! carries the SHA-256 of its zip; a download that does not match is never installed.

use crate::{Result, msg};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::path::Path;

const INDEX: &str = "https://github.com/shahriyardx/kinora/releases/download/plugins/index.json";
/// Plugins are scripts and a few data files; anything bigger is not one.
const MAX_ZIP: usize = 20 * 1024 * 1024;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Listing {
    /// The plugin's folder name once installed (its id).
    pub name: String,
    pub title: String,
    pub version: String,
    pub author: String,
    pub description: String,
    /// Where the plugin's source lives, for people who want to read it first.
    pub homepage: String,
    /// The plugin as a .zip.
    pub url: String,
    /// SHA-256 of the zip, lowercase hex.
    pub sha256: String,
}

#[derive(Deserialize)]
struct Index {
    plugins: Vec<Listing>,
}

/// Debug builds only: `KINORA_PLUGIN_INDEX` points the store at a test server.
fn index_url() -> String {
    let test = if cfg!(debug_assertions) { std::env::var("KINORA_PLUGIN_INDEX").ok() } else { None };
    test.unwrap_or_else(|| INDEX.into())
}

pub async fn catalogue() -> Result<Vec<Listing>> {
    let resp = crate::http_client().get(index_url()).send().await?.error_for_status()?;
    Ok(serde_json::from_slice::<Index>(&resp.bytes().await?)?.plugins)
}

/// Downloads the listing's zip and installs it into `dir` (`paths::plugins_dir()`). Returns the
/// installed plugin's name.
pub async fn get(l: &Listing, dir: &Path) -> Result<String> {
    let resp = crate::http_client().get(&l.url).send().await?.error_for_status()?;
    if resp.content_length().is_some_and(|n| n as usize > MAX_ZIP) {
        return Err(msg(format!("{} is too large to be a plugin.", l.title)));
    }
    let bytes = resp.bytes().await?;
    install_zip(l, &bytes, dir)
}

/// Checks the size and SHA-256 of a downloaded zip, then installs it.
pub fn install_zip(l: &Listing, zip: &[u8], dir: &Path) -> Result<String> {
    if zip.len() > MAX_ZIP {
        return Err(msg(format!("{} is too large to be a plugin.", l.title)));
    }
    let hash: String = Sha256::digest(zip).iter().map(|b| format!("{b:02x}")).collect();
    if l.sha256.len() != 64 || hash != l.sha256.to_ascii_lowercase() {
        return Err(msg(format!("{} did not match the store's checksum, so it was not installed.", l.title)));
    }
    // Hidden, so plugin discovery skips it; one per plugin, so several downloads can install at once.
    // `install` names the plugin from the zip's contents.
    std::fs::create_dir_all(dir)?;
    let file = dir.join(format!(".download-{}.zip", crate::util::safe_file_name(&l.name, "plugin")));
    std::fs::write(&file, zip)?;
    let r = crate::playback::plugins::install(&file, dir);
    let _ = std::fs::remove_file(&file);
    r
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn installs_only_matching_zips() {
        let mut buf = std::io::Cursor::new(Vec::new());
        let mut z = zip::ZipWriter::new(&mut buf);
        z.start_file("hello/main.lua", zip::write::SimpleFileOptions::default()).unwrap();
        z.write_all(b"-- hi").unwrap();
        z.finish().unwrap();
        let bytes = buf.into_inner();
        let sha: String = Sha256::digest(&bytes).iter().map(|b| format!("{b:02x}")).collect();

        let dir = tempfile::tempdir().unwrap();
        let plugins = dir.path().join("Plugins");
        let good = Listing { name: "hello".into(), title: "Hello".into(), sha256: sha.to_uppercase(), ..Default::default() };
        assert_eq!(install_zip(&good, &bytes, &plugins).unwrap(), "hello");
        assert!(plugins.join("hello/main.lua").is_file());
        assert!(!plugins.join(".download-hello.zip").exists());

        let bad = Listing { sha256: "0".repeat(64), ..good.clone() };
        assert!(install_zip(&bad, &bytes, &plugins).unwrap_err().to_string().contains("checksum"));
        let empty = Listing { sha256: String::new(), ..good };
        assert!(install_zip(&empty, &bytes, &plugins).is_err());

        // Several at once (the store installs in parallel): each uses its own temporary files.
        let zips: Vec<(Listing, Vec<u8>)> = ["a", "b", "c", "d"]
            .iter()
            .map(|n| {
                let mut buf = std::io::Cursor::new(Vec::new());
                let mut z = zip::ZipWriter::new(&mut buf);
                z.start_file(format!("{n}/main.lua"), zip::write::SimpleFileOptions::default()).unwrap();
                z.write_all(&vec![b'-'; 200_000]).unwrap();
                z.finish().unwrap();
                let bytes = buf.into_inner();
                let sha = Sha256::digest(&bytes).iter().map(|b| format!("{b:02x}")).collect();
                (Listing { name: n.to_string(), title: n.to_string(), sha256: sha, ..Default::default() }, bytes)
            })
            .collect();
        std::thread::scope(|s| {
            for (l, bytes) in &zips {
                let plugins = &plugins;
                s.spawn(move || assert_eq!(install_zip(l, bytes, plugins).unwrap(), l.name));
            }
        });
        for n in ["a", "b", "c", "d"] {
            assert!(plugins.join(n).join("main.lua").is_file());
        }

        let index: Index = serde_json::from_str(r#"{"plugins":[{"name":"a","title":"A","extra":1}]}"#).unwrap();
        assert_eq!(index.plugins[0].name, "a");
    }
}
