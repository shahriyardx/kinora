import QtQuick
import app.kinora

// The "Swiss" style (International Typographic Style): white, black, one red accent, Inter Tight
// headings set very heavy and tight, square corners, 1 px black rules. Its own sidebar
// (swiss/SwissNav), poster grid (swiss/SwissLibrary) and card (swiss/SwissCard).
KStyle {
    name: "Swiss"
    blurb: "Black and white with one red accent, a giant heading and grid lines."

    palette: ({ light: true, bg: "#ffffff", side: "#ffffff", panel: "#ffffff", text: "#000000", soft: "#1a1a1a",
                muted: "#777777", dim: "#999999", accent: "#e10600", onAccent: "#ffffff" })

    readonly property FontLoader tight: FontLoader { source: "../../fonts/InterTight.ttf" }
    displayFont: tight.name
    headingWeight: Font.ExtraBold
    headingTracking: 2.4
    round: 0
    lineButtons: true

    nav: Component { SwissNav {} }
    library: Component { SwissLibrary {} }
    card: Component { SwissCard {} }
}
