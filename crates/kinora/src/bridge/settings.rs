//! The user's settings (`settings.json`, kinora_core::prefs) and the `Prefs` QML singleton.
//! Rust code reads them with [`settings`] and changes them with [`update`], which saves and refreshes QML.
use core::pin::Pin;
use cxx_qt::{CxxQtType, CxxQtThread, Threading};
use cxx_qt_lib::QString;
use kinora_core::playback::keymap::{self, Action};
use kinora_core::{paths, playback::plugins, prefs::Settings, services::plugin_store, services::updater};
use std::sync::{LazyLock, Mutex, OnceLock};

static SETTINGS: LazyLock<Mutex<Settings>> = LazyLock::new(|| Mutex::new(Settings::load(&paths::settings_file())));
static THREAD: OnceLock<CxxQtThread<qobject::Prefs>> = OnceLock::new();

/// A copy of the current settings.
pub fn settings() -> Settings {
    SETTINGS.lock().unwrap().clone()
}

/// Changes the settings, saves them and tells QML.
pub fn update(f: impl FnOnce(&mut Settings)) {
    update_quiet(f);
    if let Some(t) = THREAD.get() {
        let _ = t.queue(|p| p.refresh());
    }
}

/// `update` without telling QML (no `applyPrefs`), for values QML does not show such as the last volume.
pub fn update_quiet(f: impl FnOnce(&mut Settings)) {
    let mut s = SETTINGS.lock().unwrap();
    f(&mut s);
    if let Err(e) = s.save(&paths::settings_file()) {
        eprintln!("kinora: could not save settings: {e}");
    }
}

/// Enabled plugin scripts for mpv's `scripts` option.
pub fn plugin_paths() -> Vec<String> {
    plugins::enabled_paths(&paths::plugins_dir(), &settings().disabled_plugins)
}

fn secret() -> Option<keyring::Entry> {
    let service = if cfg!(target_os = "macos") { "app.lumen.player" } else { "kinora" };
    keyring::Entry::new(service, "opensubtitles-password").ok()
}

