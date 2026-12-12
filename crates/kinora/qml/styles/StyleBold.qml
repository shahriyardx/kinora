import QtQuick
import app.kinora

// The "Bold" style: neo-brutalist, like a poster. Cream paper, black ink, 3 px outlines, hard
// shadows, an orange sidebar, Archivo Black headings in capitals. Parts in qml/styles/bold/.
KStyle {
    name: "Bold"
    blurb: "Thick outlines, hard shadows, loud colours, huge headings."

    // Accent is black ink: it is also used as text, so it must read on the cream paper. The loud
    // colours (orange, yellow, green) are drawn by the Bold parts and buttons.
    palette: ({ light: true, bg: "#fff6d6", side: "#ff5c39", panel: "#ffffff", text: "#111111", soft: "#1f1f1f",
                muted: "#3f3a2e", dim: "#5c5546", accent: "#111111", onAccent: "#ffd23f" })

    readonly property FontLoader archivo: FontLoader { source: "../../fonts/ArchivoBlack.ttf" }
    displayFont: archivo.name
    headingWeight: Font.Normal   // Archivo Black has one weight; asking for more fakes a bolder one
    headingCaps: Font.AllUppercase
    round: 0

    posterMin: 168
    posterMax: 210
    captionHeight: 40
    gap: 26

    nav: Component { BoldNav {} }
    library: Component { BoldLibrary {} }
    card: Component { BoldCard {} }
    hero: Component { BoldHero {} }

    outline: 3
    hardShadow: 4
    buttonAccent: "#4ade80"
    highlight: "#ffd23f"
    // Spacing: 40 px around the page (top bar 40 down and 40 from the right, pages 40 from the
    // left), 40 between the search row and the content. The solid bar moves the pages down 18.
    barTop: 40
    barRight: 40
    solidBar: true
    posterColors: false
    titleBackdrop: false
}
