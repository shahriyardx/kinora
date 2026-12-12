import QtQuick
import app.kinora

// The "Cinema" style. Only what differs from KStyle's defaults (Ambient) is set here.
// A streaming-service look: tabs along the top (cinema/CinemaNav.qml), a wide banner over a tight
// poster grid (cinema/CinemaLibrary.qml), names written on the posters (cinema/CinemaCard.qml),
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

    captionHeight: 0
    posterMin: 150
    posterMax: 230
    gap: 4

    nav: Component { CinemaNav {} }
    library: Component { CinemaLibrary {} }
    card: Component { CinemaCard {} }
}