/// The OpenSubtitles password from the system keyring ("" when none).
pub fn os_password() -> String {
    secret().and_then(|e| e.get_password().ok()).unwrap_or_default()
}

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        /// Settings for QML. `values` is the whole settings.json object; change keys with `set`.
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        #[qproperty(QString, values)]
        #[qproperty(i32, seek_step, cxx_name = "seekStep")]
        #[qproperty(i32, seek_long_step, cxx_name = "seekLongStep")]
        #[qproperty(i32, volume_step, cxx_name = "volumeStep")]
        #[qproperty(f64, hide_delay, cxx_name = "hideDelay")]
        /// JSON object: key name → action id (for the player).
        #[qproperty(QString, keymap)]
        /// JSON [{id, title, key}] for Settings → Shortcuts; key is the display name.
        #[qproperty(QString, shortcuts)]
        /// A tiling compositor (Hyprland, Sway) manages the window; hide our window buttons.
        #[qproperty(bool, tiling, READ, CONSTANT)]
        #[qproperty(QString, version, READ, CONSTANT)]
        /// Self-install: -1 idle, 0..1 downloading, 1 installing.
        #[qproperty(f64, update_progress, cxx_name = "updateProgress")]
        type Prefs = super::PrefsRust;

        /// Result of "Check for Updates": `url` is the release page when a newer version exists;
        /// `installable` when `installUpdate` can install it. Also reports a failed install.
        #[qsignal]
        #[cxx_name = "updateChecked"]
        fn update_checked(self: Pin<&mut Prefs>, title: &QString, text: &QString, url: &QString, installable: bool);
        /// Result of `checkTmdb` / `checkOpenSubtitles`: `service` is "tmdb" or "opensubtitles".
        #[qsignal]
        #[cxx_name = "keyChecked"]
        fn key_checked(self: Pin<&mut Prefs>, service: &QString, ok: bool, message: &QString);
        /// Answer to `storeLoad`: the catalogue as JSON [{name, title, version, author, description,
        /// homepage}], or `error` when it could not be loaded.
        #[qsignal]
        #[cxx_name = "storeLoaded"]
        fn store_loaded(self: Pin<&mut Prefs>, plugins: &QString, error: &QString);
        /// Answer to `storeInstall`: `error` is empty when the plugin was installed.
        #[qsignal]
        #[cxx_name = "storeInstalled"]
        fn store_installed(self: Pin<&mut Prefs>, name: &QString, error: &QString);
        /// The new version is installed and starts once this one quits.
        #[qsignal]
        #[cxx_name = "updateInstalled"]
        fn update_installed(self: Pin<&mut Prefs>);

        /// Sets one setting; `json` is the JSON-encoded value (e.g. `true`, `"auto-safe"`, `10`).
        #[qinvokable]
        fn set(self: Pin<&mut Prefs>, key: &QString, json: &QString);
        /// "Reset All Settings".
        #[qinvokable]
        fn reset(self: Pin<&mut Prefs>);
        /// Binds `key` (a key name, see Theme.keyName) to action `action`.
        #[qinvokable]
        fn bind(self: Pin<&mut Prefs>, action: &QString, key: &QString);
        #[qinvokable]
        #[cxx_name = "resetKeys"]
        fn reset_keys(self: Pin<&mut Prefs>);
        /// JSON [{name, enabled, title, version, author, description, options: [{key, label, type, value}]}]
        /// of the plugins in the Plugins folder; `title` falls back to the name, `value` to the default.
        #[qinvokable]
        #[cxx_name = "pluginList"]
        fn plugin_list(self: &Prefs) -> QString;
        #[qinvokable]
        #[cxx_name = "setPluginEnabled"]
        fn set_plugin_enabled(self: Pin<&mut Prefs>, name: &QString, on: bool);
        /// Sets a plugin option ("" = back to the plugin's default); plugins get it as `script-opts`.
        #[qinvokable]
        #[cxx_name = "setPluginOption"]
        fn set_plugin_option(self: Pin<&mut Prefs>, name: &QString, key: &QString, value: &QString);
        /// Copies a plugin (a .lua / .js file, a folder or a .zip; path or file: URL) into the Plugins
        /// folder. Returns JSON {name} when it worked, else {error}.
        #[qinvokable]
        #[cxx_name = "installPlugin"]
        fn install_plugin(self: &Prefs, source: &QString) -> QString;
        /// Loads the plugin store's catalogue; answers with `storeLoaded`.
        #[qinvokable]
        #[cxx_name = "storeLoad"]
        fn store_load(self: Pin<&mut Prefs>);
        /// Downloads, checks and installs a plugin from the last loaded catalogue; answers with `storeInstalled`.
        #[qinvokable]
        #[cxx_name = "storeInstall"]
        fn store_install(self: Pin<&mut Prefs>, name: &QString);
        /// Deletes a plugin and forgets its on/off state and options. Returns "" or the reason it failed.
        #[qinvokable]
        #[cxx_name = "removePlugin"]
        fn remove_plugin(self: &Prefs, name: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "openPluginsFolder"]
        fn open_plugins_folder(self: &Prefs);
        #[qinvokable]
        #[cxx_name = "showDataFolder"]
        fn show_data_folder(self: &Prefs);
        #[qinvokable]
        #[cxx_name = "clearTorrentCache"]
        fn clear_torrent_cache(self: &Prefs);
        /// The OpenSubtitles password from the system keyring ("" when none).
        #[qinvokable]
        #[cxx_name = "osPassword"]
        fn os_password(self: &Prefs) -> QString;
        #[qinvokable]
        #[cxx_name = "setOsPassword"]
        fn set_os_password(self: &Prefs, password: &QString);
        /// Looks for a newer release; `silent` skips the "up to date" and error results.
        #[qinvokable]
        #[cxx_name = "checkUpdates"]
        fn check_updates(self: Pin<&mut Prefs>, silent: bool);
        /// Asks TMDB whether `key` works (the caller has saved it); answers with `keyChecked`.
        #[qinvokable]
        #[cxx_name = "checkTmdb"]
        fn check_tmdb(self: Pin<&mut Prefs>, key: &QString);
        /// Checks the saved OpenSubtitles key, and the login when a username is set; answers with `keyChecked`.
        #[qinvokable]
        #[cxx_name = "checkOpenSubtitles"]
        fn check_open_subtitles(self: Pin<&mut Prefs>);
        /// Downloads, checks and installs the release found by the last `checkUpdates`.
        #[qinvokable]
        #[cxx_name = "installUpdate"]
        fn install_update(self: Pin<&mut Prefs>);
    }

    impl cxx_qt::Threading for Prefs {}
    impl cxx_qt::Initialize for Prefs {}
}

