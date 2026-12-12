import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Effects
import app.kinora

// Cinema's Movies, Series and search results: a wide banner for the title being watched (or the
// first one), then the section name and a tight poster grid with the names on the posters.
Item {
    id: lib
    property var page: null
    readonly property Flickable scroller: grid
    readonly property var shell: page ? page.shell : null
    readonly property var list: page ? page.list : []
    readonly property int pad: 40

    // The banner: the title watched last, else the first one. None for search results.
    readonly property var hero: {
        if (!shell || shell.search) return null
        const going = list.filter(t => t.continuing).sort((a, b) => b.lastPlayedMs - a.lastPlayedMs)
        return going.length ? going[0] : list[0] || null
    }
    readonly property var item: hero && hero.resume >= 0 ? hero.items[hero.resume] : null
    readonly property bool started: !!item && item.inProgress

    function length(s) {
        const m = Math.max(1, Math.round(s / 60))
        return m >= 60 ? Math.floor(m / 60) + "h " + (m % 60) + "m" : m + " min"
    }
    function play() { if (hero) Library.play(hero.id, item ? item.path : "", false) }

    GridView {
        id: grid
        anchors.fill: parent
        // Under the search row too: the banner starts right under the top bar.
        anchors.topMargin: 22 - Theme.st.toolsTop
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        clip: true
        leftMargin: lib.pad
        bottomMargin: 40
        readonly property int gap: Theme.st.gap
        readonly property int avail: width - 2 * lib.pad
        readonly property int columns: Math.max(2, Math.floor((avail + gap) / (Theme.st.posterMin + gap)))
        readonly property int cardWidth: Math.floor((avail + gap) / columns - gap)
        cellWidth: cardWidth + gap
        cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + gap
        model: lib.list
        ScrollBar.vertical: ScrollBar {}

        header: Item {
            width: grid.width - lib.pad; height: banner.height + heading.height
            // GridView keeps its scroll position when the header grows (the banner arrives once
            // `page` is set): back to the top, or the page opens scrolled past the banner.
            onHeightChanged: Qt.callLater(grid.positionViewAtBeginning)
            // The banner runs edge to edge: the grid's content starts `pad` in.
            Item {
                id: banner
                x: -lib.pad; width: grid.width
                // The words start 40 px under the search row (as far as the page edges), the picture ends 48 px under them.
                height: lib.hero ? copy.y + copy.height + 48 : 84
                visible: !!lib.hero
                clip: true

                Image {
                    id: art
                    anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                    width: parent.width * 0.75
                    source: !lib.hero ? "" : lib.hero.backdropFile ? Library.images + lib.hero.backdropFile
                            : lib.hero.posterFile ? Library.images + lib.hero.posterFile : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 1600
                    // A poster is only a blurred glow behind the words; a backdrop is shown as it is.
                    layer.enabled: !!lib.hero && !lib.hero.backdropFile
                    layer.effect: MultiEffect { blurEnabled: true; blur: 1; blurMax: 48; brightness: -0.1 }
                }
                Rectangle {   // from the page colour on the left, where the words are
                    anchors.fill: parent
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: Theme.bg }
                        GradientStop { position: 0.3; color: Theme.bg }
                        GradientStop { position: 0.62; color: Theme.alpha(Theme.bg, 0.35) }
                        GradientStop { position: 1; color: Theme.alpha(Theme.bg, 0.05) }
                    }
                }
                Rectangle {   // into the grid at the bottom (the top has Shell's fade, toolsScrim)
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.75; color: "transparent" }
                        GradientStop { position: 1; color: Theme.bg }
                    }
                }

                Column {
                    id: copy
                    x: lib.pad; y: Theme.st.toolsTop + 40 + 40
                    width: Math.min(560, parent.width - 2 * lib.pad)
                    spacing: 0
                    KText {
                        width: parent.width
                        text: {
                            const h = lib.hero, i = lib.item
                            if (!h) return ""
                            if (!h.continuing || !lib.started) return h.continuing ? "Continue" : lib.shell.section === "series" ? "Featured series" : "Featured film"
                            const ep = i.season != null ? "S" + i.season + " · E" + i.episode + "  ·  " : ""
                            return "Continue  ·  " + ep + lib.length(i.duration - i.position) + " left"
                        }
                        color: Theme.accent
                        font.pixelSize: 11; font.weight: Font.DemiBold; font.letterSpacing: 2.5; font.capitalization: Font.AllUppercase
                    }
                    Text {
                        width: parent.width
                        topPadding: 10; bottomPadding: 10
                        text: lib.hero ? lib.hero.name : ""
                        color: Theme.text
                        font.family: Theme.display; font.weight: Font.Medium; font.letterSpacing: -1
                        font.pixelSize: Math.round(Math.min(60, Math.max(40, grid.width / 20)))
                        lineHeight: 1.0
                        wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                    KText {
                        width: parent.width
                        text: {
                            const h = lib.hero
                            if (!h) return ""
                            const parts = []
                            if (h.year) parts.push(h.year)
                            if (h.rating) parts.push("★ " + h.rating.toFixed(1))
                            if (h.kind === "series") parts.push(h.items.length + (h.items.length === 1 ? " episode" : " episodes"))
                            else if (lib.item && lib.item.duration > 0) parts.push(lib.length(lib.item.duration))
                            parts.push(...(h.genres || []).slice(0, 3))
                            return parts.join("   ·   ")
                        }
                        visible: text !== ""
                        color: Theme.muted
                        font.pixelSize: 13; font.letterSpacing: 0.3
                    }
                    KText {
                        width: Math.min(parent.width, 500)
                        topPadding: 12
                        text: lib.hero ? (lib.item && lib.item.overview) || lib.hero.overview || "" : ""
                        visible: text !== ""
                        color: Theme.soft
                        font.pixelSize: 14
                        lineHeight: 1.3
                        wrapMode: Text.Wrap; maximumLineCount: 2
                    }
                    Item { width: 1; height: 22 }
                    Row {
                        spacing: 10
                        CinemaButton {
                            filled: true; iconName: "play"
                            text: lib.started ? "Resume" : lib.item && lib.item.code ? "Play " + lib.item.code : "Play"
                            onClicked: lib.play()
                        }
                        CinemaButton {
                            text: "Details"
                            onClicked: lib.shell.detail = lib.hero.id
                        }
                    }
                }
            }

            // Section name, how many, which devices; device chips when there are paired devices.
            Column {
                id: heading
                anchors.top: banner.visible ? banner.bottom : parent.top
                anchors.topMargin: banner.visible ? 0 : 96 + Theme.st.toolsTop - 22
                width: parent.width - lib.pad
                bottomPadding: 16
                spacing: 12
                Row {
                    spacing: 12
                    Text {
                        id: headText
                        text: lib.page ? lib.page.heading : ""
                        color: Theme.text
                        font.family: Theme.display; font.pixelSize: 28; font.weight: Font.Medium
                        textFormat: Text.PlainText
                    }
                    KText {
                        anchors.baseline: headText.baseline
                        readonly property var peer: lib.shell ? lib.shell.sharePeers.find(p => p.id === lib.shell.device) || null : null
                        text: {
                            if (!lib.shell) return ""
                            const n = lib.list.length
                            const what = lib.shell.search ? (n === 1 ? " result" : " results")
                                       : lib.shell.section === "series" ? (n === 1 ? " series" : " series")
                                       : (n === 1 ? " film" : " films")
                            const where = lib.shell.device === "" ? "All devices" : lib.shell.device === "local" ? "This device"
                                        : peer ? peer.name : ""
                            return n + what + (lib.shell.search ? "" : "  ·  " + where)
                        }
                        color: Theme.dim
                        font.pixelSize: 12; font.letterSpacing: 0.5
                    }
                }
                DeviceChips { shell: lib.shell; width: parent.width; visible: !!lib.shell && !lib.shell.search && lib.shell.sharePeers.length > 0 }
                Notice {}
            }
        }

        delegate: Item {
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            PosterCard {
                title: parent.modelData
                posterWidth: grid.cardWidth
                onClicked: lib.shell.activate(title)
                onMenu: lib.shell.titleMenu(title)
            }
        }
    }
}
