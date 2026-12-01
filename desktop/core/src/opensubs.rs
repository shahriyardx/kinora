//! OpenSubtitles.com REST API (port of SubtitleSearch.swift). Needs the user's own API key; downloading also needs
//! their account login. The password comes from the UI layer (system keyring).
//!
//! UI texts from the Mac sheet: no key → "Add your free OpenSubtitles API key and login in Settings → Subtitles first.";
//! no hits → "No subtitles found."; no user/password → "Add your OpenSubtitles username and password in Settings → Subtitles.";
//! while downloading → "Downloading…".

use crate::{Result, msg};
use serde::Deserialize;
use serde::de::DeserializeOwned;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Deserialize)]
pub struct SubtitleFile {
    pub file_id: i64,
    pub file_name: Option<String>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Attributes {
    pub language: Option<String>,
    pub release: Option<String>,
    pub download_count: Option<i64>,
    pub files: Vec<SubtitleFile>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct SubtitleHit {
    pub id: String,
    pub attributes: Attributes,
}

const BASE: &str = "https://api.opensubtitles.com/api/v1";

pub struct OpenSubtitles {
    http: reqwest::Client,
    api_key: String,
}

impl OpenSubtitles {
    pub fn new(api_key: &str) -> Self {
        OpenSubtitles {
            http: crate::http_client(),
            api_key: api_key.to_string(),
        }
    }

    async fn send<T: DeserializeOwned>(
        &self,
        req: reqwest::RequestBuilder,
        token: Option<&str>,
    ) -> Result<T> {
        let mut req = req
            .header("Api-Key", &self.api_key)
            .header("Content-Type", "application/json");
        if let Some(t) = token {
            req = req.bearer_auth(t);
        }
        let resp = req.send().await?;
        let status = resp.status().as_u16();
        let data = resp.bytes().await?;
        if status >= 400 {
            if status == 401 {
                return Err(msg(
                    "OpenSubtitles rejected the key or login. Check Settings → Subtitles.",
                ));
            }
            let m = serde_json::from_slice::<serde_json::Value>(&data)
                .ok()
                .and_then(|v| v["message"].as_str().map(str::to_string));
            return Err(msg(
                m.unwrap_or_else(|| format!("OpenSubtitles error {status}"))
            ));
        }
        Ok(serde_json::from_slice(&data)?)
    }

    /// `language` like "en" (the `subSearchLang` setting); empty searches all languages.
    pub async fn search(&self, query: &str, language: &str) -> Result<Vec<SubtitleHit>> {
        #[derive(Deserialize)]
        struct R {
            data: Vec<SubtitleHit>,
        }
        let mut q = vec![("query", query)];
        if !language.is_empty() {
            q.push(("languages", language));
        }
        Ok(self
            .send::<R>(self.http.get(format!("{BASE}/subtitles")).query(&q), None)
            .await?
            .data)
    }

    /// Logs in (every time), asks for a download link and saves the subtitle to `dir`
    /// (`paths::cache_dir().join("subtitles")`). Returns the saved file.
    /// Settings' "Check and save": the key alone (no username yet), or a full login. Returns what to tell the user.
    pub async fn check(&self, user: &str, password: &str) -> Result<String> {
        if user.trim().is_empty() {
            let _: serde_json::Value = self.send(self.http.get(format!("{BASE}/infos/formats")), None).await?;
            return Ok("The key works. Add your username and password to download subtitles.".into());
        }
        #[derive(Deserialize)]
        struct User {
            allowed_downloads: Option<i64>,
        }
        #[derive(Deserialize)]
        struct Login {
            user: Option<User>,
        }
        let body = serde_json::json!({ "username": user.trim(), "password": password });
        let login: Login = self.send(self.http.post(format!("{BASE}/login")).json(&body), None).await?;
        Ok(match login.user.and_then(|u| u.allowed_downloads) {
            Some(n) => format!("Signed in. You can download {n} subtitles a day."),
            None => "Signed in.".into(),
        })
    }

    pub async fn download(
        &self,
        file_id: i64,
        name: &str,
        user: &str,
        password: &str,
        dir: &Path,
    ) -> Result<PathBuf> {
        #[derive(Deserialize)]
        struct Login {
            token: String,
        }
        #[derive(Deserialize)]
        struct Link {
            link: String,
        }
        let body = serde_json::json!({ "username": user, "password": password });
        let login: Login = self
            .send(self.http.post(format!("{BASE}/login")).json(&body), None)
            .await?;
        let body = serde_json::json!({ "file_id": file_id });
        let link: Link = self
            .send(
                self.http.post(format!("{BASE}/download")).json(&body),
                Some(&login.token),
            )
            .await?;
        let resp = self.http.get(&link.link).send().await?;
        if !resp.status().is_success() {
            return Err(msg(format!(
                "OpenSubtitles download failed (HTTP {}).",
                resp.status().as_u16()
            )));
        }
        let data = resp.bytes().await?;
        std::fs::create_dir_all(dir)?;
        let file = dir.join(subtitle_file_name(name));
        std::fs::write(&file, &data)?;
        Ok(file)
    }
}

/// "a/b" → "a-b.srt"; names already ending in .srt are kept.
pub fn subtitle_file_name(name: &str) -> String {
    let safe = crate::util::safe_file_name(name, "subtitle");
    if safe.ends_with(".srt") {
        safe
    } else {
        safe + ".srt"
    }
}

/// Search text for an episode: "Show S01E02" from the Mac sheet (Item::code with a 0 before each number).
pub fn episode_query(show: &str, code: Option<&str>) -> String {
    match code {
        Some(c) => format!("{show} {}", c.replace('S', "S0").replace('E', "E0")),
        None => show.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_names_and_queries() {
        assert_eq!(subtitle_file_name("a/b"), "a-b.srt");
        assert_eq!(subtitle_file_name("x.srt"), "x.srt");
        assert_eq!(episode_query("Dark", Some("S1E2")), "Dark S01E02");
        assert_eq!(episode_query("Heat", None), "Heat");
    }
}
