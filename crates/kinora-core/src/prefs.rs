//! Every user setting, saved as `settings.json` (port of Prefs.swift `Pref.defaults` plus the other stored keys).
//! JSON keys are the Mac UserDefaults names. Missing keys take the defaults; unknown keys are ignored.

use crate::playback::keymap::Keymap;
use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    // General
    pub appearance: String,
    /// Desktop colour theme: "system" or a theme id from qml/Theme.qml ("ambient", "daylight", …).
    /// Not a Mac key; `appearance` above stays for the Mac app's settings format.
    pub theme: String,
    /// Desktop style (shapes, fonts, layout): an id from Theme.styleOrder in qml/Theme.qml.
    pub style: String,
    /// Catppuccin style's flavour: "latte", "frappe", "macchiato" or "mocha".
    pub flavour: String,
    pub quit_on_close: bool,
    pub keep_awake: bool,
    pub auto_check_updates: bool,
    // Playback
    pub resume_mode: String,
    pub autoplay_next: bool,
    pub seek_step: i64,
    pub seek_long_step: i64,
    pub default_speed: f64,
    pub hide_delay: f64,
    // Video
    /// "auto-safe", "auto-copy" or "no" (Mac: "videotoolbox").
    pub hwdec: String,
    pub scale_quality: String,
    pub tone_mapping: String,
    pub deinterlace: bool,
    pub interpolation: bool,
    pub screenshot_format: String,
    // Audio
    pub default_volume: f64,
    pub remember_volume: bool,
    pub last_volume: f64,
    pub volume_step: i64,
    pub normalize_audio: bool,
    /// Night mode: compresses loud scenes so dialogue and explosions sit closer together. Replaces normalization.
    pub night_audio: bool,
    pub eq_preset: String,
    pub audio_channels: String,
    pub alang: String,
    // Subtitles
    pub slang: String,
    pub sub_auto: String,
    pub sub_font: String,
    pub sub_size: f64,
    pub sub_color: String,
    pub sub_border_color: String,
    pub sub_border_size: f64,
    pub sub_background: bool,
    pub sub_bold: bool,
    #[serde(rename = "subOverrideASS")]
    pub sub_override_ass: bool,
    // Library / advanced
    pub tmdb_language: String,
    pub keep_torrents: bool,
    pub sync_remove_missing: bool,
    #[serde(rename = "cacheMB")]
    pub cache_mb: i64,
    #[serde(rename = "extraMPV")]
    pub extra_mpv: String,
    // Not in Pref.defaults: kept by "Reset All Settings".
    pub tmdb_key: String,
    pub os_key: String,
    pub os_user: String,
    pub sub_search_lang: String,
    pub watched_folders: Vec<String>,
    /// Where films and series downloaded from paired devices go; empty = the default
    /// (`share::download::default_folder`).
    pub download_movies: String,
    pub download_series: String,
    /// How each watched folder's videos are filed (missing = Auto).
    pub folder_kinds: std::collections::HashMap<String, crate::library::models::FolderKind>,
    /// Plugin names, sorted.
    pub disabled_plugins: Vec<String>,
    /// Plugin options set in Settings → Plugins: plugin name → option key → value.
    pub plugin_options: std::collections::BTreeMap<String, std::collections::BTreeMap<String, String>>,
    pub keymap: Keymap,
}

impl Default for Settings {
    fn default() -> Self {
        let s = |v: &str| v.to_string();
        Settings {
            appearance: s("system"),
            theme: s("ambient"),
            style: s("ambient"),
            flavour: s("mocha"),
            quit_on_close: false,
            keep_awake: true,
            auto_check_updates: true,
            resume_mode: s("resume"),
            autoplay_next: true,
            seek_step: 10,
            seek_long_step: 30,
            default_speed: 1.0,
            hide_delay: 2.5,
            hwdec: s("auto-safe"),
            scale_quality: s("standard"),
            tone_mapping: s("auto"),
            deinterlace: false,
            interpolation: false,
            screenshot_format: s("png"),
            default_volume: 100.0,
            remember_volume: true,
            last_volume: 100.0,
            volume_step: 5,
            normalize_audio: false,
            night_audio: false,
            eq_preset: s("flat"),
            audio_channels: s("auto-safe"),
            alang: s(""),
            slang: s(""),
            sub_auto: s("fuzzy"),
            sub_font: s(""),
            sub_size: 55.0,
            sub_color: s("#FFFFFF"),
            sub_border_color: s("#000000"),
            sub_border_size: 3.0,
            sub_background: false,
            sub_bold: false,
            sub_override_ass: false,
            tmdb_language: s("en-US"),
            keep_torrents: false,
            sync_remove_missing: true,
            cache_mb: 200,
            extra_mpv: s(""),
            tmdb_key: s(""),
            os_key: s(""),
            os_user: s(""),
            sub_search_lang: s("en"),
            watched_folders: vec![],
            download_movies: s(""),
            download_series: s(""),
            folder_kinds: Default::default(),
            disabled_plugins: vec![],
            plugin_options: Default::default(),
            keymap: Keymap::default(),
        }
    }
}

