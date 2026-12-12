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
    // Fill of accent buttons (KButton) with text in Theme.text; transparent = Theme.accent with Theme.accentInk.
    property color buttonAccent: "transparent"

    // Swiss
    // Buttons and chips as 1 px boxes in the text colour (no fill); accent buttons and picked chips
    // filled with the text colour. false = Ambient's soft filled pills.
    property bool lineButtons: false
    // Top bar (search and tools): y of its row and the right margin of its buttons, px. The pages
    // move down by barTop - 22. solidBar: always the page colour behind it, not only once scrolled.
    property int barTop: 22
    property int barRight: 24
    property bool solidBar: false

    // Catppuccin
    // Device chips (DeviceChips.qml): the picked one filled with the accent and accentInk text, and a
    // dot before each device's name in these colours, in turn ([] = no dots).
    property bool chipFilled: false
    property var deviceDots: []
    // Shown in Settings → General under Style (gets the full column width); null = nothing.
    property Component generalSettings: null
    // Home hero's play button filled with the accent (accentInk text) instead of the text colour.
    property bool heroPlayAccent: false
    // Below a solid top bar (solidBar), a fade from the page colour this many px tall; 0 = none.
    property int barFade: 0
}
