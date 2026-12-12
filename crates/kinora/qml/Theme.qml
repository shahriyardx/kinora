pragma Singleton
import QtQuick
import app.kinora

// Colours, fonts and sizes. The colours come from the theme chosen in Settings → General
// (setting `theme`); see docs/themes-design.md.
QtObject {
    id: theme

    // The 10 themes, in the order Settings shows them. Strict JSON between the two marker lines:
    // src/theme_contrast.rs reads it and checks every colour pair.
    readonly property var themes: (
// themes:begin
{
"ambient":  { "name": "Ambient",  "light": false, "bg": "#0b141b", "side": "#0f1a22", "panel": "#0f1a21", "text": "#f2f5f7", "soft": "#c9d3d9", "muted": "#97a6b0", "dim": "#6f8290", "accent": "#7fd3ea", "onAccent": "#0b141b" },
"midnight": { "name": "Midnight", "light": false, "bg": "#000000", "side": "#0a0a0b", "panel": "#111113", "text": "#f5f5f5", "soft": "#d0d0d0", "muted": "#9a9a9a", "dim": "#6e6e6e", "accent": "#8ab4ff", "onAccent": "#000000" },
"ember":    { "name": "Ember",    "light": false, "bg": "#15100d", "side": "#1b1410", "panel": "#1e1612", "text": "#f7f1ec", "soft": "#dacfc6", "muted": "#a8998c", "dim": "#7d6e62", "accent": "#ff9a5c", "onAccent": "#15100d" },
"forest":   { "name": "Forest",   "light": false, "bg": "#0c1510", "side": "#101b15", "panel": "#122019", "text": "#eef5f0", "soft": "#c8d8cd", "muted": "#93a99a", "dim": "#6a8172", "accent": "#6fdc9a", "onAccent": "#0c1510" },
"plum":     { "name": "Plum",     "light": false, "bg": "#130f1a", "side": "#181320", "panel": "#1c1626", "text": "#f4f1f8", "soft": "#d4cce0", "muted": "#a497b5", "dim": "#786b8a", "accent": "#c49bff", "onAccent": "#130f1a" },
"rose":     { "name": "Rose",     "light": false, "bg": "#170e12", "side": "#1d1217", "panel": "#22151b", "text": "#f8f0f3", "soft": "#e0ccd4", "muted": "#b095a1", "dim": "#846a76", "accent": "#ff8fb3", "onAccent": "#170e12" },
"slate":    { "name": "Slate",    "light": false, "bg": "#141516", "side": "#1a1b1d", "panel": "#1f2022", "text": "#f1f2f3", "soft": "#cfd1d4", "muted": "#9b9fa4", "dim": "#71757b", "accent": "#b4c3d4", "onAccent": "#141516" },
"daylight": { "name": "Daylight", "light": true,  "bg": "#f6f8fa", "side": "#eceff3", "panel": "#ffffff", "text": "#14202a", "soft": "#33424e", "muted": "#56636e", "dim": "#6f7c87", "accent": "#0a76b3", "onAccent": "#ffffff" },
"paper":    { "name": "Paper",    "light": true,  "bg": "#f7f2e9", "side": "#efe8db", "panel": "#fffaf2", "text": "#2a2119", "soft": "#4a3f34", "muted": "#665a4d", "dim": "#807360", "accent": "#a54d24", "onAccent": "#ffffff" },
"mint":     { "name": "Mint",     "light": true,  "bg": "#f1f7f3", "side": "#e5f0e9", "panel": "#fbfffc", "text": "#13241b", "soft": "#2f4639", "muted": "#4f6858", "dim": "#688071", "accent": "#0f7a4f", "onAccent": "#ffffff" }
}
// themes:end
    )
    // The order Settings shows them in (QML sorts the keys of `themes`).
    readonly property var order: ["ambient", "midnight", "ember", "forest", "plum", "rose", "slate", "daylight", "paper", "mint"]

    // Styles (Settings → General → Style): shapes, fonts, layout. One file each in qml/styles.
    readonly property var styleOrder: ["ambient", "cinema", "glass", "compact", "bold", "terminal", "magazine", "swiss", "catppuccin"]
    readonly property var styles: ({ ambient: sAmbient, cinema: sCinema, glass: sGlass, compact: sCompact,
                                     bold: sBold, terminal: sTerminal, magazine: sMagazine, swiss: sSwiss, catppuccin: sCatppuccin })
    property KStyle sAmbient: StyleAmbient {}
    property KStyle sCinema: StyleCinema {}
    property KStyle sGlass: StyleGlass {}
    property KStyle sCompact: StyleCompact {}
    property KStyle sBold: StyleBold {}
    property KStyle sTerminal: StyleTerminal {}
    property KStyle sMagazine: StyleMagazine {}
    property KStyle sSwiss: StyleSwiss {}
    property KStyle sCatppuccin: StyleCatppuccin {}
    readonly property string styleId: styles[Config.s.style] ? Config.s.style : "ambient"
    // The style in use. The player keeps Ambient whatever the style.
    readonly property KStyle st: inPlayer ? sAmbient : styles[styleId]
    // How far the style moves the top bar down (KStyle.barTop); pages add it to their top space.
    readonly property int barShift: st.barTop - 22
    // A switch's knob: white, but in accentInk when the switch is on and the accent is nearly white
    // (Glass), so it does not vanish.
    function knob(on) { return on && Qt.lighter(accent, 1).hslLightness > 0.85 ? accentInk : "white" }
    // A corner radius in the style's roundness.
    function r(n) { return n * st.round }

    // The setting, and the theme in use: "system" follows the OS (Ambient when dark, Daylight when
    // light); an unknown id shows Ambient.
    readonly property string chosen: Config.s.theme || "ambient"
    readonly property string current: chosen === "system"
        ? (Qt.styleHints.colorScheme === Qt.ColorScheme.Light ? "daylight" : "ambient")
        : themes[chosen] ? chosen : "ambient"

    // Set by Main.qml while the player fills the window: everything over video keeps Ambient's
    // dark colours, with the chosen theme's accent.
    property bool inPlayer: false
    // A style with its own palette replaces the colour theme (not in the player).
    readonly property var colors: inPlayer
        ? (themes[current].light ? Object.assign({}, themes.ambient, { accent: themes[current].accent }) : themes[current])
        : st.palette || themes[current]

    readonly property bool light: colors.light
    readonly property color bg: colors.bg
    readonly property color side: colors.side
    readonly property color dim: colors.dim
    readonly property color soft: colors.soft
    readonly property color text: colors.text
    readonly property color muted: colors.muted
    readonly property color accent: colors.accent
    // Not "onAccent"/"onImage": QML reads a name starting with "on" + capital as a signal handler.
    readonly property color accentInk: colors.onAccent
    readonly property color panel: alpha(colors.panel, 0.97)
    // Base of the see-through tints: white on dark themes, black on light ones.
    readonly property color ink: light ? "#000000" : "#ffffff"
    // A style's outline (KStyle.outline) turns tinted boxes into outlined ones.
    readonly property color card: st.outline > 0 ? colors.panel : alpha(ink, light ? 0.04 : 0.045)
    readonly property color line: st.outline > 0 ? colors.text : alpha(ink, light ? 0.14 : 0.12)
    readonly property int lineWidth: Math.max(1, st.outline)
    readonly property color hover: st.highlight.a > 0 ? st.highlight : alpha(ink, light ? 0.08 : 0.14)
    readonly property color danger: light ? "#c93434" : "#ff6b6b"
    readonly property color good: light ? "#1a8f57" : "#5bd49a"
    // Text and icons drawn on poster images and the dark badges over them: light in every theme.
    readonly property color imageInk: "#f2f5f7"

    // A poster's colours (Library.palettes: dark `tint`, bright `accent`) made fit for the theme:
    // on light themes the tint turns pale and the accent dark, so the hero text stays readable.
    // hslHue is -1 for grey; Math.max keeps it valid.
    function posterTint(c) {
        if (!st.posterColors) return bg
        const k = Qt.lighter(c, 1)
        return light ? Qt.hsla(Math.max(0, k.hslHue), Math.min(k.hslSaturation, 0.5), 0.92, 1) : k
    }
    function posterAccent(c) {
        if (!st.posterColors) return accent
        const k = Qt.lighter(c, 1)
        return light ? Qt.hsla(Math.max(0, k.hslHue), k.hslSaturation, 0.34, 1) : k
    }

    readonly property FontLoader displayLoader: FontLoader { source: "../fonts/BricolageGrotesque.ttf" }
    readonly property FontLoader uiLoader: FontLoader { source: "../fonts/Inter.ttf" }
    readonly property string display: st.displayFont || displayLoader.name
    readonly property string ui: st.uiFont || uiLoader.name
    readonly property string mono: st.monoFont || "monospace"

    readonly property int small: 12
    readonly property int body: 14
    readonly property int title: 30

    // 0:00 / 1:02:03, as formatTime in the Mac app.
    function time(t) {
        if (!isFinite(t) || t < 0) t = 0
        const s = Math.floor(t), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), sec = s % 60
        const pad = n => (n < 10 ? "0" : "") + n
        return h > 0 ? h + ":" + pad(m) + ":" + pad(sec) : m + ":" + pad(sec)
    }

    function icon(name) { return Qt.resolvedUrl("icons/" + name + ".svg") }

    // Key event → platform-neutral key name of the keymap ("space", "left", "f" …), "" for none.
    function keyName(e) {
        switch (e.key) {
        case Qt.Key_Space: return "space"
        case Qt.Key_Left: return "left"
        case Qt.Key_Right: return "right"
        case Qt.Key_Up: return "up"
        case Qt.Key_Down: return "down"
        case Qt.Key_Escape: return "esc"
        case Qt.Key_Return: case Qt.Key_Enter: return "return"
        case Qt.Key_Tab: return "tab"
        case Qt.Key_Backspace: return "delete"
        }
        return e.text.length === 1 && e.text.trim() !== "" ? e.text.toLowerCase() : ""
    }

    // A colour (or "#rrggbb") with alpha `a`.
    function alpha(c, a) { const k = Qt.lighter(c, 1); return Qt.rgba(k.r, k.g, k.b, a) }
}
