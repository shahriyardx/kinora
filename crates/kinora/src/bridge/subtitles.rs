//! "Search Online…" subtitles from OpenSubtitles.com (port of SubtitleSearch.swift's sheet logic).
use super::player;
use super::settings::{os_password, settings, update};
use core::pin::Pin;
use cxx_qt::Threading;
use cxx_qt_lib::QString;
use kinora_core::services::opensubs::OpenSubtitles;
use kinora_core::paths;
use serde_json::{Value, json};

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// JSON [{fileId, fileName, title, info}].
        #[qproperty(QString, hits)]
        #[qproperty(bool, busy)]
        /// "No subtitles found.", "Downloading…" or an error; "" for none.
        #[qproperty(QString, status)]
        type Subtitles = super::SubtitlesRust;

        /// The downloaded subtitle was added to the player (the sheet closes).
        #[qsignal]
        fn added(self: Pin<&mut Subtitles>);

        /// Searches `query` in `lang` (saved as the search language; "" = all languages).
        #[qinvokable]
        fn search(self: Pin<&mut Subtitles>, query: &QString, lang: &QString);
        #[qinvokable]
        fn download(self: Pin<&mut Subtitles>, file_id: i64, file_name: &QString);
    }

    impl cxx_qt::Threading for Subtitles {}
}

pub struct SubtitlesRust {
    hits: QString,
    busy: bool,
    status: QString,
}

impl Default for SubtitlesRust {
    fn default() -> Self {
        Self { hits: QString::from("[]"), busy: false, status: QString::default() }
    }
}

impl qobject::Subtitles {
    pub fn search(mut self: Pin<&mut Self>, query: &QString, lang: &QString) {
        let (query, lang) = (query.to_string(), lang.to_string().trim().to_owned());
        if settings().sub_search_lang != lang {
            let l = lang.clone();
            update(|s| s.sub_search_lang = l);
        }
        self.as_mut().set_busy(true);
        self.as_mut().set_status(QString::default());
        let os = OpenSubtitles::new(&settings().os_key);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = os.search(&query, &lang).await;
            let _ = thread.queue(move |mut s| {
                s.as_mut().set_busy(false);
                match r {
                    Ok(hits) => {
                        let list: Vec<Value> = hits
                            .iter()
                            .filter_map(|h| {
                                let a = &h.attributes;
                                let f = a.files.first()?;
                                let title = a.release.clone().or(f.file_name.clone()).unwrap_or_else(|| "Subtitle".into());
                                let info: Vec<String> = [
                                    a.language.as_ref().map(|l| l.to_uppercase()),
                                    a.download_count.map(|n| format!("{n} downloads")),
                                ]
                                .into_iter()
                                .flatten()
                                .collect();
                                Some(json!({"fileId": f.file_id, "fileName": f.file_name.clone().unwrap_or_else(|| "subtitle".into()),
                                            "title": title, "info": info.join(" · ")}))
                            })
                            .collect();
                        if list.is_empty() {
                            s.as_mut().set_status(QString::from("No subtitles found."));
                        }
                        s.set_hits(QString::from(&Value::Array(list).to_string()));
                    }
                    Err(e) => s.set_status(QString::from(&e.to_string())),
                }
            });
        });
    }

    pub fn download(mut self: Pin<&mut Self>, file_id: i64, file_name: &QString) {
        let s = settings();
        let password = os_password();
        if s.os_user.is_empty() || password.is_empty() {
            self.set_status(QString::from("Add your OpenSubtitles username and password in Settings → Subtitles."));
            return;
        }
        self.as_mut().set_busy(true);
        self.as_mut().set_status(QString::from("Downloading…"));
        let name = file_name.to_string();
        let os = OpenSubtitles::new(&s.os_key);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = os.download(file_id, &name, &s.os_user, &password, &paths::cache_dir().join("subtitles")).await;
            let _ = thread.queue(move |mut s| {
                s.as_mut().set_busy(false);
                match r {
                    Ok(file) => {
                        let file = QString::from(&file.to_string_lossy().into_owned());
                        if let Some(t) = player::THREAD.get() {
                            let _ = t.queue(move |p| p.add_subtitle(&file));
                        }
                        s.as_mut().set_status(QString::default());
                        s.added();
                    }
                    Err(e) => s.set_status(QString::from(&e.to_string())),
                }
            });
        });
    }
}
