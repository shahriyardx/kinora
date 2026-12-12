import QtQuick
import app.kinora

// The "Cinema" style. Only what differs from KStyle's defaults (Ambient) is set here.
// A streaming-service look: one top bar with tabs, search and tools (cinema/CinemaNav.qml), wide
// banners (CinemaHero.qml) over tight poster grids (CinemaLibrary, CinemaHome), its own details page
// (CinemaTitle), names written on the posters (CinemaCard),
// warm near-black colours, serif titles (Fraunces) and square corners.
KStyle {
    name: "Cinema"
    blurb: "Tabs along the top, a big picture of what you were watching, classic titles."

    palette: ({ light: false, bg: "#0a0806", side: "#120e0b", panel: "#17120e", text: "#f3ece2", soft: "#d8cdbf",
                muted: "#a89c8c", dim: "#7d7164", accent: "#e0a25a", onAccent: "#0a0806" })

    property FontLoader fraunces: FontLoader { source: "../../fonts/Fraunces.ttf" }
    displayFont: fraunces.name
    headingWeight: Font.Medium
    headingTracking: 0.5

    round: 0
    // Home and details keep the warm page colours and the amber accent, not each poster's.
    posterColors: false
    // Buttons as thin boxes, the main one filled with the text colour (like the banner's).
    lineButtons: true
    // One bar: search and tools live in the top bar (CinemaNav), and pages start 40 px under it,
    // as far as their side edges (96 + barShift = 40).
    ownTools: true
    barTop: -34

    captionHeight: 0
    posterMin: 150
    posterMax: 230
    gap: 4

    nav: Component { CinemaNav {} }
    home: Component { CinemaHome {} }
    titlePage: Component { CinemaTitle {} }
    library: Component { CinemaLibrary {} }
    card: Component { CinemaCard {} }
}
