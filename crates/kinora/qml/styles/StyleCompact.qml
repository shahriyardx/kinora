import QtQuick
import app.kinora

// The "Compact" style. Only what differs from KStyle's defaults (Ambient) is set here.
// A pro tool for big libraries: icon rail, dense posters, a Grid/List library, small corners,
// Space Grotesk for the UI and JetBrains Mono for numbers.
KStyle {
    name: "Compact"
    blurb: "Icons-only sidebar, small posters, a list view. For big libraries."

    palette: ({ light: false, bg: "#111214", side: "#0b0c0d", panel: "#17181b", text: "#eeeeee", soft: "#c4c7cc",
                muted: "#8a8f97", dim: "#6c717a", accent: "#b8f36a", onAccent: "#111111" })

    readonly property FontLoader grotesk: FontLoader { source: "../../fonts/SpaceGrotesk.ttf" }
    readonly property FontLoader jetbrains: FontLoader { source: "../../fonts/JetBrainsMono.ttf" }
    uiFont: grotesk.name
    displayFont: grotesk.name
    monoFont: jetbrains.name
    headingWeight: Font.Bold
    headingTracking: 0.3

    round: 0.4

    posterAspect: 1.5
    captionHeight: 40
    posterMin: 104
    posterMax: 122
    gap: 10
    shelfPosterMin: 104
    shelfGap: 10
    // Home and title pages in the style's colours, an accent Play button.
    posterColors: false
    heroPlayAccent: true
    // Pages keep 40 px from the sides; the top bar does the same.
    barTop: 40
    barRight: 40

    // Thin 1 px lines between the rail, bars and rows.
    readonly property color border: "#24262a"
    readonly property color tile: "#1e2023"
    // The library's Grid or List view; kept here so it lasts while you move between pages.
    property string view: "grid"

    // Seconds as "2h 10m" or "48m".
    function hm(sec) {
        const m = Math.round(sec / 60)
        return m >= 60 ? Math.floor(m / 60) + "h " + (m % 60) + "m" : m + "m"
    }
    // A quality tag from a file name: "4K HDR", "1080p", else the file type ("MKV").
    function quality(path) {
        const f = (path || "").split(/[\\/]/).pop()
        const res = /2160p|\b4k\b|uhd/i.test(f) ? "4K" : (f.match(/\b(1080|720|576|480)p\b/i) || [""])[0].toLowerCase()
        const hdr = /\bhdr|\bdv\b|dolby.?vision/i.test(f) ? " HDR" : ""
        return res ? res + hdr : (f.includes(".") ? f.split(".").pop().toUpperCase() : "")
    }

    nav: Component { CompactNav {} }
    library: Component { CompactLibrary {} }
    card: Component { CompactCard {} }
}
