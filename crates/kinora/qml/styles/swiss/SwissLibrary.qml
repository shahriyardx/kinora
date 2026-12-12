import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Swiss poster grid of Movies, Series and search: a giant heading with the count as a red
// superscript over a 1 px black rule, then a strict grid of numbered cells with 1 px black lines.
// Spacing: the grid sits 16 px in from each side and a cell pads 24, so the heading, the posters
// and the top bar all start 40 px from the sidebar's rule; the rules run edge to edge.
Item {
    id: lib
    property var page
    readonly property Flickable scroller: grid

    // The heading shrinks to fit narrow windows and long words ("Continue Watching").
    TextMetrics { id: big; font.family: Theme.display; font.pixelSize: 120; font.weight: Font.ExtraBold; font.letterSpacing: -6; text: lib.page ? lib.page.heading : "" }

    GridView {
        id: grid
        anchors.fill: parent
        acceptedButtons: Qt.NoButton // wheel, touchpad and scrollbar scroll; a mouse drag does not
        clip: true
        leftMargin: 16; rightMargin: 16
        readonly property int inner: width - 32
        readonly property int columns: Math.max(1, Math.floor(inner / 216))
        readonly property int pad: 24
        readonly property int posterWidth: cellWidth - 2 * pad - 1
        cellWidth: Math.floor(inner / columns)
        cellHeight: 48 + Math.round(posterWidth * Theme.st.posterAspect) + 72
        model: lib.page ? lib.page.list : []
        ScrollBar.vertical: ScrollBar {}

        header: Column {

            // A header that grows after loading (chips, a notice) must not leave the page half-scrolled.

            onHeightChanged: if (grid.contentY <= 0) Qt.callLater(grid.positionViewAtBeginning)
            width: grid.inner
            topPadding: 96 + Theme.barShift
            spacing: 24
            Item {
                x: grid.pad
                width: parent.width - 2 * grid.pad
                height: title.height
                readonly property int size: Math.max(48, Math.min(120, Math.floor(120 * (width - 40) / Math.max(1, big.advanceWidth))))
                Text {
                    id: title
                    x: -Math.round(parent.size / 24)   // the heavy capital's side bearing: its stem lines up with the posters
                    text: lib.page ? lib.page.heading : ""
                    color: Theme.text
                    font.family: Theme.display; font.weight: Font.ExtraBold
                    font.pixelSize: parent.size
                    font.letterSpacing: -parent.size / 20
                    lineHeight: 0.9
                    textFormat: Text.PlainText
                }
                Text {
                    x: title.x + title.implicitWidth + 6; y: Math.round(parent.size * 0.16)
                    text: lib.page ? lib.page.list.length : ""
                    color: Theme.accent
                    font.family: Theme.display; font.pixelSize: Math.round(parent.size / 5); font.weight: Font.Bold
                    font.features: { "tnum": 1 }
                }
            }
            Column {
                x: grid.pad; width: parent.width - 2 * grid.pad
                spacing: 16
                visible: chips.active || notice.visible
                // `page` is set just after loading: the chips wait for it.
                Loader {
                    id: chips
                    width: parent.width
                    active: !!lib.page && lib.page.shell.section !== "home" && lib.page.shell.sharePeers.length > 0
                    sourceComponent: DeviceChips { shell: lib.page.shell; width: chips.width }
                }
                Notice { id: notice }
            }
            Rectangle { x: -16; width: grid.width; height: 1; color: Theme.text }
        }

        delegate: Item {
            id: cell
            required property var modelData
            required property int index
            readonly property int column: index % grid.columns
            readonly property bool lastColumn: column === grid.columns - 1
            width: grid.cellWidth; height: grid.cellHeight
            Rectangle { visible: !cell.lastColumn; anchors.right: parent.right; width: 1; height: parent.height; color: Theme.text }
            // The bottom rule reaches the window's edges past the 16 px side margins.
            Rectangle {
                anchors.bottom: parent.bottom
                x: cell.column === 0 ? -16 : 0
                width: parent.width - x + (cell.lastColumn ? grid.width : 0)
                height: 1; color: Theme.text
            }
            Text {
                x: grid.pad; y: 24
                text: (cell.index < 9 ? "0" : "") + (cell.index + 1)
                color: Theme.accent
                font.family: Theme.ui; font.pixelSize: 11; font.weight: Font.Bold; font.features: { "tnum": 1 }
            }
            PosterCard {
                x: grid.pad; y: 48
                title: cell.modelData
                posterWidth: grid.posterWidth
                onClicked: lib.page.shell.activate(title)
                onMenu: lib.page.shell.titleMenu(title)
            }
        }
    }
}
