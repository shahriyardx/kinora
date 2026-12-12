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
    readonly property Flickable scroller: styled.item ? styled.item.scroller : grid

    // A style's own library view (Theme.st.library) instead of the poster grid. It gets `page`
    // (heading, list, shell) and must have `scroller`, the Flickable that scrolls.
    Loader {
        id: styled
        anchors.fill: parent
        visible: page.list.length > 0
        sourceComponent: Theme.st.library
        onLoaded: item.page = page
    }

    GridView {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        id: grid
        visible: page.list.length > 0 && !styled.item
        // The view starts 16 px left of the content (leftMargin) so the hover zoom of the
        // first column is not cut off by clip.
        anchors { fill: parent; leftMargin: 24; rightMargin: 16 }
        leftMargin: 16
        clip: true
        readonly property int gap: Theme.st.gap
        readonly property int avail: width - leftMargin - 24
        readonly property int columns: Math.max(1, Math.floor((avail + gap) / (Theme.st.posterMin + gap)))
        readonly property int cardWidth: Math.min(Theme.st.posterMax, Math.floor((avail + gap) / columns - gap))
        cellWidth: cardWidth + gap
        cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + Theme.st.captionHeight + 26
        model: page.list
        ScrollBar.vertical: ScrollBar {}

        header: Column {

            // A header that grows after loading (chips, a notice) must not leave the page half-scrolled.

            onHeightChanged: if (grid.contentY <= 0) Qt.callLater(grid.positionViewAtBeginning)
            width: grid.width
            topPadding: 96 + Theme.barShift; bottomPadding: 20
            spacing: 10
            Text {
                text: page.heading
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 32; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.6 * Theme.st.headingTracking
                textFormat: Text.PlainText
            }
            DeviceChips { shell: page.shell; width: parent.width; visible: page.shell.section !== "home" && page.shell.sharePeers.length > 0 }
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

    // Empty for one device: the heading and device chips stay, so another device (or All) can be picked.
    Column {
        visible: page.list.length === 0 && page.shell.device !== "" && !page.shell.search
        x: 40; y: 96 + Theme.barShift; width: parent.width - 80
        spacing: 10
        Text {
            text: page.heading
            color: Theme.text
            font.family: Theme.display; font.pixelSize: 32; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.6 * Theme.st.headingTracking
            textFormat: Text.PlainText
        }
        DeviceChips { shell: page.shell; width: parent.width }
    }
    // Empty: what is missing and how to add it.
    Column {
        visible: page.list.length === 0
        anchors.centerIn: parent
        width: Math.min(parent.width - 80, 420)
        spacing: 12
        readonly property string what: page.shell.section === "series" ? "series" : "movies"
        readonly property var peer: page.shell.sharePeers.find(p => p.id === page.shell.device) || null
        Icon {
            anchors.horizontalCenter: parent.horizontalCenter
            name: page.shell.search ? "search" : parent.what === "series" ? "tv" : "film"
            size: 48; opacity: 0.45
        }
        KText {
            width: parent.width; horizontalAlignment: Text.AlignHCenter
            text: page.shell.search ? "No results for “" + page.shell.search.trim() + "”"
                : parent.peer ? "No " + parent.what + " from " + parent.peer.name
                : page.shell.device === "local" ? "No " + parent.what + " on this device"
                : "No " + parent.what + " yet"
            font.pixelSize: 20; font.weight: Font.DemiBold
        }
        KText {
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            visible: !page.shell.search
            text: parent.peer ? parent.peer.name + " shares no " + parent.what + ". Pick another device above."
                : "Add a folder with your " + parent.what + ". Kinora finds posters and details, and keeps the folder in sync."
            color: Theme.muted
        }
        Row {
            visible: !page.shell.search && !parent.peer
            anchors.horizontalCenter: parent.horizontalCenter
            topPadding: 6
            spacing: 10
            KButton { accent: true; implicitHeight: 42; iconName: "folder"; text: "Add Folder"; onClicked: page.shell.addFolder() }
            KButton { implicitHeight: 42; text: "Add Files"; onClicked: page.shell.addFiles() }
        }
    }
}
