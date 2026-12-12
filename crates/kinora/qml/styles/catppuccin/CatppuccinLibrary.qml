import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Catppuccin's poster grid (GridPage's, with a mauve count badge beside the heading).
Item {
    id: lib
    property var page
    readonly property Flickable scroller: view.item
    // Built once `page` is set, so the header is complete from the start.
    Loader {
        id: view
        anchors { fill: parent; leftMargin: 24; rightMargin: 16 }
        active: !!lib.page
        sourceComponent: gridC
    }
    Component {
        id: gridC
        GridView {
            id: grid
            readonly property var page: lib.page
            readonly property var c: Theme.sCatppuccin.cp
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            // 16 px left of the content (leftMargin): the hover ring of the first column is not cut off.
            leftMargin: 16
            clip: true
            readonly property int gap: Theme.st.gap
            readonly property int avail: width - leftMargin - 24
            readonly property int columns: Math.max(1, Math.floor((avail + gap) / (Theme.st.posterMin + gap)))
            readonly property int cardWidth: Math.min(Theme.st.posterMax, Math.floor((avail + gap) / columns - gap))
            cellWidth: cardWidth + gap
            cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + Theme.st.captionHeight + 26
            model: page ? page.list : []
            ScrollBar.vertical: ScrollBar {}

            header: Column {

                // A header that grows after loading (chips, a notice) must not leave the page half-scrolled.

                onHeightChanged: if (grid.contentY <= 0) Qt.callLater(grid.positionViewAtBeginning)
                width: grid.width
                topPadding: 96 + Theme.barShift; bottomPadding: 20
                spacing: 12
                Row {
                    spacing: 10
                    Text {
                        id: head
                        text: grid.page ? grid.page.heading : ""
                        color: Theme.text
                        font.family: Theme.display; font.pixelSize: 32; font.weight: Font.ExtraBold; font.letterSpacing: -0.6
                        textFormat: Text.PlainText
                    }
                    Rectangle {
                        anchors.verticalCenter: head.verticalCenter
                        width: count.implicitWidth + 16; height: 22; radius: Theme.r(9)
                        color: grid.c.mauve
                        KText {
                            id: count
                            anchors.centerIn: parent
                            text: grid.page ? grid.page.list.length : ""
                            color: grid.c.crust
                            font.pixelSize: 13; font.weight: Font.Bold
                        }
                    }
                }
                DeviceChips { shell: grid.page.shell; width: parent.width; visible: grid.page.shell.section !== "home" && grid.page.shell.sharePeers.length > 0 }
                Notice {}
            }
            delegate: Item {
                required property var modelData
                width: grid.cellWidth; height: grid.cellHeight
                PosterCard {
                    y: 6
                    title: parent.modelData
                    posterWidth: grid.cardWidth
                    onClicked: grid.page.shell.activate(title)
                    onMenu: grid.page.shell.titleMenu(title)
                }
            }
        }
    }
}
