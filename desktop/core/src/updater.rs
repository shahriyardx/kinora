//! Latest GitHub release check (port of Updater.swift) plus self-install. The UI shows the dialogs:
//! failed → "Could not check for updates" / "Check your internet connection and try again." (skip when silent);
//! newer → "Kinora <tag> is available" with Install and Restart (when [`installer`] and
//! [`can_install`] allow it) or Download (opens `html_url`), and Later;
//! not newer → "You are up to date" / "Kinora <current> is the latest version." (skip when silent).
//!
//! Self-install trusts what the GitHub API says over TLS: the file must come from this repo's
//! release downloads and match the SHA-256 digest GitHub lists for the asset. An asset without a
//! digest is never installed (the user gets the release page instead).

use crate::{Result, msg};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::io::Write;
use std::path::{Path, PathBuf};
#[cfg(any(windows, target_os = "linux"))]
use std::process::Command;
#[cfg(target_os = "linux")]
use std::process::Stdio;

const API: &str = "https://api.github.com/repos/shahriyardx/kinora/releases/latest";
const DOWNLOADS: &str = "https://github.com/shahriyardx/kinora/releases/download/";

#[derive(Clone, Debug, Deserialize)]
pub struct Release {
    pub tag_name: String,
    pub html_url: String,
    pub name: Option<String>,
    #[serde(default)]
    pub assets: Vec<Asset>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Asset {
    pub name: String,
    pub browser_download_url: String,
    pub size: u64,
    /// "sha256:<hex>", filled in by GitHub for uploaded assets.
    pub digest: Option<String>,
}

/// Debug builds only: `KINORA_UPDATE_API` points the check at a test server, whose downloads
/// may then come from anywhere. Release builds always use GitHub.
fn test_api() -> Option<String> {
    if cfg!(debug_assertions) { std::env::var("KINORA_UPDATE_API").ok() } else { None }
}

pub async fn latest() -> Result<Release> {
    let resp = crate::http_client()
        .get(test_api().unwrap_or_else(|| API.into()))
        .header("Accept", "application/vnd.github+json")
        .send()
        .await?
        .error_for_status()?;
    Ok(serde_json::from_slice(&resp.bytes().await?)?)
}

/// "v1.10" is newer than "1.9.3". Missing parts count as 0, non-numbers as 0.
pub fn is_newer(tag: &str, version: &str) -> bool {
    fn parts(s: &str) -> Vec<i64> {
        s.trim_matches(['v', 'V'])
            .split('.')
            .filter(|p| !p.is_empty())
            .map(|p| p.parse().unwrap_or(0))
            .collect()
    }
    let (a, b) = (parts(tag), parts(version));
    for i in 0..a.len().max(b.len()) {
        let (x, y) = (
            a.get(i).copied().unwrap_or(0),
            b.get(i).copied().unwrap_or(0),
        );
        if x != y {
            return x > y;
        }
    }
    false
}

/// The asset this platform installs by itself, with its expected SHA-256 (lowercase hex):
/// the Linux tarball or the Windows setup, from this repo, with a digest.
pub fn installer(rel: &Release) -> Option<(Asset, String)> {
    if cfg!(target_os = "macos") {
        return None;
    }
    let wanted = |n: &str| {
        if cfg!(windows) {
            n.starts_with("kinora-") && n.ends_with("-windows-x64-setup.exe")
        } else {
            n == "kinora-linux-x86_64.tar.gz"
        }
    };
    let a = rel.assets.iter().find(|a| wanted(&a.name))?;
    let hex = a.digest.as_deref()?.strip_prefix("sha256:")?;
    let ok = hex.len() == 64
        && hex.bytes().all(|b| b.is_ascii_hexdigit())
        && (a.browser_download_url.starts_with(DOWNLOADS) || test_api().is_some());
    ok.then(|| (a.clone(), hex.to_ascii_lowercase()))
}

/// Linux: where install.sh puts the app (it ignores `KINORA_DATA_DIR`).
#[cfg(target_os = "linux")]
fn app_dir() -> Option<PathBuf> {
    Some(dirs::data_dir()?.join("kinora").join("app"))
}

/// True when this copy came from our installer, so replacing it is safe: on Linux it runs from
/// install.sh's folder, on Windows Inno Setup's uninstaller sits next to it. A distro package,
/// a dev build or an unpacked folder gets the release page instead.
pub fn can_install() -> bool {
    #[cfg(target_os = "macos")]
    return false;
    #[cfg(any(windows, target_os = "linux"))]
    let Ok(exe) = std::env::current_exe().and_then(|p| p.canonicalize()) else {
        return false;
    };
    #[cfg(windows)]
    return exe.parent().is_some_and(|d| d.join("unins000.exe").is_file());
    #[cfg(target_os = "linux")]
    app_dir()
        .and_then(|d| d.canonicalize().ok())
        .is_some_and(|d| exe.starts_with(d))
}

/// Downloads `asset` into the cache and checks its size and SHA-256. `progress(done, total)`
/// runs for every chunk. Returns the checked file.
pub async fn download(
    asset: &Asset,
    sha256: &str,
    mut progress: impl FnMut(u64, u64),
) -> Result<PathBuf> {
    let dir = crate::paths::cache_dir().join("update");
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir)?;
    let file = dir.join(crate::util::safe_file_name(&asset.name, "update"));
    let mut resp = crate::http_client()
        .get(&asset.browser_download_url)
        // The shared client's 30 s total timeout is for small API calls.
        .timeout(std::time::Duration::from_secs(30 * 60))
        .send()
        .await?
        .error_for_status()?;
    let mut out = std::fs::File::create(&file)?;
    let mut hash = Sha256::new();
    let mut done = 0u64;
    while let Some(chunk) = resp.chunk().await? {
        done += chunk.len() as u64;
        if done > asset.size {
            break;
        }
        hash.update(&chunk);
        out.write_all(&chunk)?;
        progress(done, asset.size);
    }
    out.sync_all()?;
    drop(out);
    let got: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if done != asset.size || got != sha256 {
        let _ = std::fs::remove_dir_all(&dir);
        return Err(msg("The download was damaged or changed. Nothing was installed."));
    }
    Ok(file)
}

