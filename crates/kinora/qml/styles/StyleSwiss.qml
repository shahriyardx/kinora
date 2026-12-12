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
    outline: 1            // the search box: a 1 px black box (buttons and chips follow lineButtons)
    posterColors: false   // Home and title pages in white and red, not the poster's colours
    grayImages: true
    softShadows: false
    // Spacing: one scale (8, 16, 24, 40). The top bar sits 40 px down, as far as the pages' sides.
    barTop: 40
    barRight: 40
    solidBar: true
    captionHeight: 48

    nav: Component { SwissNav {} }
    library: Component { SwissLibrary {} }
    card: Component { SwissCard {} }
}
