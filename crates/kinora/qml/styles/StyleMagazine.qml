import QtQuick
import app.kinora

// The "Magazine" style: light paper, ink text, a deep red accent, Fraunces serif headings, square
// corners, a masthead along the top and a lead story above the poster grid.
KStyle {
    name: "Magazine"
    blurb: "Light like a newspaper: serif text and a big story at the top."

    palette: ({ "light": true, "bg": "#faf7f2", "side": "#f3eee6", "panel": "#fffdf9", "text": "#1b1815", "soft": "#3d3630",
                "muted": "#6b6259", "dim": "#7d7368", "accent": "#c0392b", "onAccent": "#ffffff" })

    // Two files of one family: font.italic picks the italic one.
    readonly property FontLoader fraunces: FontLoader { source: "../../fonts/Fraunces.ttf" }
    readonly property FontLoader frauncesItalic: FontLoader { source: "../../fonts/Fraunces-Italic.ttf" }
    displayFont: fraunces.name
    headingWeight: Font.Medium
    headingTracking: 0.4
    round: 0

    captionHeight: 50
    gap: 20

    // The search row 40 px under the masthead's rule, as far as the side margin.
    barTop: 40
    // Pages keep paper and red, not each poster's colours.
    posterColors: false
    shelfSize: 26
    shelfWeight: Font.Medium
    shelfItalic: true
    titleBackdrop: false
    proseFont: fraunces.name

    nav: Component { MagazineNav {} }
    hero: Component { MagazineHero {} }
    library: Component { MagazineLibrary {} }
    card: Component { MagazineCard {} }
}
