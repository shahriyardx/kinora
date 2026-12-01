import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Discover (DiscoverView.swift): trending titles or TMDB search results, saved to the wishlist from the detail sheet.
Item {
    id: page
    property var shell
    readonly property var movies: JSON.parse(Discover.movies)
    readonly property var shows: JSON.parse(Discover.shows)
    readonly property bool empty: movies.length === 0 && shows.length === 0
    property var selected: null

    function saved(d) { return page.shell.wishlist.some(w => w.tmdbID === d.id && w.kind === d.kind) }
    function owned(d) { return page.shell.titles.some(t => t.tmdbID === d.id && t.kind === d.kind) }
    function load() { if (shell.hasKey) Discover.load(shell.search) }

    Component.onCompleted: load()
    // Wait for typing to pause before searching.
    Timer { id: typing; interval: 350; onTriggered: page.load() }
    Connections {
        target: page.shell
        function onSearchChanged() { if (page.shell.search.trim()) typing.restart(); else { typing.stop(); page.load() } }
        function onHasKeyChanged() { page.load() }
    }

    // No TMDB key.
    Column {
        visible: !page.shell.hasKey
        anchors.centerIn: parent
        spacing: 14
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "key-round"; size: 54; opacity: 0.5 }
        KText { anchors.horizontalCenter: parent.horizontalCenter; text: "TMDB key needed"; font.pixelSize: 22; font.weight: Font.DemiBold }
        KText { anchors.horizontalCenter: parent.horizontalCenter; text: "Discover uses TMDB. Add your free API key in Settings."; color: Theme.muted }
        Item { width: 1; height: 4 }
        KButton { anchors.horizontalCenter: parent.horizontalCenter; text: "Open Settings"; onClicked: page.shell.openSettings("Library") }
    }

    // Load failed, nothing to show.
    Column {
        visible: page.shell.hasKey && page.empty && Discover.error !== "" && !Discover.loading
        anchors.centerIn: parent
        width: Math.min(parent.width - 80, 460)
        spacing: 14
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "wifi-off"; size: 54; opacity: 0.5 }
        KText { anchors.horizontalCenter: parent.horizontalCenter; text: "Could not load"; font.pixelSize: 22; font.weight: Font.DemiBold }
        KText { width: parent.width; text: Discover.error; color: Theme.muted; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter }
    }
    Spinner { visible: page.shell.hasKey && page.empty && Discover.loading; anchors.centerIn: parent; size: 28 }
    KText {
        visible: page.shell.hasKey && page.empty && !Discover.loading && Discover.error === ""
        anchors.centerIn: parent
        text: page.shell.search.trim() ? "No results for “" + page.shell.search.trim() + "”" : "Nothing to show"
        color: Theme.muted; font.pixelSize: 18
    }

    readonly property Flickable scroller: discoverList  // what scrolls under the top bar
    Flickable {
        id: discoverList
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        visible: page.shell.hasKey && !page.empty
        anchors.fill: parent
        contentHeight: column.height
        clip: true
        ScrollBar.vertical: ScrollBar {}
        Column {
            id: column
            width: parent.width
            topPadding: 96
            Text {
                x: 40; bottomPadding: 20
                text: "Discover"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 32; font.weight: Font.ExtraBold; font.letterSpacing: -0.6
                textFormat: Text.PlainText
            }
            Shelf { heading: page.shell.search.trim() ? "Movies" : "Trending movies"; list: page.movies }
            Shelf { heading: page.shell.search.trim() ? "Series" : "Trending series"; list: page.shows }
        }
    }

    component Shelf: Column {
        id: shelf
        property string heading
        property var list: []
        visible: list.length > 0
        x: 40
        width: parent.width - 40
        spacing: 0
        bottomPadding: 24
        Text {
            text: shelf.heading
            color: Theme.text
            font.family: Theme.display; font.pixelSize: 19; font.weight: Font.Bold
            textFormat: Text.PlainText
        }
        ListView {
            id: lv
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            // Starts 16 px left of the heading and puts the cards 14 px down (a horizontal list ignores
            // topMargin), so the hover zoom is not cut off by clip.
            x: -16
            width: parent.width + 16
            height: 225 + 62 + 8
            orientation: ListView.Horizontal
            spacing: 18
            clip: true
            leftMargin: 16
            rightMargin: 24
            model: shelf.list
            RowArrows { view: lv }
            delegate: Item {
                id: card
                required property var modelData
                readonly property bool isOwned: page.owned(modelData)
                readonly property bool isSaved: page.saved(modelData)
                width: 150; height: 225 + 52 + 14
                Item {
                    y: 14
                    width: parent.width; height: parent.height - 14
                    scale: cardHover.hovered ? 1.04 : 1
                    Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                    Poster {
                        id: art
                        width: 150; height: 225
                        radius: 12
                        source: card.modelData.poster   // fixed https://image.tmdb.org prefix, built in Rust
                        name: card.modelData.name
                        decodeWidth: 300
                    }
                    Rectangle {
                        visible: card.isOwned || card.isSaved
                        anchors { top: art.top; right: art.right; margins: 8 }
                        width: 26; height: 26; radius: 13
                        color: Qt.rgba(0, 0, 0, 0.55)
                        Icon { anchors.centerIn: parent; name: card.isOwned ? "circle-check" : "bookmark"; size: 15 }
                    }
                    KText { id: cardName; y: art.height + 9; width: parent.width; text: card.modelData.name; font.pixelSize: 14; font.weight: Font.DemiBold }
                    KText { y: cardName.y + cardName.height + 1; text: card.modelData.year || ""; color: Theme.muted; font.pixelSize: 13 }
                }
                HoverHandler { id: cardHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: { page.selected = card.modelData; sheet.show(card.modelData, card.modelData.poster) } }
            }
        }
    }

    TitleSheet {
        id: sheet
        saved: !!page.selected && page.saved(page.selected)
        owned: !!page.selected && page.owned(page.selected)
    }
}
