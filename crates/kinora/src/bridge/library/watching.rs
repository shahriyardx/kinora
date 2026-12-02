//! Watched folders: scanning, live changes, adding and removing them.

use super::*;

impl qobject::Library {
    /// Restarts the folder watcher for the current watched folders.
    pub(super) fn rewatch(mut self: Pin<&mut Self>) {
        let thread = self.qt_thread();
        let w = folders::watch(&settings().watched_folders, move || {
            let _ = thread.queue(|l| l.folders_changed());
        });
        self.as_mut().rust_mut().watcher = w.ok();
    }

    /// Sync now and again 30 s later (catches files that were still being copied).
    pub(super) fn folders_changed(self: Pin<&mut Self>) {
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            tokio::time::sleep(Duration::from_secs(30)).await;
            let _ = thread.queue(|l| l.sync_folders());
        });
        self.sync_folders();
    }

    /// Scans the watched folders on a worker, then applies what it found here.
    pub(super) fn sync_folders(self: Pin<&mut Self>) {
        let folders = settings().watched_folders;
        if folders.is_empty() {
            return;
        }
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let scanned = library::scan(&folders);
            let _ = thread.queue(move |l| l.synced(scanned));
        });
    }

    pub(super) fn synced(mut self: Pin<&mut Self>, scanned: Vec<(String, Vec<PathBuf>)>) {
        let remove = settings().sync_remove_missing;
        let (added, removed) = self.as_mut().rust_mut().store.sync(&scanned, &settings().folder_kinds, remove);
        let summary = if added == 0 && removed == 0 { "Up to date".into() } else { format!("{added} added, {removed} removed") };
        self.as_mut().set_sync_summary(QString::from(&summary));
        self.as_mut().set_last_sync(now_ms());
        if added + removed > 0 {
            self.as_mut().publish();
            self.enrich();
        }
    }

    pub fn watch(mut self: Pin<&mut Self>, folder: &QString) {
        let folder = normalize_target(&folder.to_string());
        if settings().watched_folders.contains(&folder) {
            return;
        }
        update(|s| s.watched_folders.push(folder));
        self.as_mut().rewatch();
        self.sync_folders();
    }

    pub fn unwatch(self: Pin<&mut Self>, folder: &QString) {
        let folder = folder.to_string();
        update(|s| s.watched_folders.retain(|f| *f != folder));
        self.rewatch();
    }

    pub fn scan_now(self: Pin<&mut Self>) {
        self.sync_folders();
    }
}
