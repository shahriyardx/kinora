//! Watches folders for changes (Mac FolderWatcher.swift used FSEvents with 3 s batching; this uses `notify`
//! with a 3 s debounce). Access events are ignored, so playing a file does not count as a change.
//!
//! The rescan rules belong to the UI layer, as in AppModel.swift:
//! - on a change: `Library::sync(watched_folders, sync_remove_missing)` now and again 30 s later
//!   (catches files that were still being copied);
//! - 2 s after launch and every 10 minutes: sync;
//! - status line: "Up to date" when nothing changed, else "N added, M removed".
//!
//! Folders that are missing (an unplugged drive) are skipped here, and `sync` never prunes them.

use notify_debouncer_mini::notify::{RecommendedWatcher, RecursiveMode};
use notify_debouncer_mini::{Debouncer, new_debouncer};
use std::path::Path;
use std::time::Duration;

/// Keeps watching until dropped.
pub struct FolderWatcher {
    _debouncer: Debouncer<RecommendedWatcher>,
}

/// Calls `on_change` (on a watcher thread) after changes inside any of `folders`.
pub fn watch(
    folders: &[String],
    on_change: impl Fn() + Send + 'static,
) -> notify_debouncer_mini::notify::Result<FolderWatcher> {
    let mut d = new_debouncer(
        Duration::from_secs(3),
        move |r: notify_debouncer_mini::DebounceEventResult| {
            // A batch of changes, or a "rescan" when events were missed.
            if r.is_ok() {
                on_change();
            }
        },
    )?;
    for f in folders.iter().map(Path::new).filter(|f| f.is_dir()) {
        let _ = d.watcher().watch(f, RecursiveMode::Recursive);
    }
    Ok(FolderWatcher { _debouncer: d })
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};

    #[test]
    fn reports_a_new_file() {
        let dir = tempfile::tempdir().unwrap();
        let hit = Arc::new(AtomicBool::new(false));
        let h = hit.clone();
        let folders = [
            dir.path().to_string_lossy().into_owned(),
            "/no/such/folder".into(),
        ];
        let _w = super::watch(&folders, move || h.store(true, Ordering::SeqCst)).unwrap();
        std::fs::write(dir.path().join("Heat (1995).mkv"), b"").unwrap();
        for _ in 0..100 {
            if hit.load(Ordering::SeqCst) {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
        panic!("no change reported");
    }
}
