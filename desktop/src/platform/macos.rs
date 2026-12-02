//! Imports the SwiftUI app's data once. The old app can still read its own files.
use serde_json::Value;
use std::{fs, io, os::unix::fs::DirBuilderExt, path::Path, process::Command};

pub fn migrate() -> io::Result<()> {
    if std::env::var_os("KINORA_DATA_DIR").is_some() {
        return Ok(());
    }
    let destination = kinora_core::paths::data_dir();
    if destination.exists() {
        return Ok(());
    }
    let Some(legacy) = destination.parent() else { return Ok(()) };
    let source = if legacy.is_dir() {
        legacy.to_owned()
    } else {
        legacy.with_file_name("Lumen")
    };
    fs::create_dir_all(legacy)?;
    let staging = legacy.join(format!(".desktop-{}", uuid::Uuid::new_v4()));
    fs::DirBuilder::new().mode(0o700).create(&staging)?;
    let result = (|| {
        for name in ["library.json", "wishlist.json", "streams.json", "intros.json", "images", "Plugins"] {
            let from = source.join(name);
            if from.exists() {
                copy_entry(&from, &staging.join(name))?;
            }
        }
        import_preferences(&staging)?;
        fs::rename(&staging, &destination)
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(&staging);
    }
    result
}

fn copy_entry(from: &Path, to: &Path) -> io::Result<()> {
    let kind = fs::symlink_metadata(from)?.file_type();
    if kind.is_symlink() {
        std::os::unix::fs::symlink(fs::read_link(from)?, to)?;
    } else if kind.is_dir() {
        fs::create_dir(to)?;
        for entry in fs::read_dir(from)? {
            let entry = entry?;
            copy_entry(&entry.path(), &to.join(entry.file_name()))?;
        }
    } else if kind.is_file() {
        fs::copy(from, to)?;
    }
    Ok(())
}

fn import_preferences(staging: &Path) -> io::Result<()> {
    let preferences = Command::new("/usr/bin/defaults")
        .args(["export", "app.lumen.player", "-"])
        .output()?;
    if !preferences.status.success() {
        return Ok(()); // A first install may have no preferences domain.
    }
    let plist = staging.join("legacy.plist");
    fs::write(&plist, preferences.stdout)?;
    let defaults = serde_json::to_value(kinora_core::prefs::Settings::default())?;
    let mut settings = defaults.as_object().cloned().unwrap_or_default();
    for (name, slot) in &mut settings {
        let format = if slot.is_array() || slot.is_object() { "json" } else { "raw" };
        let result = Command::new("/usr/bin/plutil")
            .args(["-extract", name, format, "-n", "-o", "-", "--"])
            .arg(&plist)
            .output()?;
        if result.status.success() {
            if slot.is_string() {
                *slot = Value::String(String::from_utf8_lossy(&result.stdout).into_owned());
            } else if let Ok(value) = serde_json::from_slice(&result.stdout) {
                *slot = value;
            }
        }
    }
    fs::remove_file(plist)?;
    let settings: kinora_core::prefs::Settings = serde_json::from_value(Value::Object(settings))?;
    fs::write(staging.join("settings.json"), serde_json::to_vec_pretty(&settings)?)
}
