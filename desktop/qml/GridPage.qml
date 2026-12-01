import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Movies, Series and search results: a poster grid (LibraryView content).
Item {
    id: page
    property var shell
    property string heading
    property var list: []

    GridView {
        id: grid
        anchors { fill: parent; leftMargin: 40; rightMargin: 16 }
        clip: true
        readonly property int gap: 22
        readonly property int columns: Math.max(1, Math.floor((width - 24 + gap) / (160 + gap)))
        readonly property int cardWidth: Math.min(200, Math.floor((width - 24 + gap) / columns - gap))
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
