//! Direct controls the UI calls: pause, seek, tracks, screenshots.

use super::*;

impl qobject::Player {
    pub fn toggle_pause(self: Pin<&mut Self>) {
        self.cmd(&["cycle", "pause"]);
    }

    pub fn seek(self: Pin<&mut Self>, seconds: f64) {
        self.cmd(&["seek", &seconds.to_string(), "absolute"]);
    }

    pub fn seek_by(self: Pin<&mut Self>, seconds: f64) {
        // keyframe seeks overshoot short skips by seconds
        self.cmd(&["seek", &seconds.to_string(), "relative+exact"]);
    }

    pub fn set(self: Pin<&mut Self>, name: &QString, value: &QString) {
        let (name, value) = (name.to_string(), value.to_string());
        self.set_str(&name, &value);
        // Only the user's own choices (this is how the interface sets them) are remembered per file;
        // plugins change tracks and speed too, but only for a moment.
        if kinora_core::playback::file_prefs::PROPS.contains(&name.as_str()) {
            self.remember(&name, &value);
        }
    }

    pub fn get(&self, name: &QString) -> QString {
        QString::from(&self.string(&name.to_string()))
    }

    pub fn command(&self, args: &QStringList) -> bool {
        let list: QList<QString> = args.into();
        let args: Vec<String> = list.iter().map(|s| s.to_string()).collect();
        self.cmd(&args.iter().map(String::as_str).collect::<Vec<_>>())
    }

    pub fn add_subtitle(&self, file: &QString) {
        self.cmd(&["sub-add", &normalize_target(&file.to_string()), "select"]);
    }

    pub fn set_audio_fx(mut self: Pin<&mut Self>, eq_preset: &QString, normalize: bool, night: bool) {
        self.as_mut().set_eq_preset(eq_preset.clone());
        self.as_mut().set_normalize(normalize);
        self.as_mut().set_night(night);
        let eq = eq_preset.to_string();
        update(|s| {
            s.eq_preset = eq;
            s.normalize_audio = normalize;
            s.night_audio = night;
        });
        self.apply_prefs();
    }

    pub fn screenshot(&self, name: &QString, stamp: &QString) -> QString {
        let dir = dirs::picture_dir()
            .or_else(|| dirs::home_dir().map(|h| h.join("Pictures")))
            .unwrap_or_default()
            .join("Kinora");
        let _ = std::fs::create_dir_all(&dir);
        // Every character Windows forbids is replaced; long titles are cut so the path stays valid.
        let safe: String = kinora_core::util::safe_file_name(&name.to_string(), "Kinora").chars().take(120).collect();
        let safe = safe.trim_end();
        let time = format_time(*self.position()).replace(':', ".");
        let file = dir.join(format!("{safe} {time} {stamp}.{}", settings().screenshot_format));
        let path = file.to_string_lossy().into_owned();
        if self.cmd(&["screenshot-to-file", &path, "video"]) { QString::from(&path) } else { QString::default() }
    }

    pub fn show_in_folder(&self) {
        let t = self.target().to_string();
        if std::path::Path::new(&t).exists() {
            let _ = opener::reveal(&t);
        }
    }

    pub fn request_thumb(&self, seconds: f64) {
        if let Some(t) = &self.rust().thumbs {
            t.request(seconds);
        }
    }

    pub fn video_ready(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().video_ready = true;
        if let Some((t, s)) = self.as_mut().rust_mut().pending.take() {
            self.load(t, s);
        }
    }

    pub fn chapter_kind(&self, title: &QString) -> QString {
        QString::from(kinora_core::util::chapter_kind(&title.to_string()))
    }

    pub(super) fn save_volume(&self) {
        let (v, s) = (*self.volume(), settings());
        if s.remember_volume && (s.last_volume - v).abs() > 0.01 {
            update_quiet(|s| s.last_volume = v);
        }
    }
}
