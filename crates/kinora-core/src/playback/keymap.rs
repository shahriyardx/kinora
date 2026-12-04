//! Player actions that can be bound to a key in Settings → Shortcuts (port of Keymap.swift).
//!
//! Key names are platform-neutral: "space", "left", "right", "up", "down", "esc", "return", "tab",
//! "delete" (Backspace), or a single lowercase character. The UI maps its key events to these names.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    PlayPause,
    SeekBack,
    SeekForward,
    VolumeUp,
    VolumeDown,
    Fullscreen,
    Mute,
    Next,
    Queue,
    FrameStep,
    FrameBackStep,
    Slower,
    Faster,
    Screenshot,
    Back,
}

use Action::*;

impl Action {
    pub const ALL: [Action; 15] = [
        PlayPause,
        SeekBack,
        SeekForward,
        VolumeUp,
        VolumeDown,
        Fullscreen,
        Mute,
        Next,
        Queue,
        FrameStep,
        FrameBackStep,
        Slower,
        Faster,
        Screenshot,
        Back,
    ];

    /// Stable id stored in settings ("playPause").
    pub fn id(self) -> &'static str {
        match self {
            PlayPause => "playPause",
            SeekBack => "seekBack",
            SeekForward => "seekForward",
            VolumeUp => "volumeUp",
            VolumeDown => "volumeDown",
            Fullscreen => "fullscreen",
            Mute => "mute",
            Next => "next",
            Queue => "queue",
            FrameStep => "frameStep",
            FrameBackStep => "frameBackStep",
            Slower => "slower",
            Faster => "faster",
            Screenshot => "screenshot",
            Back => "back",
        }
    }

    pub fn title(self) -> &'static str {
        match self {
            PlayPause => "Play / pause",
            SeekBack => "Skip back",
            SeekForward => "Skip forward",
            VolumeUp => "Volume up",
            VolumeDown => "Volume down",
            Fullscreen => "Fullscreen",
            Mute => "Mute",
            Next => "Next in queue",
            Queue => "Show Up Next",
            FrameStep => "Next frame",
            FrameBackStep => "Previous frame",
            Slower => "Slower",
            Faster => "Faster",
            Screenshot => "Screenshot",
            Back => "Leave fullscreen / back to library",
        }
    }

    pub fn default_key(self) -> &'static str {
        match self {
            PlayPause => "space",
            SeekBack => "left",
            SeekForward => "right",
            VolumeUp => "up",
            VolumeDown => "down",
            Fullscreen => "f",
            Mute => "m",
            Next => "n",
            Queue => "p",
            FrameStep => ".",
            FrameBackStep => ",",
            Slower => "[",
            Faster => "]",
            Screenshot => "s",
            Back => "esc",
        }
    }
}

/// The user's overrides (action id → key name, "" = cleared). Stored in `Settings::keymap`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Keymap(BTreeMap<String, String>);

impl Keymap {
    /// The key for an action; None when the user cleared it.
    pub fn key_name(&self, a: Action) -> Option<&str> {
        let v = self.0.get(a.id()).map_or(a.default_key(), String::as_str);
        (!v.is_empty()).then_some(v)
    }

    pub fn action(&self, key: &str) -> Option<Action> {
        Action::ALL
            .into_iter()
            .find(|a| self.key_name(*a) == Some(key))
    }

    /// Binds `key` to `a` (None clears it). Another action using the same key loses it, so a key never does two things.
    pub fn set(&mut self, key: Option<&str>, a: Action) {
        if let Some(k) = key
            && let Some(other) = self.action(k)
            && other != a
        {
            self.0.insert(other.id().into(), String::new());
        }
        self.0.insert(a.id().into(), key.unwrap_or("").into());
    }

    pub fn reset(&mut self) {
        self.0.clear();
    }
}

/// Label for a key name: "Space", "←", "Esc", "⌫", "F" … and "None" for no key.
pub fn display(name: Option<&str>) -> String {
    match name {
        None => "None".into(),
        Some("space") => "Space".into(),
        Some("left") => "←".into(),
        Some("right") => "→".into(),
        Some("up") => "↑".into(),
        Some("down") => "↓".into(),
        Some("esc") => "Esc".into(),
        Some("return") => "Return".into(),
        Some("tab") => "Tab".into(),
        Some("delete") => "⌫".into(),
        Some(n) => n.to_uppercase(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rebind_clears_conflicts_and_resets() {
        let mut k = Keymap::default();
        assert_eq!(k.action("space"), Some(PlayPause));
        k.set(Some("k"), PlayPause);
        assert_eq!(k.action("k"), Some(PlayPause));
        assert_eq!(k.action("space"), None);
        k.set(Some("k"), Mute); // taking an already used key unbinds the other action
        assert_eq!(k.action("k"), Some(Mute));
        assert_eq!(k.key_name(PlayPause), None);
        k.reset();
        assert_eq!(k.key_name(PlayPause), Some("space"));
    }

    #[test]
    fn display_names() {
        assert_eq!(display(None), "None");
        assert_eq!(display(Some("left")), "←");
        assert_eq!(display(Some("f")), "F");
    }
}