impl Settings {
    /// `paths::settings_file()`; missing or broken file → defaults.
    pub fn load(file: &Path) -> Self {
        crate::load_json(file)
    }

    pub fn save(&self, file: &Path) -> crate::Result<()> {
        crate::save_json(file, self)
    }

    /// "Reset All Settings": every `Pref.defaults` key goes back to its default. Keys, logins, watched folders,
    /// disabled plugins and shortcuts are kept.
    pub fn reset(&mut self) {
        let d = Settings::default();
        *self = Settings {
            tmdb_key: std::mem::take(&mut self.tmdb_key),
            os_key: std::mem::take(&mut self.os_key),
            os_user: std::mem::take(&mut self.os_user),
            sub_search_lang: std::mem::take(&mut self.sub_search_lang),
            watched_folders: std::mem::take(&mut self.watched_folders),
            folder_kinds: std::mem::take(&mut self.folder_kinds),
            disabled_plugins: std::mem::take(&mut self.disabled_plugins),
            plugin_options: std::mem::take(&mut self.plugin_options),
            keymap: std::mem::take(&mut self.keymap),
            ..d
        };
    }

    /// Start volume: the last one when "remember volume" is on, else the default.
    pub fn start_volume(&self) -> f64 {
        if self.remember_volume {
            self.last_volume
        } else {
            self.default_volume
        }
    }
}

/// Equalizer presets as ffmpeg `equalizer` filter chains (frequency, width, gain in dB).
pub fn eq_preset(name: &str) -> Option<&'static str> {
    Some(match name {
        "bass" => "equalizer=f=60:t=q:w=1:g=6,equalizer=f=170:t=q:w=1:g=4",
        "treble" => "equalizer=f=4000:t=q:w=1:g=4,equalizer=f=10000:t=q:w=1:g=6",
        "vocal" => {
            "equalizer=f=100:t=q:w=1:g=-3,equalizer=f=1000:t=q:w=1:g=4,equalizer=f=3000:t=q:w=1:g=3"
        }
        "loudness" => {
            "equalizer=f=60:t=q:w=1:g=5,equalizer=f=170:t=q:w=1:g=3,equalizer=f=4000:t=q:w=1:g=3,equalizer=f=10000:t=q:w=1:g=5"
        }
        _ => return None,
    })
}

