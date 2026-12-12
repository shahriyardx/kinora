import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Swiss poster grid of Movies, Series and search: a giant heading with the count as a red
// superscript over a 1 px black rule, then a strict grid of numbered cells with 1 px black lines.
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
        readonly property int columns: Math.max(1, Math.floor(width / 216))
        readonly property int pad: 16
        cellWidth: Math.floor(width / columns)
        cellHeight: 14 + 20 + Math.round((cellWidth - 2 * pad) * Theme.st.posterAspect) + 46 + 12
        model: lib.page ? lib.page.list : []
        ScrollBar.vertical: ScrollBar {}

        header: Column {
            width: grid.width
            topPadding: 92
            Item {
                x: grid.pad
                width: grid.width - 2 * grid.pad
                height: title.height + 18
                readonly property int size: Math.max(48, Math.min(120, Math.floor(120 * (width - 40) / Math.max(1, big.advanceWidth))))
                Text {
                    id: title
                    text: lib.page ? lib.page.heading : ""
                    color: Theme.text
                    font.family: Theme.display; font.weight: Font.ExtraBold
                    font.pixelSize: parent.size
                    font.letterSpacing: -parent.size / 20
                    lineHeight: 0.9
                    textFormat: Text.PlainText
                }
                Text {
                    id: sup
                    x: title.x + title.implicitWidth + 6; y: Math.round(parent.size * 0.16)
                    text: lib.page ? lib.page.list.length : ""
                    color: Theme.accent
                    font.family: Theme.display; font.pixelSize: Math.round(parent.size / 5); font.weight: Font.Bold
                    font.features: { "tnum": 1 }
                }
            }
            Column {
                x: grid.pad; width: grid.width - 2 * grid.pad
                spacing: 10
                bottomPadding: visible ? 18 : 0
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
            Rectangle { width: grid.width; height: 1; color: Theme.text }
        }

        delegate: Item {
            id: cell
            required property var modelData
            required property int index
            readonly property bool lastColumn: index % grid.columns === grid.columns - 1
            width: grid.cellWidth; height: grid.cellHeight
            Rectangle { visible: !cell.lastColumn; anchors.right: parent.right; width: 1; height: parent.height; color: Theme.text }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.text }
            Text {
                x: grid.pad; y: 14
                text: (cell.index < 9 ? "0" : "") + (cell.index + 1)
                color: Theme.accent
                font.family: Theme.ui; font.pixelSize: 11; font.weight: Font.Bold; font.features: { "tnum": 1 }
            }
            PosterCard {
                x: grid.pad; y: 34
                title: cell.modelData
                posterWidth: grid.cellWidth - 2 * grid.pad - 1
                onClicked: lib.page.shell.activate(title)
                onMenu: lib.page.shell.titleMenu(title)
            }
        }
    }
}
