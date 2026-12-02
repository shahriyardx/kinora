//! Opening files and links: Finder and command-line targets, pasted URLs, adding to the library.

use super::*;

impl qobject::Library {
    /// Routing of opened things (Finder, command line, drops): links, music, torrents, playlists, then video files.
    pub fn open_targets(self: Pin<&mut Self>, targets: Vec<String>) {
        if let Some(link) = targets.iter().find(|t| t.contains("://") || t.starts_with("magnet:")) {
            return open_link(link.clone());
        }
        let audio: Vec<String> = targets.iter().filter(|t| AUDIO.contains(&ext(t).as_str())).cloned().collect();
        if !audio.is_empty() {
            return with_player(move |p| p.open_targets(audio));
        }
        if let Some(t) = targets.iter().find(|t| ext(t) == "torrent") {
            return torrents::start_later(t.clone());
        }
        if let Some(l) = targets.iter().find(|t| ["m3u", "m3u8"].contains(&ext(t).as_str())) {
            return streams::import_later(l.clone(), false);
        }
        // Folders can be huge (or on a slow drive): walk them off the UI thread.
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let files = library::expand_all(&targets.iter().map(PathBuf::from).collect::<Vec<_>>());
            let _ = thread.queue(move |l| l.opened(targets, files));
        });
    }

    /// Second half of `open_targets`, back on the Qt thread: plays the videos found. Opening a file does not add it
    /// to the library (only Add and watched folders do); one that is already there plays with its saved progress.
    pub(super) fn opened(self: Pin<&mut Self>, targets: Vec<String>, files: Vec<PathBuf>) {
        match files.first() {
            Some(f) => {
                let path = f.to_string_lossy().into_owned();
                if let Some(t) = self.rust().store.title_containing(&path) {
                    let id = QString::from(&t.id.to_string());
                    self.play(&id, &QString::from(&path), false);
                } else {
                    let paths: Vec<String> = files.iter().map(|f| f.to_string_lossy().into_owned()).collect();
                    with_player(move |p| p.open_targets(paths));
                }
            }
            // Not a video we know: files and folders are ignored like on the Mac (a dropped .srt or .pdf is not
            // something to play); anything else (a device, a missing path) goes to mpv, which says why it fails.
            None => {
                let rest: Vec<String> = targets.into_iter().filter(|t| !Path::new(t).exists()).collect();
                if !rest.is_empty() {
                    with_player(move |p| p.open_targets(rest));
                }
            }
        }
    }

    pub fn open(self: Pin<&mut Self>, targets: &QStringList) {
        self.open_targets(list(targets));
    }

    pub fn open_link(self: Pin<&mut Self>, text: &QString) {
        let t = text.to_string().trim().to_owned();
        if t.contains("://") || t.to_lowercase().starts_with("magnet:") {
            open_link(t);
        } else if !t.is_empty() {
            // A pasted file path opens like a dropped file.
            self.open_targets(vec![normalize_target(&t)]);
        }
    }

    pub fn add(self: Pin<&mut Self>, targets: &QStringList) -> QStringList {
        let targets = list(targets);
        let folders = targets.iter().filter(|t| Path::new(t).is_dir()).map(QString::from).collect();
        let paths: Vec<PathBuf> = targets.into_iter().map(PathBuf::from).collect();
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let files = library::expand_all(&paths);
            let _ = thread.queue(move |mut l| {
                l.as_mut().rust_mut().store.add(&files);
                l.as_mut().publish();
                l.enrich();
            });
        });
        folders
    }
}
