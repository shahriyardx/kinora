import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Magazine's Movies, Series and search: a lead story (the title being watched, else the newest)
// with a big picture, kicker, serif headline, overview and a resume link; a thin rule, an italic
// section heading and a plain poster grid of the rest.
Item {
    id: root
    property var page
    readonly property Flickable scroller: grid

    readonly property var shell: page ? page.shell : null
    readonly property var list: page ? page.list : []
    readonly property bool searching: !!shell && shell.search !== ""
    // The lead: newest in progress, else newest added. None while searching.
    readonly property var lead: {
        if (searching || list.length < 2) return null
        const going = list.filter(t => t.continuing).sort((a, b) => b.lastPlayedMs - a.lastPlayedMs)
        return going.length ? going[0] : list.reduce((a, b) => b.addedMs > a.addedMs ? b : a)
    }
    readonly property var rest: lead ? list.filter(t => t !== lead) : list

    GridView {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        id: grid
        anchors.fill: parent
        // The right margin less one gap: the last column's cell holds a gap after the card.
        leftMargin: 40; rightMargin: 40 - gap
        clip: true
        readonly property int gap: Theme.st.gap
        readonly property int avail: width - 80
        readonly property int columns: Math.max(1, Math.floor((avail + gap) / (Theme.st.posterMin + gap)))
        readonly property int cardWidth: Math.floor((avail + gap) / columns - gap)
        cellWidth: Math.floor((avail + gap) / columns)
        cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + Theme.st.captionHeight + 26
        model: root.rest
        // No current item: GridView would scroll the first poster into view, past the lead.
        currentIndex: -1
        highlightFollowsCurrentItem: false
        ScrollBar.vertical: ScrollBar {}
        // The lead arrives after the first layout and grows the header; GridView then keeps the
        // posters where they were, which looks scrolled. Until the user scrolls, stay at the top.
        property bool scrolledByUser: false
        onMovementStarted: scrolledByUser = true

        header: Column {
            onHeightChanged: if (!grid.scrolledByUser) Qt.callLater(() => grid.contentY = grid.originY)
            width: grid.avail
            topPadding: 96 + Theme.barShift; bottomPadding: 16
            spacing: 0
            DeviceChips { shell: root.shell; width: parent.width; bottomPadding: 24 }
            Notice { bottomPadding: 24 }

            MagazineLead { id: story; shell: root.shell; lead: root.lead; width: parent.width }
            MagazineRule { visible: story.visible; width: parent.width }

            Text {
                width: parent.width
                text: root.searching ? root.page.heading
                    : root.shell.section === "series" ? "Your series"
                    : root.shell.section === "movies" ? "Your films" : root.page.heading
                color: Theme.text
                font.family: Theme.display; font.italic: true; font.weight: Font.Medium; font.pixelSize: 26
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }
        delegate: Item {
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            PosterCard {
                title: parent.modelData
                posterWidth: grid.cardWidth
                onClicked: root.shell.activate(title)
                onMenu: root.shell.titleMenu(title)
            }
        }
    }
}
