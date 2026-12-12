import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Bold's poster grid (Movies, Series, search): a huge heading with a black count badge, then the
// cards (BoldCard through PosterCard).
GridView {
    id: grid
    property var page
    readonly property Flickable scroller: grid
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    leftMargin: 40
    clip: true
    readonly property int gap: Theme.st.gap
    readonly property int avail: width - leftMargin - 40
    readonly property int columns: Math.max(1, Math.floor((avail + gap) / (Theme.st.posterMin + gap)))
    readonly property int cardWidth: Math.min(Theme.st.posterMax, Math.floor((avail + gap) / columns - gap))
    cellWidth: cardWidth + gap
    cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + Theme.st.captionHeight + gap + 6
    model: page ? page.list : []
    ScrollBar.vertical: ScrollBar {}

    header: Column {

        // A header that grows after loading (chips, a notice) must not leave the page half-scrolled.
        onHeightChanged: if (grid.contentY <= 0) Qt.callLater(grid.positionViewAtBeginning)
        width: grid.width - grid.leftMargin - 40
        topPadding: 102 + Theme.barShift; bottomPadding: 28   // 120 px from the window top with barTop 40, as the sidebar
        spacing: 14
        Row {
            spacing: 16
            Text {
                text: grid.page ? grid.page.heading : ""
                color: Theme.text
                width: Math.min(implicitWidth, grid.width - badge.width - 40)
                elide: Text.ElideRight
                font.family: Theme.display; font.pixelSize: 54; font.capitalization: Font.AllUppercase; font.letterSpacing: -1.5
                textFormat: Text.PlainText
            }
            Rectangle {   // count badge: black with yellow numbers
                id: badge
                anchors.verticalCenter: parent.verticalCenter
                width: count.implicitWidth + 18; height: 32
                color: Theme.text
                KText { id: count; anchors.centerIn: parent; text: grid.page ? grid.page.list.length : ""; color: "#ffd23f"
                        font.family: Theme.display; font.pixelSize: 18 }
            }
        }
        Loader {   // `page` comes after the header is made
            active: !!grid.page && grid.page.shell.section !== "home" && grid.page.shell.sharePeers.length > 0
            width: parent.width
            sourceComponent: DeviceChips { shell: grid.page.shell; width: parent.width }
        }
        Notice {}
    }
    delegate: Item {
        required property var modelData
        width: grid.cellWidth; height: grid.cellHeight
        PosterCard {
            y: 4
            title: parent.modelData
            posterWidth: grid.cardWidth
            onClicked: grid.page.shell.activate(title)
            onMenu: grid.page.shell.titleMenu(title)
        }
    }
}
