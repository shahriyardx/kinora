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

    // Terminal
    // Icons without a tint of their own drawn in the text colour (as on light themes) instead of white.
    property bool tintIcons: false
    // Home and title pages tinted with each poster's own colours; false keeps the style's bg and accent.
    property bool posterColors: true

    // Bold
    // Outlines of buttons and chips (KButton, DeviceChips), px, in the text colour; 0 = none.
    // With an outline a picked chip is filled with the text colour.
    property int outline: 0
    // Hard shadow under buttons (KButton): offset down-right in px, no blur; 0 = none.
    property int hardShadow: 0
    // Fill of accent buttons (KButton) with text in Theme.text; transparent = Theme.accent with Theme.onAccent.
    property color buttonAccent: "transparent"

    // Swiss
    // Buttons and chips as 1 px boxes in the text colour (no fill); accent buttons and picked chips
    // filled with the text colour. false = Ambient's soft filled pills.
    property bool lineButtons: false

    // Cinema
    // Top of the search row (search box and tool buttons) in the page area, px; pages move down by
    // what is added to 22, so the space under the row stays the same.
    property int toolsTop: 22
    // Strength (0..1) of a fade in the page colour behind the search row while the page is at its
    // top, so the tool buttons stay clear over a hero picture; 0 = none.
    property real toolsScrim: 0
    // The small line over the Home hero's title ("Continue watching"): size and letter spacing, px.
    property int kickerSize: 13
    property real kickerTracking: 0.8
}
