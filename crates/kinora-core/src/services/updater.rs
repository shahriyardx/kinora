//! Latest GitHub release check (port of Updater.swift) plus self-install. The UI shows the dialogs:
//! failed → "Could not check for updates" / "Check your internet connection and try again." or the reason, e.g. [`RATE_LIMITED`] (skip when silent);
//! newer → "Kinora <tag> is available" with Install and Restart (when [`installer`] and
//! [`can_install`] allow it) or Download (opens `html_url`), and Later;
//! not newer → "You are up to date" / "Kinora <current> is the latest version." (skip when silent).
//!
//! The check reads `latest.json` from the latest release's downloads (made by
//! `packaging/release-manifest.sh` from GitHub's own asset list): release downloads are not
//! rate-limited like GitHub's API, which allows 60 unauthenticated requests per hour per address.
//! Releases without that file fall back to the API.
//!
//! Self-install trusts what GitHub serves over TLS: the file must come from this repo's release
//! downloads and match the SHA-256 digest listed for the asset. An asset without a digest is
//! never installed (the user gets the release page instead).

use crate::{Result, msg};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::io::Write;
use std::path::{Path, PathBuf};
#[cfg(any(windows, target_os = "linux", target_os = "macos"))]
use std::process::Command;
#[cfg(any(target_os = "linux", target_os = "macos"))]
use std::process::Stdio;

const API: &str = "https://api.github.com/repos/shahriyardx/kinora/releases/latest";
const MANIFEST: &str = "https://github.com/shahriyardx/kinora/releases/latest/download/latest.json";
const RELEASES: &str = "https://github.com/shahriyardx/kinora/releases/tag/";
/// Shown when GitHub's API refuses because too many checks came from this network address.
pub const RATE_LIMITED: &str = "GitHub is limiting update checks right now. Try again in an hour.";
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

/// `latest.json`: `{"tag": "v0.0.9", "assets": [{"name", "size", "sha256"}]}`.
#[derive(Debug, Deserialize)]
struct Manifest {
    tag: String,
    assets: Vec<ManifestAsset>,
}

#[derive(Debug, Deserialize)]
struct ManifestAsset {
    name: String,
    size: u64,
    sha256: String,
}

/// The manifest as a [`Release`]; None when the tag or a name could leave the release's URLs.
fn from_manifest(m: Manifest) -> Option<Release> {
    let plain = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c));
    if !m.tag.starts_with('v') || !plain(&m.tag) || !m.assets.iter().all(|a| plain(&a.name)) {
        return None;
    }
    let assets = m
        .assets
        .into_iter()
        .map(|a| Asset {
            browser_download_url: format!("{DOWNLOADS}{}/{}", m.tag, a.name),
            digest: (!a.sha256.is_empty()).then(|| format!("sha256:{}", a.sha256)),
            name: a.name,
            size: a.size,
        })
        .collect();
    Some(Release { html_url: format!("{RELEASES}{}", m.tag), tag_name: m.tag, name: None, assets })
}

/// GitHub's API answers 429, or 403 with no requests left, when this address asked too often.
fn rate_limited(status: u16, remaining: Option<&str>) -> bool {
    status == 429 || (status == 403 && remaining == Some("0"))
}

pub async fn latest() -> Result<Release> {
    if let Some(api) = test_api() {
        return from_api(&api).await;
    }
    match from_manifest_url().await {
        Ok(r) => Ok(r),
        Err(crate::Error::Offline) => Err(crate::Error::Offline),
        // Releases before 0.0.9 have no latest.json.
        Err(_) => from_api(API).await,
    }
}

async fn from_manifest_url() -> Result<Release> {
    let resp = crate::http_client().get(MANIFEST).send().await?.error_for_status()?;
    let m: Manifest = serde_json::from_slice(&resp.bytes().await?)?;
    from_manifest(m).ok_or_else(|| msg("The update information is not valid."))
}

