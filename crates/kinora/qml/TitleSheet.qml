import QtQuick
import app.kinora

// Details of a Discover result or a wishlist entry (DiscoverView.DiscoverDetail and WishDetail).
// `item`: {id, kind, name, year, rating, overview}; `poster`: image URL.
Sheet {
    id: sheet
    property var item: null
    property string poster
    property bool wish: false        // opened from the wishlist: Remove / Close
    property bool saved: false
    property bool owned: false
    readonly property var detail: {
        const d = JSON.parse(Discover.detail)
        return item && d.key === item.kind + "-" + item.id ? d : {}
    }
    function show(it, img) {
        item = it
        poster = img
        Discover.wantDetail(it.kind, it.id)   // genres, cast and the trailer (skipped quietly when offline)
        open()
    }

    width: 640; height: 360
    contentItem: Item {
        Poster {
            id: art
            width: 200; height: 300
            radius: 16
            source: sheet.poster
            name: sheet.item ? sheet.item.name : ""
        }
        Column {
            x: art.width + 22
            width: parent.width - x
            spacing: 10
            Text {
                width: parent.width
                text: sheet.item ? sheet.item.name : ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 26; font.weight: Font.ExtraBold
            }
            Row {
                spacing: 10
                KText { text: sheet.item && sheet.item.kind === "series" ? "Series" : "Movie"; color: Theme.muted }
                KText { visible: !!(sheet.item && sheet.item.year); text: sheet.item && sheet.item.year ? sheet.item.year : ""; color: Theme.muted }
                Icon { visible: !!(sheet.item && sheet.item.rating); name: "star"; size: 14; opacity: 0.7; anchors.verticalCenter: parent.verticalCenter }
                KText { visible: !!(sheet.item && sheet.item.rating); text: sheet.item && sheet.item.rating ? sheet.item.rating.toFixed(1) : ""; color: Theme.muted }
            }
            KText {
                width: parent.width
                visible: !!(sheet.detail.genres && sheet.detail.genres.length)
                text: (sheet.detail.genres || []).join(" · ")
            }
            KText {
                width: parent.width
                text: sheet.item ? sheet.item.overview : ""
                color: Theme.soft
                wrapMode: Text.Wrap; maximumLineCount: sheet.wish ? 9 : 7
            }
            KText {
                width: parent.width
                visible: !!(sheet.detail.cast && sheet.detail.cast.length)
                text: "Cast: " + (sheet.detail.cast || []).join(", ")
                color: Theme.muted; font.pixelSize: 12
                wrapMode: Text.Wrap; maximumLineCount: 2
            }
        }
        Row {
            x: art.width + 22
            anchors.bottom: parent.bottom
            spacing: 10
            // Plays in Kinora through yt-dlp, like any YouTube link.
            KButton {
                visible: !!sheet.detail.trailer
                iconName: "play"; text: "Trailer"
                onClicked: { Library.openLink(sheet.detail.trailer); sheet.close() }
            }
            KButton {
                visible: sheet.wish
                iconName: "bookmark-x"; text: "Remove"
                onClicked: { Discover.removeWish(sheet.item.kind, sheet.item.id); sheet.close() }
            }
            Row {
                visible: !sheet.wish && sheet.owned
                spacing: 8
                Icon { name: "circle-check"; size: 16; opacity: 0.7; anchors.verticalCenter: parent.verticalCenter }
                KText { text: "In your library"; color: Theme.muted; anchors.verticalCenter: parent.verticalCenter }
            }
            KButton {
                visible: !sheet.wish && !sheet.owned && sheet.saved
                iconName: "bookmark-x"; text: "Remove from Wishlist"
                onClicked: Discover.removeWish(sheet.item.kind, sheet.item.id)
            }
            KButton {
                visible: !sheet.wish && !sheet.owned && !sheet.saved
                accent: true; iconName: "bookmark"; text: "Add to Wishlist"
                onClicked: Discover.addWish(sheet.item.kind, sheet.item.id)
            }
        }
        KButton {
            anchors { right: parent.right; bottom: parent.bottom }
            text: "Close"
            onClicked: sheet.close()
        }
    }
}