pub struct PrefsRust {
    values: QString,
    seek_step: i32,
    seek_long_step: i32,
    volume_step: i32,
    hide_delay: f64,
    keymap: QString,
    shortcuts: QString,
    tiling: bool,
    version: QString,
    update_progress: f64,
    /// The installer asset and its SHA-256 from the last check, plus the release page.
    pending: Option<(updater::Asset, String, String)>,
    /// The plugin store's catalogue from the last `store_load`.
    store: Vec<plugin_store::Listing>,
}

impl Default for PrefsRust {
    fn default() -> Self {
        let env = |k| std::env::var_os(k).is_some_and(|v| !v.is_empty());
        Self {
            values: QString::default(),
            seek_step: 0,
            seek_long_step: 0,
            volume_step: 0,
            hide_delay: 0.0,
            keymap: QString::default(),
            shortcuts: QString::default(),
            tiling: env("HYPRLAND_INSTANCE_SIGNATURE") || env("SWAYSOCK"),
            version: QString::from(env!("CARGO_PKG_VERSION")),
            update_progress: -1.0,
            pending: None,
            store: Vec::new(),
        }
    }
}

impl cxx_qt::Initialize for qobject::Prefs {
    fn initialize(self: Pin<&mut Self>) {
        let _ = THREAD.set(self.qt_thread());
        self.refresh();
    }
}

impl qobject::Prefs {
    /// Publishes the current settings to QML.
    fn refresh(mut self: Pin<&mut Self>) {
        let s = settings();
        let keys: serde_json::Map<String, serde_json::Value> = Action::ALL
            .iter()
            .filter_map(|a| Some((s.keymap.key_name(*a)?.to_owned(), a.id().into())))
            .collect();
        let shortcuts: Vec<serde_json::Value> = Action::ALL
            .iter()
            .map(|a| serde_json::json!({"id": a.id(), "title": a.title(), "key": keymap::display(s.keymap.key_name(*a))}))
            .collect();
        self.as_mut().set_values(QString::from(&serde_json::to_string(&s).unwrap_or_default()));
        self.as_mut().set_seek_step(s.seek_step as i32);
        self.as_mut().set_seek_long_step(s.seek_long_step as i32);
        self.as_mut().set_volume_step(s.volume_step as i32);
        self.as_mut().set_hide_delay(s.hide_delay);
        self.as_mut().set_keymap(QString::from(&serde_json::Value::Object(keys).to_string()));
        self.set_shortcuts(QString::from(&serde_json::Value::Array(shortcuts).to_string()));
    }

    pub fn set(self: Pin<&mut Self>, key: &QString, json: &QString) {
        let Ok(value) = serde_json::from_str::<serde_json::Value>(&json.to_string()) else { return };
        let key = key.to_string();
        update(|s| {
            let mut obj = serde_json::to_value(&*s).unwrap_or_default();
            obj[key.as_str()] = value;
            match serde_json::from_value(obj) {
                Ok(new) => *s = new,
                Err(e) => eprintln!("kinora: bad value for setting {key}: {e}"),
            }
        });
    }

    pub fn reset(self: Pin<&mut Self>) {
        update(Settings::reset);
    }

    pub fn bind(self: Pin<&mut Self>, action: &QString, key: &QString) {
        let (action, key) = (action.to_string(), key.to_string());
        if let Some(a) = Action::ALL.into_iter().find(|a| a.id() == action) {
            update(|s| s.keymap.set((!key.is_empty()).then_some(key.as_str()), a));
        }
    }

    pub fn reset_keys(self: Pin<&mut Self>) {
        update(|s| s.keymap.reset());
    }

