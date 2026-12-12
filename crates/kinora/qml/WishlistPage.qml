import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Wishlist (DiscoverView.WishlistView): saved titles. Posters come from disk, so this works offline.
Item {
    id: page
    property var shell
    readonly property var list: shell.wishlist

    function owned(w) { return page.shell.allTitles.some(t => t.tmdbID === w.tmdbID && t.kind === w.kind) }
    function poster(w) { return w.posterFile ? Library.images + w.posterFile : "" }
    // The details page works with Discover's {id = TMDB id, kind, …}.
    function show(w) {
        page.shell.openDiscover({ id: w.tmdbID, kind: w.kind, name: w.name, year: w.year, overview: w.overview, poster: poster(w) }, false)
    }
    function menu(w) {
        const m = menuC.createObject(page, { items: [{ text: "Remove from Wishlist", action: () => Discover.removeWish(w.kind, w.tmdbID) }] })
        m.closed.connect(() => Qt.callLater(() => m.destroy()))
        m.popup()
    }

    Column {
        visible: page.list.length === 0
        anchors.centerIn: parent
        width: 440
        spacing: 14
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "bookmark"; size: 54; opacity: 0.5 }
        KText { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing saved yet"; font.pixelSize: 22; font.weight: Font.DemiBold }
        KText {
            width: parent.width
            text: "Open Discover, find something you want to watch later, and add it to your wishlist."
            color: Theme.muted; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
        }
    }

    readonly property Flickable scroller: grid  // what scrolls under the top bar
    GridView {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        id: grid
        visible: page.list.length > 0
        // Starts 16 px left of the content (leftMargin) so the hover zoom of the first column is not cut off by clip.
        anchors { fill: parent; leftMargin: 24; rightMargin: 16 }
        leftMargin: 16
        clip: true
        readonly property int gap: 22
        readonly property int avail: width - leftMargin - 24
        readonly property int columns: Math.max(1, Math.floor((avail + gap) / (160 + gap)))
        readonly property int cardWidth: Math.min(200, Math.floor((avail + gap) / columns - gap))
        cellWidth: cardWidth + gap
        cellHeight: Math.round(cardWidth * 1.5) + 52 + 26
        model: page.list
        ScrollBar.vertical: ScrollBar {}
        header: Column {
            topPadding: 96 + Theme.barShift; bottomPadding: 20
            Text {
                text: "Wishlist"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 32; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.6 * Theme.st.headingTracking
                textFormat: Text.PlainText
            }
        }
        delegate: Item {
            id: card
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            Item {
                y: 6
                width: grid.cardWidth; height: art.height + 52
                scale: hover.hovered ? 1.04 : 1
                Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                Poster {
                    id: art
                    width: grid.cardWidth; height: Math.round(width * 1.5)
                    radius: Theme.r(12)
                    source: page.poster(card.modelData)
                    name: card.modelData.name
                    decodeWidth: 320
                }
                Rectangle {
                    visible: page.owned(card.modelData)
                    anchors { top: art.top; right: art.right; margins: 8 }
                    width: inLib.implicitWidth + 16; height: 24; radius: Theme.r(12)
                    color: Qt.rgba(0, 0, 0, 0.6)
                    Row {
                        id: inLib
                        anchors.centerIn: parent
                        spacing: 5
                        Icon { name: "circle-check"; size: 13; tint: Theme.imageInk; anchors.verticalCenter: parent.verticalCenter }
                        KText { text: "In Library"; color: Theme.imageInk; font.pixelSize: 11; font.weight: Font.DemiBold }
                    }
                }
                KText { id: wName; y: art.height + 9; width: parent.width; text: card.modelData.name; font.pixelSize: 14; font.weight: Font.DemiBold }
                KText {
                    y: wName.y + wName.height + 1; width: parent.width
                    text: [card.modelData.kind === "movie" ? "Movie" : "Series", card.modelData.year].filter(s => s).join(" · ")
                    color: Theme.muted; font.pixelSize: 13
                }
                HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: page.show(card.modelData) }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.menu(card.modelData) }
            }
        }
    }

    Component { id: menuC; KMenu {} }
}
