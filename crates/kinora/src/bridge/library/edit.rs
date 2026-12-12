//! Changing the collection: play, progress, watched, remove, refresh.

use super::*;

impl qobject::Library {
    pub(super) fn publish(mut self: Pin<&mut Self>) {
        let local = self.rust().store.titles().to_vec();
        let shown = merge::merge(&local, &share::remote_libraries());
        share::set_local(local);
        let devices = share::devices();
        let all: Vec<Value> = shown.iter().map(|m| merged_json(m, &devices)).collect();
        self.as_mut().rust_mut().shown = shown;
        self.set_titles(QString::from(&Value::Array(all).to_string()));
    }

    pub(super) fn id(id: &QString) -> Uuid {
        Uuid::parse_str(&id.to_string()).unwrap_or_default()
    }

    pub fn play(self: Pin<&mut Self>, id: &QString, path: &QString, from_start: bool) {
        let id = Self::id(id);
        let Some(m) = self.rust().shown.iter().find(|m| m.title.id == id) else { return };
        let t = &m.title;
        let path = path.to_string();
        let Some(item) = t.items.iter().find(|i| i.path == path).or(t.resume_item()) else { return };
        // A file on a paired device that is off: nothing to play (QML greys it out).
        let at = t.items.iter().position(|i| i.path == item.path).unwrap_or(0);
        if offline(&m.item_devices[at], &share::devices()) {
            return;
        }
        // Mac resumeMode: "resume" (with Start Over) or "restart".
        let resume = settings().resume_mode != "restart";
        let entries: Vec<Entry> = t
            .items
            .iter()
            .map(|i| Entry {
                name: label(t, i),
                target: i.path.clone(),
                start: if resume && i.in_progress() { i.position } else { 0.0 },
                live: false,
                library: true,
            })
            .collect();
        let index = t.items.iter().position(|i| i.path == item.path).unwrap_or(0);
        let start = if from_start { 0.0 } else { entries[index].start };
        with_player(move |p| p.play_entries(entries, index, start));
    }

    pub fn move_to_videos(mut self: Pin<&mut Self>, id: &QString) {
        self.as_mut().rust_mut().store.move_to_videos(Self::id(id));
        self.as_mut().publish();
        self.enrich(); // frames for the new videos
    }

    pub fn move_to_media(mut self: Pin<&mut Self>, id: &QString) {
        self.as_mut().rust_mut().store.move_to_media(Self::id(id));
        self.as_mut().publish();
        self.enrich();
    }

    pub fn set_folder_kind(mut self: Pin<&mut Self>, folder: &QString, kind: &QString) {
        let folder = folder.to_string();
        let how = match kind.to_string().as_str() {
            "videos" => FolderKind::Videos,
            "media" => FolderKind::Media,
            _ => FolderKind::Auto,
        };
        update({
            let folder = folder.clone();
            move |s| {
                s.folder_kinds.insert(folder, how);
            }
        });
        self.as_mut().rust_mut().store.refile_folder(&folder, how);
        self.as_mut().publish();
        self.enrich();
    }

    pub fn update_progress(mut self: Pin<&mut Self>, path: &QString, position: f64, duration: f64) {
        let path = path.to_string();
        // A paired device's file: its progress belongs to that device.
        if let Some((peer, item)) = merge::parse_remote(&path) {
            let u = ProgressUpdate { item: item.into(), position, duration, watched: None, at: SystemTime::now().into() };
            return share::send_progress(peer, u);
        }
        if self.rust().store.title_containing(&path).is_some() {
            self.as_mut().rust_mut().store.update_progress(&path, position, duration);
            self.publish();
        }
    }

    pub fn remove(mut self: Pin<&mut Self>, id: &QString) {
        self.as_mut().rust_mut().store.remove(Self::id(id));
        self.publish();
    }

    /// The files on this device "Delete" takes: the videos of title `id` (or only `path`).
    fn deletable(&self, id: &QString, path: &QString) -> Vec<String> {
        let (id, path) = (Self::id(id), path.to_string());
        let Some(t) = self.rust().store.titles().iter().find(|t| t.id == id) else { return vec![] };
        t.items.iter().filter(|i| path.is_empty() || i.path == path).map(|i| i.path.clone()).collect()
    }

    pub fn delete_info(&self, id: &QString, path: &QString) -> QString {
        let videos = self.deletable(id, path);
        let bytes: u64 = videos
            .iter()
            .flat_map(|v| std::iter::once(PathBuf::from(v)).chain(kinora_core::share::export::subtitles_next_to(Path::new(v))))
            .filter_map(|f| std::fs::metadata(f).ok())
            .map(|m| m.len())
            .sum();
        QString::from(&json!({ "files": videos.len(), "bytes": bytes }).to_string())
    }

    pub fn delete_files(mut self: Pin<&mut Self>, id: &QString, path: &QString) -> QString {
        let videos = self.deletable(id, path);
        let bases = [share::downloads::folder(false), share::downloads::folder(true)];
        let (mut gone, mut failed) = (vec![], vec![]);
        for v in videos {
            let video = PathBuf::from(&v);
            let subs = kinora_core::share::export::subtitles_next_to(&video);
            // A file that is not there any more only leaves the library.
            if video.exists() && !crate::bridge::native::ffi::kinora_move_to_trash(&v) {
                failed.push(video.file_name().map_or(v.clone(), |n| n.to_string_lossy().into()));
                continue;
            }
            for s in subs {
                crate::bridge::native::ffi::kinora_move_to_trash(&s.to_string_lossy());
            }
            // Folders a download made ("Film (2024)/", "Show/Season 01/") go once empty.
            let mut dir = video.parent();
            while let Some(d) = dir.filter(|d| bases.iter().any(|b| d.starts_with(b) && d != b)) {
                if std::fs::remove_dir(d).is_err() {
                    break;
                }
                dir = d.parent();
            }
            gone.push(v);
        }
        if !gone.is_empty() {
            self.as_mut().rust_mut().store.remove_items(&gone);
            self.as_mut().publish();
        }
        QString::from(&if failed.is_empty() { String::new() } else { format!("Could not move to the Trash: {}.", failed.join(", ")) })
    }

    pub fn set_watched(mut self: Pin<&mut Self>, id: &QString, watched: bool) {
        let id = Self::id(id);
        let remote: Vec<(String, f64)> = self.rust().shown.iter().filter(|m| m.title.id == id).flat_map(|m| &m.title.items).filter(|i| merge::parse_remote(&i.path).is_some()).map(|i| (i.path.clone(), i.duration)).collect();
        for (path, duration) in remote {
            if let Some((peer, item)) = merge::parse_remote(&path) {
                let u = ProgressUpdate { item: item.into(), position: 0.0, duration, watched: Some(watched), at: SystemTime::now().into() };
                share::send_progress(peer, u);
            }
        }
        self.as_mut().rust_mut().store.set_watched(id, watched);
        self.publish();
    }

    pub fn refresh(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().store.retry_unmatched();
        self.enrich();
    }

    pub fn refresh_all(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().store.refresh_all();
        self.as_mut().publish();
        self.enrich();
    }

    /// Deletes the images and looks matched titles up again so they download anew.
    pub fn clear_images(mut self: Pin<&mut Self>) {
        kinora_core::services::tmdb::clear_images(&paths::images_dir());
        let mut r = self.as_mut().rust_mut();
        r.store.forget_images();
        r.colours.clear();
        self.as_mut().set_palettes(QString::from("{}"));
        self.as_mut().publish();
        self.enrich();
    }

    pub fn reset_progress(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().store.reset_progress();
        self.publish();
    }
}
