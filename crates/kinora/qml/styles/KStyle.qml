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

    // Top bar (search and tool buttons): their distance from the top of the window. Pages move
    // their content down by Theme.barShift (barTop - 22), so set only this one value.
    property int barTop: 22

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
    // The whole library window in shades of this colour, like a monochrome monitor (pictures too);
    // transparent = off. Not in the player.
    property color screenTint: "transparent"
    // Replaces Home (the hero and rows). The item gets `property var shell` and should be a Flickable.
    property Component home: null
    // Drawn over every picture 100 px or wider (Poster), e.g. as ASCII art. The item gets
    // `property var poster` (the Poster: source, name, ready); the image shows until it covers it.
    property Component picture: null

    // Bold
    // Outlines of buttons and chips (KButton, DeviceChips), px, in the text colour; 0 = none.
    // With an outline a picked chip is filled with the text colour.
    property int outline: 0
    // Hard shadow under buttons (KButton): offset down-right in px, no blur; 0 = none.
    property int hardShadow: 0
    // Fill of accent buttons (KButton) with text in Theme.text; transparent = Theme.accent with Theme.accentInk.
    property color buttonAccent: "transparent"
    // With an outline (above) Theme.card is the panel colour, Theme.line the text colour and
    // Theme.lineWidth the outline: boxes on the pages get outlines instead of pale tints.
    // Hover and highlight fill (Theme.hover, button and chip hover); transparent = Ambient's tint.
    property color highlight: "transparent"
    // titleBackdrop and hero: see Magazine below.

    // Swiss
    // Buttons and chips as 1 px boxes in the text colour (no fill); accent buttons and picked chips
    // filled with the text colour. false = Ambient's soft filled pills.
    property bool lineButtons: false

    // Glass
    // Home's and a title's hero are masked with this item instead of ending in hard edges on the
    // background colour, so they fade into the style's backdrop. The item gets `fadeFrom` (0..1,
    // where the hero's text ends) and its alpha says what of the hero shows. null = no mask.
    property Component heroMask: null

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

    // Swiss
    // Top bar: the right margin of its buttons, px (its height: barTop above). solidBar: always the
    // page colour behind it, not only once scrolled; the whole page area then moves down instead.
    property int barRight: 24
    property bool solidBar: false
    // Home hero and title backdrops in black and white, without the poster-coloured glow.
    property bool grayImages: false
    // The soft drop shadow under the poster on a title's page.
    property bool softShadows: true

    // Glass
    // A capsule behind the tool buttons on the right of the top bar, so they stay clear over
    // pictures (Home's hero); transparent = none. Its border is Theme.line.
    property color toolsFill: "transparent"

    // Magazine
    // Replaces Home's hero (the big picture at the top). The item gets `property var page` (HomePage:
    // `shell`, `hero` the title Ambient would show, `continuing`, `recent`) and sizes itself.
    property Component hero: null
    // Home's row headings ("Continue watching", "Recently added").
    property int shelfSize: 19
    property int shelfWeight: Font.Bold
    property bool shelfItalic: false
    // A title's details page: the backdrop photo behind the top; the font of its overview ("" = ui).
    property bool titleBackdrop: true
    property string proseFont: ""

    // Cinema
    // The style's nav has the search box and the tool buttons (add, open link, refresh, sort, back,
    // an open playlist's tools, window buttons); Shell then hides its own bar. Pages still start at
    // 96 + Theme.barShift (barTop).
    property bool ownTools: false
    // Replaces a title's details page (TitlePage). The item gets `property var shell` and
    // `property var title` and should be a Flickable.
    property Component titlePage: null

    // Compact
    // Home's rows of posters: the smallest card and the gap between cards.
    property int shelfPosterMin: 156
    property int shelfGap: 18
}
