//! Settings the player reads. Until `kinora_core::prefs` exists this returns the Mac defaults
//! (Prefs.swift); swap the body of [`settings`] and [`keymap`] then.
use cxx_qt_lib::QString;

pub struct Settings {
    pub hwdec: &'static str,
    pub scale_quality: &'static str,
    pub tone_mapping: &'static str,
    pub deinterlace: bool,
    pub interpolation: bool,
    pub screenshot_format: &'static str,
    pub default_volume: f64,
    pub remember_volume: bool,
    pub last_volume: f64,
    pub volume_step: i32,
    pub normalize_audio: bool,
    pub eq_preset: &'static str,
    pub audio_channels: &'static str,
    pub alang: &'static str,
    pub slang: &'static str,
    pub sub_auto: &'static str,
    pub sub_font: &'static str,
    pub sub_size: f64,
    pub sub_color: &'static str,
    pub sub_border_color: &'static str,
    pub sub_border_size: f64,
    pub sub_background: bool,
    pub sub_bold: bool,
    pub sub_override_ass: bool,
    pub cache_mb: i64,
    pub extra_mpv: &'static str,
    pub autoplay_next: bool,
    pub seek_step: i32,
    pub seek_long_step: i32,
    pub default_speed: f64,
    pub hide_delay: f64,
    /// Enabled plugin scripts (step 4). Keys are forwarded to mpv only when there are some.
    pub scripts: Vec<String>,
}

/// The one place the player reads settings from.
pub fn settings() -> Settings {
    Settings {
        hwdec: "auto-safe",
        scale_quality: "standard",
        tone_mapping: "auto",
        deinterlace: false,
        interpolation: false,
        screenshot_format: "png",
        default_volume: 100.0,
        remember_volume: true,
        last_volume: 100.0,
        volume_step: 5,
        normalize_audio: false,
        eq_preset: "flat",
        audio_channels: "auto-safe",
        alang: "",
        slang: "",
        sub_auto: "fuzzy",
        sub_font: "",
        sub_size: 55.0,
        sub_color: "#FFFFFF",
        sub_border_color: "#000000",
        sub_border_size: 3.0,
        sub_background: false,
        sub_bold: false,
        sub_override_ass: false,
        cache_mb: 200,
        extra_mpv: "",
        autoplay_next: true,
        seek_step: 10,
        seek_long_step: 30,
        default_speed: 1.0,
        hide_delay: 2.5,
        scripts: Vec::new(),
    }
}

/// Player action → key name (Keymap.swift defaults). Same key names as the Mac app.
pub fn keymap() -> Vec<(&'static str, &'static str)> {
    vec![
        ("playPause", "space"),
        ("seekBack", "left"),
        ("seekForward", "right"),
        ("volumeUp", "up"),
        ("volumeDown", "down"),
        ("fullscreen", "f"),
        ("mute", "m"),
        ("next", "n"),
        ("queue", "p"),
        ("frameStep", "."),
        ("slower", "["),
        ("faster", "]"),
        ("screenshot", "s"),
        ("back", "esc"),
    ]
}

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        /// Read-only values QML needs: player settings, key bindings and the window environment.
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        #[qproperty(i32, seek_step, cxx_name = "seekStep", READ, CONSTANT)]
        #[qproperty(i32, seek_long_step, cxx_name = "seekLongStep", READ, CONSTANT)]
        #[qproperty(i32, volume_step, cxx_name = "volumeStep", READ, CONSTANT)]
        #[qproperty(f64, hide_delay, cxx_name = "hideDelay", READ, CONSTANT)]
        /// JSON object: key name → action name.
        #[qproperty(QString, keymap, READ, CONSTANT)]
        #[qproperty(bool, plugins, READ, CONSTANT)]
        /// A tiling compositor (Hyprland, Sway) manages the window; hide our window buttons.
        #[qproperty(bool, tiling, READ, CONSTANT)]
        #[qproperty(QString, version, READ, CONSTANT)]
        type Prefs = super::PrefsRust;
    }
}

pub struct PrefsRust {
    seek_step: i32,
    seek_long_step: i32,
    volume_step: i32,
    hide_delay: f64,
    keymap: QString,
    plugins: bool,
    tiling: bool,
    version: QString,
}

impl Default for PrefsRust {
    fn default() -> Self {
        let s = settings();
        let keys: serde_json::Map<String, serde_json::Value> =
            keymap().into_iter().map(|(a, k)| (k.to_owned(), a.into())).collect();
        let env = |k| std::env::var_os(k).is_some_and(|v| !v.is_empty());
        Self {
            seek_step: s.seek_step,
            seek_long_step: s.seek_long_step,
            volume_step: s.volume_step,
            hide_delay: s.hide_delay,
            keymap: QString::from(&serde_json::Value::Object(keys).to_string()),
            plugins: !s.scripts.is_empty(),
            tiling: env("HYPRLAND_INSTANCE_SIGNATURE") || env("SWAYSOCK"),
            version: QString::from(env!("CARGO_PKG_VERSION")),
        }
    }
}
