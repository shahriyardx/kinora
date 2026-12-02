//! Where Kinora keeps its files. Nothing here creates folders; writers create them on save.

use std::path::PathBuf;

#[cfg(not(target_os = "macos"))]
const NAME: &str = if cfg!(windows) { "Kinora" } else { "kinora" };

#[cfg(target_os = "macos")]
const NAME: &str = "Kinora";

/// library.json, wishlist.json, streams.json, settings.json, images/, Plugins/.
/// Linux `$XDG_DATA_HOME/kinora`, Windows `%APPDATA%\Kinora`. `KINORA_DATA_DIR` overrides it.
pub fn data_dir() -> PathBuf {
    if let Some(d) = std::env::var_os("KINORA_DATA_DIR") {
        return d.into();
    }
    let dir = dirs::data_dir().unwrap_or_else(|| PathBuf::from(".")).join(NAME);
    if cfg!(target_os = "macos") { dir.join("desktop") } else { dir }
}

/// torrents/, subtitles/. Linux `$XDG_CACHE_HOME/kinora`, Windows `%LOCALAPPDATA%\Kinora\cache`.
/// With `KINORA_DATA_DIR` set it is `<data>/cache`.
pub fn cache_dir() -> PathBuf {
    if std::env::var_os("KINORA_DATA_DIR").is_some() {
        return data_dir().join("cache");
    }
    if cfg!(windows) {
        dirs::data_local_dir()
            .unwrap_or_else(|| PathBuf::from("."))
            .join(NAME)
            .join("cache")
    } else {
        dirs::cache_dir()
            .unwrap_or_else(|| PathBuf::from("."))
            .join(NAME)
    }
}

/// `<Pictures>/Kinora`.
pub fn screenshots_dir() -> PathBuf {
    dirs::picture_dir()
        .or_else(|| dirs::home_dir().map(|h| h.join("Pictures")))
        .unwrap_or_else(|| PathBuf::from("."))
        .join("Kinora")
}

pub fn images_dir() -> PathBuf {
    data_dir().join("images")
}
pub fn plugins_dir() -> PathBuf {
    data_dir().join("Plugins")
}
pub fn library_file() -> PathBuf {
    data_dir().join("library.json")
}
pub fn wishlist_file() -> PathBuf {
    data_dir().join("wishlist.json")
}
pub fn streams_file() -> PathBuf {
    data_dir().join("streams.json")
}
pub fn settings_file() -> PathBuf {
    data_dir().join("settings.json")
}
