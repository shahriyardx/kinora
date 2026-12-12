import QtQuick
import app.kinora

// The "Glass" style: see-through floating panels over a soft, drifting blur of poster colours.
// Only what differs from KStyle's defaults (Ambient) is set here. Parts: qml/styles/glass/.
KStyle {
    name: "Glass"
    blurb: "See-through floating panels over a soft blur of poster colours."

    // White text on a dark blue base; white is the accent, so picked chips and main buttons are
    // solid white with dark text. side (dialogs, menus) stays nearly opaque to keep them readable.
    palette: ({ light: false, bg: "#101826", side: "#f2172234", panel: "#e6182233", text: "#f7f9fc",
                soft: "#d9e0ea", muted: "#b6c0cc", dim: "#8995a6", accent: "#ffffff", onAccent: "#101826" })

    // Headings in Inter Bold, set tight, like the mockup (no display face).
    readonly property FontLoader inter: FontLoader { source: "../../fonts/Inter.ttf" }
    displayFont: inter.name
    headingWeight: Font.Bold
    headingTracking: 1.3

    round: 1.7

    // Landscape cards: a backdrop (else the poster) on a glass plate with 10 px padding.
    // posterAspect is the whole card minus the caption, so the picture inside is about 3:2.
    posterAspect: 0.65
    captionHeight: 58
    posterMin: 220
    posterMax: 300
    gap: 18

    nav: Component { GlassNav {} }
    card: Component { GlassCard {} }
    backdrop: Component { GlassBackdrop {} }
    heroMask: Component { GlassHeroMask {} }
}
