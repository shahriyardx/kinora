//! Kinora logic with no Qt types: library, metadata, playlists, settings.
//!
//! Network calls are `async` (reqwest) and never hold `&mut` state across an `.await`: they take
//! clones and return results, and the owner (the Qt thread) applies them. That keeps every store
//! a plain struct the UI owns.

pub mod folders;
pub mod intros;
pub mod keymap;
pub mod library;
pub mod m3u;
pub mod models;
pub mod opensubs;
pub mod palette;
pub mod parser;
pub mod paths;
pub mod plugins;
pub mod prefs;
pub mod tmdb;
pub mod torrent;
pub mod updater;
pub mod util;
pub mod wishlist;

/// App version for the User-Agent and the update check. Kept in step with the `kinora` binary.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// Errors shown to the user. `Display` is the user-facing text.
#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("Offline. Posters and details will load when you reconnect.")]
    Offline,
    #[error("{0}")]
    Message(String),
    #[error("{0}")]
    Io(#[from] std::io::Error),
    #[error("{0}")]
    Json(#[from] serde_json::Error),
}

impl From<reqwest::Error> for Error {
    fn from(e: reqwest::Error) -> Self {
        if e.is_connect() || e.is_timeout() {
            Error::Offline
        } else {
            Error::Message(e.to_string())
        }
    }
}

pub type Result<T> = std::result::Result<T, Error>;

pub(crate) fn msg(s: impl Into<String>) -> Error {
    Error::Message(s.into())
}

/// The one HTTP client setup: Kinora's User-Agent plus connect (10 s) and total (30 s) timeouts,
/// so a stalled server ends in an error (timeouts map to `Error::Offline`) instead of hanging.
pub(crate) fn http_client() -> reqwest::Client {
    reqwest::Client::builder()
        .user_agent(format!("Kinora {VERSION}"))
        .connect_timeout(std::time::Duration::from_secs(10))
        .timeout(std::time::Duration::from_secs(30))
        .build()
        .expect("http client")
}

/// Writes JSON to a temp file next to `file`, then renames it over `file` (creating the folder).
pub(crate) fn save_json<T: serde::Serialize + ?Sized>(
    file: &std::path::Path,
    value: &T,
) -> Result<()> {
    write_atomic(file, &serde_json::to_vec_pretty(value)?)
}

pub(crate) fn write_atomic(file: &std::path::Path, data: &[u8]) -> Result<()> {
    if let Some(dir) = file.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut tmp = file.as_os_str().to_owned();
    tmp.push(".tmp");
    std::fs::write(&tmp, data)?;
    std::fs::rename(&tmp, file)?;
    Ok(())
}

/// Reads JSON; a missing or unreadable file gives the default (as the Mac app does with `try?`).
pub(crate) fn load_json<T: serde::de::DeserializeOwned + Default>(file: &std::path::Path) -> T {
    std::fs::read(file)
        .ok()
        .and_then(|d| serde_json::from_slice(&d).ok())
        .unwrap_or_default()
}

/// Logs a failed save; the stores keep working in memory like the Mac app's `try?`.
pub(crate) fn log_err(r: Result<()>) {
    if let Err(e) = r {
        eprintln!("kinora: could not save: {e}");
    }
}
