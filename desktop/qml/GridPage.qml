import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Movies, Series and search results: a poster grid (LibraryView content).
Item {
    id: page
    property var shell
    property string heading
    property var list: []
    // What scrolls under the top bar (Shell frosts the bar once it has moved).
    readonly property Flickable scroller: grid

    GridView {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        id: grid
        // The view starts 16 px left of the content (leftMargin) so the hover zoom of the
        // first column is not cut off by clip.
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
            width: grid.width
            topPadding: 96; bottomPadding: 20
            spacing: 10
            Text {
                text: page.heading
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 32; font.weight: Font.ExtraBold; font.letterSpacing: -0.6
                textFormat: Text.PlainText
            }
            Notice {}
        }
        delegate: Item {
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            PosterCard {
                y: 6
                title: parent.modelData
                posterWidth: grid.cardWidth
                onClicked: page.shell.activate(title)
                onMenu: page.shell.titleMenu(title)
            }
        }
    }

    KText {
        visible: page.list.length === 0
        anchors.centerIn: parent
        text: page.shell.search ? "No results" : "Nothing here yet"
        color: Theme.muted
        font.pixelSize: 18
    }
}
