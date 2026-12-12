import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// A film or series from Discover or the wishlist: backdrop, facts, trailer, where it streams, cast and similar titles.
Item {
    id: page
    property var shell
    // Runs under the search row (Shell); its text sits at the bottom of the hero.
    readonly property bool fullBleed: true
    property var item                  // {id, kind, name, year, poster} from a Discover card or the wishlist
    // Details already fetched, by "kind-id", so going back through "More like this" shows them at once.
    property var cache: ({})
    readonly property string key: item ? item.kind + "-" + item.id : ""
    readonly property var d: {
        if (cache[key]) return cache[key]
        const v = JSON.parse(Discover.detail)
        return v.key === key ? v : { key: "" }
    }
    Connections {
        target: Discover
        function onDetailChanged() {
            const v = JSON.parse(Discover.detail)
            if (v.overview !== undefined) { page.cache[v.key] = v; page.cache = page.cache }
        }
    }
    readonly property bool loaded: d.key !== "" && d.overview !== undefined
    readonly property bool saved: !!item && shell.wishlist.some(w => w.tmdbID === item.id && w.kind === item.kind)
    readonly property bool owned: !!item && shell.allTitles.some(t => t.tmdbID === item.id && t.kind === item.kind)
    readonly property Flickable scroller: flick
    // The key from `item` itself: the `key` binding may not have caught up when this runs.
    onItemChanged: { if (item && !cache[item.kind + "-" + item.id]) Discover.wantDetail(item.kind, item.id); flick.contentY = 0 }
    Component.onCompleted: if (item) Discover.wantDetail(item.kind, item.id)

    function runtime(m) { return m >= 60 ? Math.floor(m / 60) + "h " + (m % 60) + "m" : m + "m" }
    function facts() {
        const f = []
        const year = page.d.date ? page.d.date.slice(0, 4) : page.item.year
        if (year) f.push(year)
        if (page.item.kind === "series") {
            if (page.d.seasons) f.push(page.d.seasons + (page.d.seasons === 1 ? " season" : " seasons"))
            if (page.d.episodes) f.push(page.d.episodes + " episodes")
        } else if (page.d.runtime) f.push(runtime(page.d.runtime))
        if (page.d.status && page.d.status !== "Released") f.push(page.d.status)
        return f.join("  ·  ")
    }

    component Heading: KText { font.family: Theme.display; font.pixelSize: 20; font.weight: Font.Bold }

    Flickable {
        id: flick
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        anchors.fill: parent
        contentHeight: body.y + body.height + 48
        clip: true
        ScrollBar.vertical: ScrollBar {}

        // Backdrop, fading into the page.
        Item {
            id: hero
            width: parent.width; height: Math.max(460, Math.min(560, width * 0.45))
            Image {
                anchors.fill: parent
                source: page.d.backdrop || ""
                sourceSize.width: 1280
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                opacity: status === Image.Ready ? 0.55 : 0
                Behavior on opacity { NumberAnimation { duration: 300 } }
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.alpha(Theme.bg, 0.35) }
                    GradientStop { position: 0.6; color: Theme.alpha(Theme.bg, 0.75) }
                    GradientStop { position: 1.0; color: Theme.bg }
                }
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Theme.alpha(Theme.bg, 0.85) }
                    GradientStop { position: 0.7; color: "transparent" }
                }
            }

            Poster {
                id: poster
                x: 40; y: hero.height - height - 24
                width: 210; height: 315
                radius: Theme.r(14)
                source: page.d.poster || (page.item ? page.item.poster : "") || ""
                name: page.item ? page.item.name : ""
                decodeWidth: 420
            }
            Column {
                x: poster.x + poster.width + 32
                width: hero.width - x - 40
                anchors.bottom: poster.bottom
                spacing: 12
                KText {
                    width: parent.width
                    text: page.item ? page.item.name : ""
                    font.family: Theme.display; font.pixelSize: 40; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.8 * Theme.st.headingTracking
                    wrapMode: Text.Wrap; maximumLineCount: 2
                }
                Row {
                    spacing: 14
                    KText { text: page.item ? page.facts() : ""; color: Theme.soft; font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                    Row {
                        visible: !!page.d.rating
                        spacing: 6
                        anchors.verticalCenter: parent.verticalCenter
                        Icon { name: "star"; size: 14; anchors.verticalCenter: parent.verticalCenter }
                        KText {
                            text: page.d.rating ? page.d.rating.toFixed(1) + (page.d.votes ? "  (" + page.d.votes.toLocaleString(Qt.locale(), "f", 0) + " votes)" : "") : ""
                            color: Theme.soft; font.pixelSize: 14
                        }
                    }
                }
                Flow {
                    width: parent.width
                    spacing: 8
                    visible: (page.d.genres || []).length > 0
                    Repeater {
                        model: page.d.genres || []
                        Rectangle {
                            required property string modelData
                            height: 26; width: g.implicitWidth + 22; radius: Theme.r(13)
                            color: Theme.alpha(Theme.text, 0.06); border.color: Theme.line
                            KText { id: g; anchors.centerIn: parent; text: parent.modelData; font.pixelSize: 12; color: Theme.soft }
                        }
                    }
                }
                KText {
                    visible: !!page.d.tagline
                    width: parent.width
                    text: page.d.tagline || ""
                    font.italic: true; color: Theme.muted; wrapMode: Text.Wrap
                }
                Row {
                    topPadding: 4
                    spacing: 10
                    KButton {
                        visible: !!page.d.trailer
                        accent: true; implicitHeight: 42; iconName: "play"; text: "Play Trailer"
                        onClicked: Library.openLink(page.d.trailer)   // plays through yt-dlp, like any YouTube link
                    }
                    KButton {
                        visible: !page.owned && !page.saved
                        implicitHeight: 42; iconName: "bookmark"; text: "Add to Wishlist"
                        onClicked: Discover.addWish(page.item.kind, page.item.id)
                    }
                    KButton {
                        visible: !page.owned && page.saved
                        implicitHeight: 42; iconName: "bookmark-x"; text: "Remove from Wishlist"
                        onClicked: Discover.removeWish(page.item.kind, page.item.id)
                    }
                    Row {
                        visible: page.owned
                        spacing: 8
                        anchors.verticalCenter: parent.verticalCenter
                        Icon { name: "circle-check"; size: 16; opacity: 0.8; anchors.verticalCenter: parent.verticalCenter }
                        KText { text: "In your library"; color: Theme.soft; anchors.verticalCenter: parent.verticalCenter }
                    }
                }
            }
        }

        Column {
            id: body
            x: 40; y: hero.height + 28
            width: parent.width - 80
            spacing: 34

            Spinner { visible: !page.loaded; size: 24 }

            // Story and the people behind it.
            Row {
                visible: page.loaded
                width: parent.width
                spacing: 48
                Column {
                    width: Math.min(parent.width - credits.width - 48, 720)
                    spacing: 10
                    Heading { text: "Overview" }
                    KText {
                        width: parent.width
                        text: page.d.overview || (page.item && page.item.overview) || "No overview on TMDB yet."
                        color: Theme.soft; wrapMode: Text.Wrap; lineHeight: 1.35; font.pixelSize: 15
                    }
                }
                Column {
                    id: credits
                    width: 240
                    spacing: 16
                    Repeater {
                        model: [[page.item && page.item.kind === "series" ? "Created by" : "Director", page.d.directors || []],
                                ["Writers", page.d.writers || []],
                                ["Release date", page.d.date ? [Qt.formatDate(new Date(page.d.date), "d MMMM yyyy")] : []]]
                        Column {
                            required property var modelData
                            visible: modelData[1].length > 0
                            spacing: 3
                            KText { text: modelData[0]; color: Theme.dim; font.pixelSize: 12; font.weight: Font.DemiBold }
                            KText { width: 240; text: modelData[1].join(", "); wrapMode: Text.Wrap }
                        }
                    }
                }
            }

            // Where to watch, for the region of the TMDB language setting (data by JustWatch, as TMDB asks).
            Column {
                visible: page.loaded && (page.d.providers || []).length > 0
                width: parent.width
                spacing: 12
                Row {
                    spacing: 10
                    Heading { text: "Where to watch" }
                    KText { text: page.d.region || ""; color: Theme.dim; font.pixelSize: 13; anchors.baseline: parent.children[0].baseline }
                }
                Flow {
                    width: parent.width
                    spacing: 10
                    Repeater {
                        model: page.d.providers || []
                        Rectangle {
                            id: prov
                            required property var modelData
                            height: 52; width: provRow.implicitWidth + 24; radius: Theme.r(12)
                            color: provHover.hovered ? Theme.hover : Theme.card; border.color: Theme.line
                            Row {
                                id: provRow
                                x: 8; anchors.verticalCenter: parent.verticalCenter
                                spacing: 10
                                Poster { width: 36; height: 36; radius: Theme.r(9); source: prov.modelData.logo; decodeWidth: 72 }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    KText { text: prov.modelData.name; font.pixelSize: 13; font.weight: Font.DemiBold }
                                    KText { text: prov.modelData.how; font.pixelSize: 11; color: Theme.dim }
                                }
                            }
                            HoverHandler { id: provHover; cursorShape: page.d.providersLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
                            TapHandler { onTapped: if (page.d.providersLink) Qt.openUrlExternally(page.d.providersLink) }
                        }
                    }
                }
                KText { text: "Streaming data by JustWatch"; color: Theme.dim; font.pixelSize: 11 }
            }

            // Cast.
            Column {
                visible: page.loaded && (page.d.cast || []).length > 0
                width: parent.width
                spacing: 14
                Heading { text: "Cast" }
                ListView {
                    width: parent.width; height: 168
                    orientation: ListView.Horizontal
                    spacing: 18
                    clip: true
                    model: page.d.cast || []
                    ScrollBar.horizontal: ScrollBar {}
                    delegate: Column {
                        id: person
                        required property var modelData
                        width: 104
                        spacing: 8
                        Poster {
                            id: face
                            width: 96; height: 96; radius: Theme.r(48)
                            anchors.horizontalCenter: parent.horizontalCenter
                            source: person.modelData.photo
                            decodeWidth: 192
                            Icon { visible: !face.ready; anchors.centerIn: parent; name: "user"; size: 32; opacity: 0.4 }
                        }
                        KText { width: parent.width; text: person.modelData.name; font.pixelSize: 13; font.weight: Font.DemiBold; horizontalAlignment: Text.AlignHCenter }
                        KText { width: parent.width; text: person.modelData.character || ""; font.pixelSize: 12; color: Theme.dim; horizontalAlignment: Text.AlignHCenter }
                    }
                }
            }

            // More like this: opens on this page.
            Column {
                visible: page.loaded && (page.d.recommendations || []).length > 0
                width: parent.width
                spacing: 14
                Heading { text: "More like this" }
                ListView {
                    width: parent.width; height: 270
                    orientation: ListView.Horizontal
                    spacing: 18
                    clip: true
                    model: page.d.recommendations || []
                    ScrollBar.horizontal: ScrollBar {}
                    delegate: Item {
                        id: rec
                        required property var modelData
                        width: 140; height: 270
                        Poster {
                            id: recArt
                            width: 140; height: 210; radius: Theme.r(10)
                            source: rec.modelData.poster
                            name: rec.modelData.name
                            decodeWidth: 280
                            scale: recHover.hovered ? 1.04 : 1
                            Behavior on scale { NumberAnimation { duration: 200 } }
                        }
                        KText { y: 218; width: parent.width; text: rec.modelData.name; font.pixelSize: 13; font.weight: Font.DemiBold }
                        KText { y: 237; text: rec.modelData.year || ""; color: Theme.muted; font.pixelSize: 12 }
                        HoverHandler { id: recHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: page.shell.openDiscover(rec.modelData, true) }
                    }
                }
            }
        }
    }
}