async fn from_api(url: &str) -> Result<Release> {
    let resp = crate::http_client()
        .get(url)
        .header("Accept", "application/vnd.github+json")
        .send()
        .await?;
    let remaining = resp.headers().get("x-ratelimit-remaining").and_then(|v| v.to_str().ok());
    if rate_limited(resp.status().as_u16(), remaining) {
        return Err(msg(RATE_LIMITED));
    }
    let resp = resp.error_for_status()?;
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
/// the Linux tarball, the Windows setup or the Mac disk image, from this repo, with a digest.
pub fn installer(rel: &Release) -> Option<(Asset, String)> {
    let wanted = |n: &str| {
        if cfg!(windows) {
            n.starts_with("kinora-") && n.ends_with("-windows-x64-setup.exe")
        } else if cfg!(target_os = "macos") {
            n.starts_with("kinora-") && n.ends_with("-macos-arm64.dmg")
        } else {
            n == format!("kinora-linux-{}.tar.gz", std::env::consts::ARCH)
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

/// macOS: the `.app` folder a binary at `…/Kinora.app/Contents/MacOS/Kinora` runs from. None for a dev
/// build, a copy running from the disk image (`/Volumes`) or one macOS moved to a random place
/// (App Translocation): replacing those would update nothing the user keeps.
#[cfg(any(target_os = "macos", test))]
fn app_bundle(exe: &Path) -> Option<PathBuf> {
    let p = exe.to_string_lossy();
    if p.starts_with("/Volumes/") || p.contains("/AppTranslocation/") {
        return None;
    }
    exe.ancestors().find(|a| a.extension().is_some_and(|e| e == "app")).map(Path::to_path_buf)
}

/// True when this copy came from our installer, so replacing it is safe: on Linux it runs from
/// install.sh's folder, on Windows Inno Setup's uninstaller sits next to it, on a Mac it is a
/// writable `.app` (normally in Applications). A distro package, a dev build or an unpacked
/// folder gets the release page instead.
pub fn can_install() -> bool {
    #[cfg(target_os = "macos")]
    return std::env::current_exe()
        .and_then(|p| p.canonicalize())
        .ok()
        .and_then(|exe| app_bundle(&exe))
        .and_then(|app| app.parent().map(Path::to_path_buf))
        .is_some_and(|dir| {
            let probe = dir.join(".kinora-write-test");
            let ok = std::fs::File::create(&probe).is_ok();
            let _ = std::fs::remove_file(&probe);
            ok
        });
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
/// installs and starts the new version. macOS: copies the app out of the disk image and swaps it in
/// once this process has exited. Either way the caller quits right after `Ok`.
pub fn install(file: &Path) -> Result<()> {
    #[cfg(target_os = "macos")]
    {
        let exe = std::env::current_exe()?.canonicalize()?;
        let app = app_bundle(&exe).ok_or_else(|| msg("Kinora is not running from an app folder."))?;
        let mount = file.with_file_name("mount");
        std::fs::create_dir_all(&mount)?;
        run(Command::new("hdiutil")
            .args(["attach", "-nobrowse", "-readonly", "-quiet", "-mountpoint"])
            .arg(&mount)
            .arg(file))?;
        // Copy beside the running app (same volume, so the swap below is a rename) and check its signature.
        let staged = app.with_extension("app.update");
        let _ = std::fs::remove_dir_all(&staged);
        let copied = run(Command::new("ditto").arg(mount.join("Kinora.app")).arg(&staged)).and_then(|()| {
            run(Command::new("codesign").args(["--verify", "--deep", "--strict"]).arg(&staged))
        });
        let _ = run(Command::new("hdiutil").args(["detach", "-quiet", "-force"]).arg(&mount));
        if let Err(e) = copied {
            let _ = std::fs::remove_dir_all(&staged);
            return Err(e);
        }
        // After we exit: keep the old app until the new one is in place, then start it.
        Command::new("sh")
            .args([
                "-c",
                r#"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
mv "$2" "$2.old" && { mv "$3" "$2" || { mv "$2.old" "$2"; exit 1; }; } && rm -rf "$2.old"
open "$2""#,
                "sh",
            ])
            .arg(std::process::id().to_string())
            .arg(&app)
            .arg(&staged)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()?;
        if let Some(d) = file.parent() {
            let _ = std::fs::remove_dir_all(d);
        }
        Ok(())
    }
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

#[cfg(any(target_os = "linux", target_os = "macos"))]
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

    #[test]
    fn finds_the_app_folder_to_replace() {
        let app = |p: &str| app_bundle(Path::new(p));
        assert_eq!(app("/Applications/Kinora.app/Contents/MacOS/Kinora"), Some("/Applications/Kinora.app".into()));
        assert_eq!(app("/Users/me/Applications/Kinora.app/Contents/MacOS/Kinora"), Some("/Users/me/Applications/Kinora.app".into()));
        assert_eq!(app("/Volumes/Kinora/Kinora.app/Contents/MacOS/Kinora"), None);
        assert_eq!(app("/private/var/folders/x/AppTranslocation/ABC/d/Kinora.app/Contents/MacOS/Kinora"), None);
        assert_eq!(app("/Users/me/kinora/desktop/target/release/kinora"), None);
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
    fn manifest_becomes_a_release_the_installer_accepts() {
        if test_api().is_some() {
            return;
        }
        let name = if cfg!(windows) {
            "kinora-9-windows-x64-setup.exe".to_string()
        } else if cfg!(target_os = "macos") {
            "kinora-9-macos-arm64.dmg".to_string()
        } else {
            format!("kinora-linux-{}.tar.gz", std::env::consts::ARCH)
        };
        let json = format!(r#"{{"tag": "v0.0.9", "assets": [{{"name": "{name}", "size": 5, "sha256": "{}"}}]}}"#, "ab".repeat(32));
        let rel = from_manifest(serde_json::from_str(&json).unwrap()).unwrap();
        assert_eq!(rel.tag_name, "v0.0.9");
        assert_eq!(rel.html_url, "https://github.com/shahriyardx/kinora/releases/tag/v0.0.9");
        let (a, sha) = installer(&rel).expect("installable");
        assert_eq!(a.browser_download_url, format!("{DOWNLOADS}v0.0.9/{name}"));
        assert_eq!(sha, "ab".repeat(32));
        for bad in [r#"{"tag": "v1/../x", "assets": []}"#, r#"{"tag": "1.0", "assets": []}"#, r#"{"tag": "v1", "assets": [{"name": "../x", "size": 1, "sha256": ""}]}"#] {
            assert!(from_manifest(serde_json::from_str(bad).unwrap()).is_none(), "{bad}");
        }
    }

    #[test]
    fn rate_limit_detection() {
        assert!(rate_limited(429, None));
        assert!(rate_limited(403, Some("0")));
        assert!(!rate_limited(403, Some("12")));
        assert!(!rate_limited(403, None));
        assert!(!rate_limited(200, Some("0")));
    }

    #[test]
    fn installer_needs_our_asset_url_and_digest() {
        if test_api().is_some() {
            return; // the override relaxes the URL check
        }
        let name = if cfg!(windows) {
            "kinora-9-windows-x64-setup.exe".to_string()
        } else if cfg!(target_os = "macos") {
            "kinora-9-macos-arm64.dmg".to_string()
        } else {
            format!("kinora-linux-{}.tar.gz", std::env::consts::ARCH)
        };
        let url = format!("{DOWNLOADS}v9/{name}");
        let hex = "AB".repeat(32);
        let digest = format!("sha256:{hex}");
        if cfg!(target_os = "macos") {
            assert!(!can_install()); // the test binary is not an app
        }
        let (a, sha) = installer(&release(&name, &url, Some(&digest))).expect("installable");
        assert_eq!(a.name, name);
        assert_eq!(sha, "ab".repeat(32));
        assert!(installer(&release(&name, &url, None)).is_none());
        assert!(installer(&release(&name, &url, Some("sha256:abc"))).is_none());
        assert!(installer(&release(&name, &url, Some(&format!("md5:{hex}")))).is_none());
        assert!(installer(&release(&name, "https://evil.example/k.tar.gz", Some(&digest))).is_none());
        assert!(installer(&release("other.zip", &url, Some(&digest))).is_none());
    }
}
