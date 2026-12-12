import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Cinema's Movies, Series and search results: a wide banner for the title being watched (or the
// first one), then the section name and a tight poster grid with the names on the posters.
Item {
    id: lib
    property var page: null
    readonly property Flickable scroller: grid
    readonly property var shell: page ? page.shell : null
    readonly property var list: page ? page.list : []

    // The banner: the title watched last, else the first one. None for search results.
    readonly property var hero: {
        if (!shell || shell.search) return null
        const going = list.filter(t => t.continuing).sort((a, b) => b.lastPlayedMs - a.lastPlayedMs)
        return going.length ? going[0] : list[0] || null
    }

    GridView {
        id: grid
        anchors.fill: parent
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        clip: true
        leftMargin: 40
        bottomMargin: 40
        readonly property int gap: Theme.st.gap
        readonly property int avail: width - 80
        readonly property int columns: Math.max(2, Math.floor((avail + gap) / (Theme.st.posterMin + gap)))
        readonly property int cardWidth: Math.floor((avail + gap) / columns - gap)
        cellWidth: cardWidth + gap
        cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + gap
        model: lib.list
        ScrollBar.vertical: ScrollBar {}

        // GridView keeps its scroll position when the header changes height (the banner arrives
        // once `page` is set, device chips or a notice come and go), so a page at its top would open
        // scrolled into the grid. Stay at the top when it was there; elsewhere leave it alone.
        property bool atTop: true
        onContentYChanged: atTop = contentY - originY < 2

        header: Item {
            width: grid.width - 40; height: banner.height + heading.height
            onHeightChanged: if (grid.atTop) Qt.callLater(grid.positionViewAtBeginning)
            // The banner runs edge to edge: the grid's content starts 40 px in.
            CinemaHero {
                id: banner
                x: -40; width: grid.width
                shell: lib.shell
                title: lib.hero
                fallback: lib.shell && lib.shell.section === "series" ? "Featured series" : "Featured film"
            }

            // Section name, how many, which devices; device chips when there are paired devices.
            Column {
                id: heading
                y: banner.visible ? banner.height : 96 + Theme.barShift
                width: parent.width - 40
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
                                       : lib.shell.section === "series" ? " series"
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
