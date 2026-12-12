import QtQuick

// One look of the app (Settings → General → Style): shapes, fonts, layout and, if it wants, its
// own colours. Ambient's values are the defaults; a style file (StyleX.qml) sets only what it
// changes. Pages read it through Theme: Theme.st.<property>, Theme.r(), Theme.ui/display/mono.
// See qml/styles/README.md.
QtObject {
    // Settings tile: the name and one line about the style.
    property string name
    property string blurb

    // Colours. null keeps the colour theme picked under Appearance. Otherwise an object with the
    // keys of a Theme.themes entry: light, bg, side, panel, text, soft, muted, dim, accent, onAccent.
    property var palette: null

    // Font families; "" keeps Inter (ui), Bricolage Grotesque (display), monospace (mono). Load a
    // font file with a FontLoader in the style file: fonts/*.ttf is bundled, and from qml/styles the
    // path is "../../fonts/<file>.ttf".
    property string uiFont: ""
    property string displayFont: ""
    property string monoFont: ""
    // Page headings (display font): weight, letter spacing factor, capitals.
    property int headingWeight: Font.ExtraBold
    property real headingTracking: 1
    property int headingCaps: Font.MixedCase

    // Corners: `radius: Theme.r(n)` is n * round. 0 = square corners, 2 = twice as round.
    property real round: 1

    // Poster grid of Movies, Series and search: poster height = width * posterAspect, caption
    // below = captionHeight px, card widths between posterMin and posterMax, gap between cards.
    property real posterAspect: 1.5
    property int captionHeight: 52
    property int posterMin: 160
    property int posterMax: 200
    property int gap: 22

    // Parts a style can replace; null = Ambient's. What each one gets: qml/styles/README.md.
    property Component nav: null       // the sidebar
    property Component library: null   // the poster grid of Movies, Series and search
    property Component card: null      // the inside of a poster card
    property Component backdrop: null  // behind the whole window

    // Bold
    // Outlines of buttons and chips (KButton, DeviceChips), px, in the text colour; 0 = none.
    // With an outline a picked chip is filled with the text colour.
    property int outline: 0
    // Hard shadow under buttons (KButton): offset down-right in px, no blur; 0 = none.
    property int hardShadow: 0
    // Fill of accent buttons (KButton) with text in Theme.text; transparent = Theme.accent with Theme.onAccent.
    property color buttonAccent: "transparent"
    // With an outline (above) Theme.card is the panel colour, Theme.line the text colour and
    // Theme.lineWidth the outline: boxes on the pages get outlines instead of pale tints.
    // Hover and highlight fill (Theme.hover, button and chip hover); transparent = Ambient's tint.
    property color highlight: "transparent"
    // Extra space above and right of the top bar (search row and tools), px; the pages move down with it.
    property int barInset: 0
    // Pages tint and fade with the poster's colours (Home, title details); false = theme colours only.
    property bool posterColours: true
    // Replaces Home's hero (the title on top). Gets `page` (HomePage: hero, item, started, shell, minutes()).
    property Component hero: null
}