    pub fn plugin_list(&self) -> QString {
        let s = settings();
        let list: Vec<serde_json::Value> = plugins::discover(&paths::plugins_dir())
            .into_iter()
            .map(|p| {
                let m = p.manifest;
                let set = s.plugin_options.get(&p.name);
                let options: Vec<serde_json::Value> = m
                    .options
                    .iter()
                    .map(|o| {
                        let value = set.and_then(|v| v.get(&o.key)).unwrap_or(&o.default);
                        serde_json::json!({"key": o.key, "label": o.label, "type": o.kind, "value": value})
                    })
                    .collect();
                serde_json::json!({
                    "name": p.name, "enabled": !s.disabled_plugins.contains(&p.name),
                    "title": if m.title.is_empty() { &p.name } else { &m.title },
                    "version": m.version, "author": m.author, "description": m.description, "options": options,
                })
            })
            .collect();
        QString::from(&serde_json::Value::Array(list).to_string())
    }

    pub fn set_plugin_enabled(self: Pin<&mut Self>, name: &QString, on: bool) {
        let name = name.to_string();
        update(|s| {
            s.disabled_plugins.retain(|n| *n != name);
            if !on {
                s.disabled_plugins.push(name);
                s.disabled_plugins.sort();
            }
        });
    }

    pub fn set_plugin_option(self: Pin<&mut Self>, name: &QString, key: &QString, value: &QString) {
        let (name, key, value) = (name.to_string(), key.to_string(), value.to_string());
        update(|s| {
            let opts = s.plugin_options.entry(name.clone()).or_default();
            if value.is_empty() {
                opts.remove(&key);
            } else {
                opts.insert(key, value);
            }
            if opts.is_empty() {
                s.plugin_options.remove(&name);
            }
        });
    }

    pub fn install_plugin(&self, source: &QString) -> QString {
        let path = super::player::normalize_target(&source.to_string());
        match plugins::install(std::path::Path::new(&path), &paths::plugins_dir()) {
            Ok(name) => QString::from(&serde_json::json!({"name": name}).to_string()),
            Err(e) => QString::from(&serde_json::json!({"error": e.to_string()}).to_string()),
        }
    }

