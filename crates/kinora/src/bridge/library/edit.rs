//! Changing the collection: play, progress, watched, remove, refresh.

use super::*;

impl qobject::Library {
    pub(super) fn publish(self: Pin<&mut Self>) {
        super::super::share::set_local(self.rust().store.titles().to_vec());
        let all: Vec<Value> = self.rust().store.titles().iter().map(title_json).collect();
        self.set_titles(QString::from(&Value::Array(all).to_string()));
    }

    pub(super) fn id(id: &QString) -> Uuid {
        Uuid::parse_str(&id.to_string()).unwrap_or_default()
    }

    pub fn play(self: Pin<&mut Self>, id: &QString, path: &QString, from_start: bool) {
        let Some(t) = self.rust().store.title(Self::id(id)) else { return };
        let path = path.to_string();
        let Some(item) = t.items.iter().find(|i| i.path == path).or(t.resume_item()) else { return };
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
        if self.rust().store.title_containing(&path).is_some() {
            self.as_mut().rust_mut().store.update_progress(&path, position, duration);
            self.publish();
        }
    }

    pub fn remove(mut self: Pin<&mut Self>, id: &QString) {
        self.as_mut().rust_mut().store.remove(Self::id(id));
        self.publish();
    }

    pub fn set_watched(mut self: Pin<&mut Self>, id: &QString, watched: bool) {
        self.as_mut().rust_mut().store.set_watched(Self::id(id), watched);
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
