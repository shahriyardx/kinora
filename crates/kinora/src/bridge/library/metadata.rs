//! TMDB matching, episode frames and posters' accent colours.

use super::*;

impl qobject::Library {
    pub fn enrich(mut self: Pin<&mut Self>) {
        if *self.enriching() {
            return;
        }
        let (Some(tmdb), Some(t)) = (tmdb(), self.rust().store.next_pending()) else {
            // Lookups done (or no key): episodes still without a picture get a frame of their own.
            self.grab_frames();
            return;
        };
        self.as_mut().set_enriching(true);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            // Run in its own task so even a panic ends in an error (and clears `enriching`).
            let r = crate::RT.spawn(async move { library::enrich_title(&tmdb, &t).await }).await;
            let r = r.unwrap_or_else(|e| Err(kinora_core::Error::Message(e.to_string())));
            let _ = thread.queue(move |mut l| {
                l.as_mut().set_enriching(false);
                match r {
                    Ok(e) => {
                        // Skipped when a Fix Match (or anything else) settled the title during the lookup.
                        if l.as_mut().rust_mut().store.apply_if_pending(&e) {
                            l.as_mut().rust_mut().colours.remove(&e.id);
                            l.as_mut().publish();
                        }
                        l.as_mut().set_notice(QString::default());
                        l.enrich();
                    }
                    // Stop the run on network or key errors; it is retried later.
                    Err(e) => l.set_notice(QString::from(&e.to_string())),
                }
            });
        });
    }

    /// Series episodes TMDB has no still for, and every plain video, get a frame from the file itself, one at a time on a
    /// background thread. Frames are named after the file, so a later run reuses them.
    pub(super) fn grab_frames(mut self: Pin<&mut Self>) {
        if self.rust().framing {
            return;
        }
        let r = self.rust();
        let todo: Vec<String> = r
            .store
            .titles()
            .iter()
            .filter(|t| t.kind != Kind::Movie)
            .flat_map(|t| &t.items)
            .filter(|i| i.still_file.is_none() && !r.no_frame.contains(&i.path) && Path::new(&i.path).is_file())
            .map(|i| i.path.clone())
            .collect();
        if todo.is_empty() {
            return;
        }
        self.as_mut().rust_mut().framing = true;
        let thread = self.qt_thread();
        std::thread::spawn(move || {
            let dir = paths::images_dir();
            let _ = std::fs::create_dir_all(&dir);
            for path in todo {
                let name = frame_name(&path);
                let out = dir.join(&name);
                // A frame from an earlier run is reused (its length stays unknown until the file is played).
                let taken = if out.is_file() { Some(0.0) } else { crate::bridge::thumbs::grab_frame(&path, &out) };
                let _ = thread.queue(move |mut l| {
                    let Some(length) = taken else {
                        l.as_mut().rust_mut().no_frame.insert(path);
                        return;
                    };
                    if l.as_mut().rust_mut().store.set_still(&path, &name, length) {
                        l.as_mut().publish();
                    }
                });
            }
            let _ = thread.queue(|mut l| l.as_mut().rust_mut().framing = false);
        });
    }

    pub(super) fn apply(mut self: Pin<&mut Self>, e: &Title) {
        let mut r = self.as_mut().rust_mut();
        r.store.apply_enriched(e);
        r.colours.remove(&e.id);
        self.publish();
    }

    pub fn search(mut self: Pin<&mut Self>, id: &QString, query: &QString) {
        let kind = self.rust().store.title(Self::id(id)).map_or(Kind::Movie, |t| t.kind);
        let Some(tmdb) = tmdb() else {
            self.set_match_error(QString::from("Add your TMDB key in Settings first."));
            return;
        };
        self.as_mut().set_match_error(QString::default());
        let query = query.to_string();
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = tmdb.search(&query, kind, None).await;
            let _ = thread.queue(move |l| match r {
                Ok(hits) => {
                    let v: Vec<Value> = hits
                        .iter()
                        .map(|h| {
                            // A fixed https://image.tmdb.org prefix, like Discover's posters.
                            let poster = h.poster_path.as_deref().filter(|p| p.starts_with('/')).map(|p| format!("https://image.tmdb.org/t/p/w154{p}"));
                            json!({"id": h.id, "name": h.display_name(), "year": h.year(), "overview": h.overview, "poster": poster})
                        })
                        .collect();
                    l.set_matches(QString::from(&Value::Array(v).to_string()));
                }
                Err(e) => l.set_match_error(QString::from(&e.to_string())),
            });
        });
    }

    pub fn rematch(self: Pin<&mut Self>, id: &QString, tmdb_id: i64) {
        let (Some(tmdb), Some(t)) = (tmdb(), self.rust().store.title(Self::id(id)).cloned()) else { return };
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = library::rematch(&tmdb, &t, tmdb_id).await;
            let _ = thread.queue(move |mut l| match r {
                Ok(e) => {
                    l.as_mut().apply(&e);
                    l.set_notice(QString::default());
                }
                Err(e) => l.set_notice(QString::from(&e.to_string())),
            });
        });
    }

    pub fn want_palette(mut self: Pin<&mut Self>, id: &QString) {
        let id = Self::id(id);
        let Some(t) = self.rust().store.title(id) else { return };
        let Some(file) = t.poster_file.clone().or(t.backdrop_file.clone()) else { return };
        if self.rust().colours.contains_key(&id) {
            return;
        }
        self.as_mut().rust_mut().colours.insert(id, None);
        let thread = self.qt_thread();
        crate::RT.spawn_blocking(move || {
            let p = std::fs::read(paths::images_dir().join(file)).ok().and_then(|b| palette::from_image(&b));
            let _ = thread.queue(move |mut l| {
                l.as_mut().rust_mut().colours.insert(id, p);
                let map: serde_json::Map<String, Value> = l
                    .rust()
                    .colours
                    .iter()
                    .filter_map(|(k, p)| Some((k.to_string(), json!({"accent": p.as_ref()?.accent, "tint": p.as_ref()?.tint}))))
                    .collect();
                l.set_palettes(QString::from(&Value::Object(map).to_string()));
            });
        });
    }
}