    pub fn store_load(self: Pin<&mut Self>) {
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = plugin_store::catalogue().await;
            let _ = thread.queue(move |mut p| match r {
                Ok(list) => {
                    let json = serde_json::to_string(&list).unwrap_or_default();
                    p.as_mut().rust_mut().store = list;
                    p.store_loaded(&QString::from(&json), &QString::default());
                }
                Err(e) => p.store_loaded(&QString::from("[]"), &QString::from(&e.to_string())),
            });
        });
    }

    pub fn store_install(self: Pin<&mut Self>, name: &QString) {
        let Some(listing) = self.rust().store.iter().find(|l| l.name == name.to_string()).cloned() else { return };
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = plugin_store::get(&listing, &paths::plugins_dir()).await;
            let _ = thread.queue(move |p| {
                let error = r.err().map(|e| e.to_string()).unwrap_or_default();
                p.store_installed(&QString::from(&listing.name), &QString::from(&error));
            });
        });
    }

    pub fn remove_plugin(&self, name: &QString) -> QString {
        let name = name.to_string();
        if let Err(e) = plugins::remove(&paths::plugins_dir(), &name) {
            return QString::from(&e.to_string());
        }
        update(|s| {
            s.disabled_plugins.retain(|n| *n != name);
            s.plugin_options.remove(&name);
        });
        QString::default()
    }

    pub fn open_plugins_folder(&self) {
        let dir = paths::plugins_dir();
        let _ = std::fs::create_dir_all(&dir);
        let _ = opener::open(&dir);
    }

    pub fn show_data_folder(&self) {
        let dir = paths::data_dir();
        let _ = std::fs::create_dir_all(&dir);
        let _ = opener::open(&dir);
    }

    pub fn clear_torrent_cache(&self) {
        let _ = std::fs::remove_dir_all(paths::cache_dir().join("torrents"));
    }

    pub fn os_password(&self) -> QString {
        QString::from(&os_password())
    }

    pub fn set_os_password(&self, password: &QString) {
        let Some(e) = secret() else { return };
        let p = password.to_string();
        // Clearing a password that was never saved is not an error.
        let r = if p.is_empty() { e.delete_credential().or(Ok(())) } else { e.set_password(&p) };
        if let Err(err) = r {
            eprintln!("kinora: could not save the OpenSubtitles password: {err}");
        }
    }

    pub fn check_updates(self: Pin<&mut Self>, silent: bool) {
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = updater::latest().await;
            let _ = thread.queue(move |mut p| {
                let current = env!("CARGO_PKG_VERSION");
                let (title, text, url, installable) = match r {
                    Ok(rel) if updater::is_newer(&rel.tag_name, current) => {
                        let found = updater::installer(&rel).filter(|_| updater::can_install());
                        let text = if found.is_some() {
                            format!("You have {current}. Kinora downloads the new version, installs it and restarts.")
                        } else {
                            format!("You have {current}. Download the new version from the release page.")
                        };
                        let installable = found.is_some();
                        p.as_mut().rust_mut().pending = found.map(|(a, sha)| (a, sha, rel.html_url.clone()));
                        (format!("Kinora {} is available", rel.tag_name), text, rel.html_url, installable)
                    }
                    _ if silent => return,
                    Ok(_) => ("You are up to date".into(), format!("Kinora {current} is the latest version."), String::new(), false),
                    Err(e) => (
                        "Could not check for updates".into(),
                        match e {
                            kinora_core::Error::Offline => "Check your internet connection and try again.".into(),
                            other => other.to_string(),
                        },
                        String::new(),
                        false,
                    ),
                };
                p.update_checked(&QString::from(&title), &QString::from(&text), &QString::from(&url), installable);
            });
        });
    }

    pub fn check_tmdb(self: Pin<&mut Self>, key: &QString) {
        let s = settings();
        let tmdb = kinora_core::services::tmdb::Tmdb::new(&key.to_string(), &s.tmdb_language, paths::images_dir());
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = if tmdb.has_key() { tmdb.check().await } else { Err(kinora_core::Error::Message("Paste a key first.".into())) };
            let (ok, text) = match r {
                Ok(()) => (true, "The key works.".to_string()),
                Err(kinora_core::Error::Offline) => (false, "Saved, but TMDB could not be reached to check it.".into()),
                Err(e) => (false, e.to_string()),
            };
            let _ = thread.queue(move |p| p.key_checked(&QString::from("tmdb"), ok, &QString::from(&text)));
        });
    }

    pub fn check_open_subtitles(self: Pin<&mut Self>) {
        let s = settings();
        let (key, user) = (s.os_key.trim().to_string(), s.os_user.clone());
        let password = os_password();
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let r = if key.is_empty() {
                Err(kinora_core::Error::Message("Paste your API key first.".into()))
            } else {
                kinora_core::services::opensubs::OpenSubtitles::new(&key).check(&user, &password).await
            };
            let (ok, text) = match r {
                Ok(t) => (true, t),
                Err(kinora_core::Error::Offline) => (false, "Saved, but OpenSubtitles could not be reached to check it.".into()),
                Err(e) => (false, e.to_string()),
            };
            let _ = thread.queue(move |p| p.key_checked(&QString::from("opensubtitles"), ok, &QString::from(&text)));
        });
    }

    pub fn install_update(mut self: Pin<&mut Self>) {
        if self.update_progress >= 0.0 {
            return;
        }
        let Some((asset, sha, page)) = self.as_mut().rust_mut().pending.take() else { return };
        self.as_mut().set_update_progress(0.0);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let mut shown = 0u64;
            let progress = |done: u64, total: u64| {
                // Whole percents only: a queue call per network chunk would flood the UI thread.
                let pct = done * 100 / total.max(1);
                if pct != shown {
                    shown = pct;
                    let _ = thread.queue(move |p| p.set_update_progress(pct.min(99) as f64 / 100.0));
                }
            };
            let r = match updater::download(&asset, &sha, progress).await {
                Ok(file) => {
                    let _ = thread.queue(|p| p.set_update_progress(1.0));
                    // Unpacking and copying the app takes a few seconds: keep it off the runtime.
                    tokio::task::spawn_blocking(move || updater::install(&file))
                        .await
                        .unwrap_or_else(|e| Err(kinora_core::Error::Message(e.to_string())))
                }
                Err(e) => Err(e),
            };
            let _ = thread.queue(move |mut p| match r {
                Ok(()) => p.update_installed(),
                Err(e) => {
                    p.as_mut().set_update_progress(-1.0);
                    let text = format!("{e} You can download it from the release page instead.");
                    p.update_checked(&QString::from("Could not install the update"), &QString::from(&text), &QString::from(&page), false);
                }
            });
        });
    }
}