/// Installs a file from [`download`]. Linux: unpacks the tarball and runs its install.sh (the
/// app folder is replaced; the running copy keeps its open files), then starts the new version
/// once this process has exited. Windows: starts the setup, which waits for Kinora to close,
/// installs and starts the new version. Either way the caller quits right after `Ok`.
pub fn install(file: &Path) -> Result<()> {
    #[cfg(target_os = "macos")]
    { let _ = file; Err(msg("Download the macOS disk image from GitHub to update.")) }
    #[cfg(windows)]
    {
        Command::new(file)
            .args(["/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/RELAUNCH=1"])
            .spawn()?;
        Ok(())
    }
    #[cfg(target_os = "linux")]
    {
        let dir = file.with_file_name("unpacked");
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir)?;
        run(Command::new("tar").arg("-xzf").arg(file).arg("-C").arg(&dir))?;
        let new = dir.join("kinora");
        run(Command::new("sh").arg(new.join("install.sh")).arg("--from").arg(&new))?;
        let launcher = app_dir().ok_or_else(|| msg("No data folder."))?.join("kinora");
        // A start while we still run would hand off to us and exit (single instance).
        Command::new("sh")
            .args(["-c", r#"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; exec "$2""#, "sh"])
            .arg(std::process::id().to_string())
            .arg(launcher)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()?;
        // The tarball and its unpacked copy (the update folder).
        if let Some(d) = file.parent() {
            let _ = std::fs::remove_dir_all(d);
        }
        Ok(())
    }
}

#[cfg(target_os = "linux")]
fn run(cmd: &mut Command) -> Result<()> {
    let out = cmd.stdin(Stdio::null()).output()?;
    if out.status.success() {
        return Ok(());
    }
    let err = String::from_utf8_lossy(&out.stderr);
    Err(msg(format!("The update could not be installed: {}", err.trim())))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_comparison() {
        assert!(is_newer("v1.2.1", "1.2"));
        assert!(is_newer("V1.10", "1.9.3"));
        assert!(is_newer("2", "1.99"));
        assert!(!is_newer("v1.2", "1.2.0"));
        assert!(!is_newer("1.2.0", "1.2"));
        assert!(!is_newer("v1.1", "1.2"));
        assert!(!is_newer("v1.2-beta", "1.2")); // "2-beta" is not a number → 0
        assert!(is_newer("0.2", "0"));
    }

    fn release(name: &str, url: &str, digest: Option<&str>) -> Release {
        Release {
            tag_name: "v9".into(),
            html_url: String::new(),
            name: None,
            assets: vec![Asset {
                name: name.into(),
                browser_download_url: url.into(),
                size: 1,
                digest: digest.map(Into::into),
            }],
        }
    }

    #[test]
    fn installer_needs_our_asset_url_and_digest() {
        if test_api().is_some() {
            return; // the override relaxes the URL check
        }
        let name = if cfg!(windows) { "kinora-9-windows-x64-setup.exe" } else { "kinora-linux-x86_64.tar.gz" };
        let url = format!("{DOWNLOADS}v9/{name}");
        let hex = "AB".repeat(32);
        let digest = format!("sha256:{hex}");
        if cfg!(target_os = "macos") {
            assert!(installer(&release(name, &url, Some(&digest))).is_none());
            assert!(!can_install());
            return;
        }
        let (a, sha) = installer(&release(name, &url, Some(&digest))).expect("installable");
        assert_eq!(a.name, name);
        assert_eq!(sha, "ab".repeat(32));
        assert!(installer(&release(name, &url, None)).is_none());
        assert!(installer(&release(name, &url, Some("sha256:abc"))).is_none());
        assert!(installer(&release(name, &url, Some(&format!("md5:{hex}")))).is_none());
        assert!(installer(&release(name, "https://evil.example/k.tar.gz", Some(&digest))).is_none());
        assert!(installer(&release("other.zip", &url, Some(&digest))).is_none());
    }
}
