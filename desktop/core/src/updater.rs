//! Latest GitHub release check (port of Updater.swift). The UI shows the dialogs:
//! failed → "Could not check for updates" / "Check your internet connection and try again." (skip when silent);
//! newer → "Kinora <tag> is available" / "You have <current>. …" with Download (opens `html_url`) and Later;
//! not newer → "You are up to date" / "Kinora <current> is the latest version." (skip when silent).

use crate::Result;
use serde::Deserialize;

#[derive(Clone, Debug, Deserialize)]
pub struct Release {
    pub tag_name: String,
    pub html_url: String,
    pub name: Option<String>,
}

pub async fn latest() -> Result<Release> {
    let resp = reqwest::Client::builder()
        .user_agent(crate::user_agent())
        .build()?
        .get("https://api.github.com/repos/shahriyardx/kinora/releases/latest")
        .header("Accept", "application/vnd.github+json")
        .send()
        .await?;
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

#[cfg(test)]
mod tests {
    use super::is_newer;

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
}