/// mpv properties for the user's settings, in the order MPVPlayer.applyPrefs sets them (`extraMPV` lines last).
/// Set each with `mpv_set_property_string`. Safe to apply any time.
pub fn mpv_options(s: &Settings) -> Vec<(String, String)> {
    let flag = |b: bool| if b { "yes" } else { "no" };
    let scaler = match s.scale_quality.as_str() {
        "fast" => "bilinear",
        "high" => "ewa_lanczossharp",
        _ => "spline36",
    };
    let mut af = vec![];
    if s.night_audio {
        af.push("lavfi=[acompressor=threshold=0.0625:ratio=6:attack=20:release=250:makeup=4]".to_string());
    } else if s.normalize_audio {
        af.push("dynaudnorm".to_string());
    }
    if let Some(eq) = eq_preset(&s.eq_preset) {
        af.push(format!("lavfi=[{eq}]"));
    }
    let o: Vec<(&str, String)> = vec![
        ("hwdec", s.hwdec.clone()),
        ("deinterlace", flag(s.deinterlace).into()),
        ("tone-mapping", s.tone_mapping.clone()),
        ("scale", scaler.into()),
        ("cscale", scaler.into()),
        ("interpolation", flag(s.interpolation).into()),
        (
            "video-sync",
            if s.interpolation {
                "display-resample"
            } else {
                "audio"
            }
            .into(),
        ),
        ("audio-channels", s.audio_channels.clone()),
        ("af", af.join(",")),
        ("alang", s.alang.clone()),
        ("slang", s.slang.clone()),
        ("script-opts", crate::playback::plugins::script_opts(&s.plugin_options)),
        ("sub-auto", s.sub_auto.clone()),
        (
            "sub-font",
            if s.sub_font.is_empty() {
                "sans-serif".into()
            } else {
                s.sub_font.clone()
            },
        ),
        ("sub-font-size", (s.sub_size as i64).to_string()),
        ("sub-color", s.sub_color.clone()),
        ("sub-border-color", s.sub_border_color.clone()),
        ("sub-border-size", format!("{:?}", s.sub_border_size)),
        (
            "sub-back-color",
            if s.sub_background {
                "#99000000"
            } else {
                "#00000000"
            }
            .into(),
        ),
        ("sub-bold", flag(s.sub_bold).into()),
        (
            "sub-ass-override",
            if s.sub_override_ass { "force" } else { "no" }.into(),
        ),
        ("demuxer-max-bytes", format!("{}MiB", s.cache_mb.max(50))),
    ];
    let mut out: Vec<(String, String)> = o.into_iter().map(|(k, v)| (k.to_string(), v)).collect();
    for line in s.extra_mpv.lines() {
        let t = line.trim();
        if t.starts_with('#') {
            continue;
        }
        if let Some((k, v)) = t.split_once('=') {
            out.push((k.trim().to_string(), v.trim().to_string()));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_match_mac_except_hwdec() {
        let s = Settings::default();
        assert_eq!(s.hwdec, "auto-safe");
        assert_eq!(
            (s.seek_step, s.seek_long_step, s.volume_step, s.cache_mb),
            (10, 30, 5, 200)
        );
        assert_eq!(
            (s.sub_size, s.hide_delay, s.default_speed),
            (55.0, 2.5, 1.0)
        );
        assert!(s.keep_awake && s.autoplay_next && s.sync_remove_missing && !s.keep_torrents);
        assert_eq!(s.sub_search_lang, "en");
    }

    #[test]
    fn theme_defaults_to_ambient_and_any_value_is_kept() {
        assert_eq!(Settings::default().theme, "ambient");
        assert_eq!(Settings::default().style, "ambient");
        // Unknown ids are stored as they are; the QML side shows Ambient for them.
        let s: Settings = serde_json::from_str(r#"{"theme":"no-such-theme"}"#).unwrap();
        assert_eq!(s.theme, "no-such-theme");
        assert!(serde_json::to_string(&s).unwrap().contains(r#""theme":"no-such-theme""#));
    }

    #[test]
    fn flavour_defaults_to_mocha_and_is_kept() {
        assert_eq!(Settings::default().flavour, "mocha");
        let s: Settings = serde_json::from_str(r#"{"flavour":"latte"}"#).unwrap();
        assert_eq!(s.flavour, "latte");
        assert!(serde_json::to_string(&s).unwrap().contains(r#""flavour":"latte""#));
    }

    #[test]
    fn missing_keys_take_defaults_and_unknown_keys_are_ignored() {
        let s: Settings =
            serde_json::from_str(r#"{"seekStep":5,"cacheMB":64,"somethingNew":1}"#).unwrap();
        assert_eq!((s.seek_step, s.cache_mb), (5, 64));
        assert_eq!(s.hwdec, "auto-safe");
    }

    #[test]
    fn round_trip_through_file() {
        let dir = tempfile::tempdir().unwrap();
        let f = dir.path().join("settings.json");
        assert_eq!(Settings::load(&f), Settings::default());
        let mut s = Settings {
            sub_override_ass: true,
            watched_folders: vec!["/m".into()],
            ..Default::default()
        };
        s.keymap.set(Some("k"), crate::playback::keymap::Action::PlayPause);
        s.save(&f).unwrap();
        assert!(
            std::fs::read_to_string(&f)
                .unwrap()
                .contains("subOverrideASS")
        );
        assert_eq!(Settings::load(&f), s);
    }

    #[test]
    fn reset_keeps_keys_folders_and_shortcuts() {
        let mut s = Settings {
            hwdec: "no".into(),
            seek_step: 3,
            tmdb_key: "abc".into(),
            os_user: "me".into(),
            watched_folders: vec!["/m".into()],
            disabled_plugins: vec!["x".into()],
            ..Default::default()
        };
        s.keymap.set(Some("k"), crate::playback::keymap::Action::PlayPause);
        let kept = s.clone();
        s.reset();
        assert_eq!((s.hwdec.as_str(), s.seek_step), ("auto-safe", 10));
        assert_eq!(
            (
                s.tmdb_key,
                s.os_user,
                s.watched_folders,
                s.disabled_plugins,
                s.keymap
            ),
            (
                kept.tmdb_key,
                kept.os_user,
                kept.watched_folders,
                kept.disabled_plugins,
                kept.keymap
            )
        );
    }

    fn get<'a>(o: &'a [(String, String)], k: &str) -> Vec<&'a str> {
        o.iter()
            .filter(|(n, _)| n == k)
            .map(|(_, v)| v.as_str())
            .collect()
    }

    #[test]
    fn mpv_options_from_defaults() {
        let o = mpv_options(&Settings::default());
        assert_eq!(get(&o, "hwdec"), ["auto-safe"]);
        assert_eq!(get(&o, "scale"), ["spline36"]);
        assert_eq!(get(&o, "video-sync"), ["audio"]);
        assert_eq!(get(&o, "af"), [""]);
        assert_eq!(get(&o, "sub-font"), ["sans-serif"]);
        assert_eq!(get(&o, "sub-font-size"), ["55"]);
        assert_eq!(get(&o, "sub-border-size"), ["3.0"]);
        assert_eq!(get(&o, "sub-back-color"), ["#00000000"]);
        assert_eq!(get(&o, "sub-ass-override"), ["no"]);
        assert_eq!(get(&o, "demuxer-max-bytes"), ["200MiB"]);
    }

    #[test]
    fn mpv_options_from_changed_settings() {
        let s = Settings {
            scale_quality: "high".into(),
            interpolation: true,
            normalize_audio: true,
            eq_preset: "bass".into(),
            sub_font: "Inter".into(),
            sub_size: 40.7,
            sub_background: true,
            sub_override_ass: true,
            cache_mb: 10,
            extra_mpv: "# comment=1\n  profile = gpu-hq \n\nnoequals\nloop-file=inf".into(),
            ..Default::default()
        };
        let o = mpv_options(&s);
        assert_eq!(get(&o, "scale"), ["ewa_lanczossharp"]);
        assert_eq!(get(&o, "cscale"), ["ewa_lanczossharp"]);
        assert_eq!(get(&o, "interpolation"), ["yes"]);
        assert_eq!(get(&o, "video-sync"), ["display-resample"]);
        assert_eq!(
            get(&o, "af"),
            ["dynaudnorm,lavfi=[equalizer=f=60:t=q:w=1:g=6,equalizer=f=170:t=q:w=1:g=4]"]
        );
        let night = mpv_options(&Settings { night_audio: true, ..s.clone() });
        assert!(get(&night, "af")[0].starts_with("lavfi=[acompressor="));
        assert!(!get(&night, "af")[0].contains("dynaudnorm"));
        assert_eq!(get(&o, "sub-font"), ["Inter"]);
        assert_eq!(get(&o, "sub-font-size"), ["40"]);
        assert_eq!(get(&o, "sub-back-color"), ["#99000000"]);
        assert_eq!(get(&o, "sub-ass-override"), ["force"]);
        assert_eq!(get(&o, "demuxer-max-bytes"), ["50MiB"]);
        assert_eq!(
            &o[o.len() - 2..],
            [
                ("profile".into(), "gpu-hq".into()),
                ("loop-file".into(), "inf".into())
            ]
        );
        assert!(get(&o, "# comment").is_empty());
        assert_eq!(
            get(
                &mpv_options(&Settings {
                    scale_quality: "fast".into(),
                    ..Default::default()
                }),
                "scale"
            ),
            ["bilinear"]
        );
        for p in ["treble", "vocal", "loudness"] {
            assert!(eq_preset(p).is_some());
        }
        assert!(eq_preset("flat").is_none());
    }
}
