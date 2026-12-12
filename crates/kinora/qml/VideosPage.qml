import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Videos: everything that is not a film or an episode (recordings, downloads, phone clips).
// No posters: each card shows a frame taken from the video itself, with its length and progress.
Item {
    id: page
    property var shell
    property var list: []
    property string folder: ""          // "" = all folders
    // What scrolls under the top bar (Shell frosts the bar once it has moved).
    readonly property Flickable scroller: grid

    readonly property var folders: {
        const counts = {}
        list.forEach(t => { if (t.folder) counts[t.folder] = (counts[t.folder] || 0) + 1 })
        return Object.keys(counts).sort((a, b) => a.localeCompare(b)).map(n => ({ name: n, count: counts[n] }))
    }
    // Order comes from the header's sort button (Shell); the folder pill only filters.
    readonly property var shown: folder ? list.filter(t => t.folder === folder) : list
    onListChanged: if (folder && !folders.some(f => f.name === folder)) folder = ""

    function length(s) {
        if (!(s > 0)) return ""
        const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), sec = Math.floor(s % 60)
        const two = n => (n < 10 ? "0" : "") + n
        return h > 0 ? h + ":" + two(m) + ":" + two(sec) : m + ":" + two(sec)
    }
    function ago(ms) {
        if (!ms) return ""
        const days = Math.floor((Date.now() - ms) / 86400000)
        return days <= 0 ? "Today" : days === 1 ? "Yesterday" : days < 30 ? days + " days ago" : new Date(ms).toLocaleDateString(Qt.locale(), Locale.ShortFormat)
    }

    GridView {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        id: grid
        anchors { fill: parent; leftMargin: 24; rightMargin: 16 }
        leftMargin: 16
        clip: true
        readonly property int gap: 22
        readonly property int avail: width - leftMargin - 24
        readonly property int columns: Math.max(1, Math.floor((avail + gap) / (250 + gap)))
        readonly property int cardWidth: Math.min(340, Math.floor((avail + gap) / columns - gap))
        cellWidth: cardWidth + gap
        cellHeight: Math.round(cardWidth * 9 / 16) + 52 + 26
        model: page.shown
        ScrollBar.vertical: ScrollBar {}

        header: Column {
            width: grid.width
            topPadding: 84 + Theme.barShift; bottomPadding: 14
            spacing: 10
            DeviceChips { shell: page.shell; width: parent.width - 24; visible: page.shell.sharePeers.length > 0 }
            // Folder pills; the sidebar already says which page this is, and the sort button is in the header.
            Item {
                visible: chipFlow.visible
                width: parent.width - 24; height: chipFlow.height
                Flow {
                    id: chipFlow
                    visible: page.folders.length > 1
                    width: parent.width
                    spacing: 8
                    Repeater {
                        model: [{ name: "", count: page.list.length }].concat(page.folders)
                        delegate: AbstractButton {
                            id: chip
                            required property var modelData
                            readonly property bool selected: page.folder === modelData.name
                            height: 32
                            implicitWidth: chipRow.implicitWidth + 28
                            hoverEnabled: true
                            background: Rectangle {
                                radius: Theme.r(16)
                                color: chip.selected ? Theme.alpha(Theme.accent, 0.22) : chip.hovered ? Theme.hover : Theme.card
                                border.color: chip.selected ? Theme.alpha(Theme.accent, 0.5) : Theme.line
                                border.width: Theme.lineWidth
                            }
                            contentItem: Item {
                                Row {
                                    id: chipRow
                                    anchors.centerIn: parent
                                    spacing: 7
                                    // A folder for each folder; "All" gets the video list.
                                    Icon { name: chip.modelData.name ? (chip.selected ? "folder-open" : "folder") : "list-video"; size: 15
                                           tint: chip.selected ? Theme.accent : Theme.dim; anchors.verticalCenter: parent.verticalCenter }
                                    KText { text: chip.modelData.name || "All"; font.weight: chip.selected ? Font.DemiBold : Font.Normal
                                            color: chip.selected ? Theme.accent : Theme.text; width: Math.min(implicitWidth, 220) }
                                    KText { text: chip.modelData.count; font.pixelSize: 11; font.weight: Font.DemiBold; opacity: 0.65
                                            anchors.verticalCenter: parent.verticalCenter }
                                }
                            }
                            onClicked: page.folder = modelData.name
                        }
                    }
                }
            }
            Notice {}
        }

        delegate: Item {
            id: cell
            required property var modelData
            readonly property var item: modelData.items[0] || ({})
            width: grid.cellWidth; height: grid.cellHeight
            Item {
                y: 6
                width: grid.cardWidth; height: art.height + 52
                scale: hover.hovered ? 1.04 : 1
                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                Poster {
                    id: art
                    width: parent.width; height: Math.round(width * 9 / 16)
                    source: cell.item.stillFile ? Library.images + cell.item.stillFile : ""
                    name: cell.modelData.name
                    decodeWidth: 480
                }
                Rectangle {   // length
                    visible: page.length(cell.item.duration) !== ""
                    anchors { right: art.right; bottom: art.bottom; margins: 8 }
                    width: lenText.implicitWidth + 12; height: 20; radius: Theme.r(5)
                    color: Qt.rgba(0, 0, 0, 0.72)
                    KText { id: lenText; anchors.centerIn: parent; color: Theme.imageInk; text: page.length(cell.item.duration); font.pixelSize: 12; font.features: ({ "tnum": 1 }) }
                }
                Bar {
                    anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 0 }
                    visible: !!cell.item.fraction && cell.item.fraction > 0
                    value: cell.item.fraction || 0
                }
                Rectangle {
                    visible: cell.modelData.allWatched
                    anchors { top: art.top; right: art.right; margins: 8 }
                    width: 24; height: 24; radius: Theme.r(12)
                    color: Qt.rgba(0, 0, 0, 0.55)
                    Icon { anchors.centerIn: parent; name: "check"; size: 14; tint: Theme.imageInk }
                }
                KText { id: nameText; y: art.height + 9; width: parent.width; text: cell.modelData.name; font.pixelSize: 14; font.weight: Font.DemiBold }
                KText {
                    y: nameText.y + nameText.height + 1; width: parent.width
                    text: [cell.modelData.folder, page.ago(cell.modelData.addedMs)].filter(s => s).join(" · ")
                    color: Theme.muted; font.pixelSize: 13
                }
                HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: page.shell.activate(cell.modelData) }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.titleMenu(cell.modelData) }
            }
        }
    }

    // Empty for one device: the device chips stay, so another device (or All) can be picked.
    DeviceChips {
        visible: page.shown.length === 0 && page.shell.device !== "" && !page.shell.search
        x: 40; y: 84 + Theme.barShift; width: parent.width - 80
        shell: page.shell
    }
    // Empty: what is missing and how to add it.
    Column {
        visible: page.shown.length === 0
        readonly property var peer: page.shell.sharePeers.find(p => p.id === page.shell.device) || null
        anchors.centerIn: parent
        width: Math.min(parent.width - 80, 440)
        spacing: 12
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: page.shell.search ? "search" : "clapperboard"; size: 48; opacity: 0.45 }
        KText {
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            font.pixelSize: 20; font.weight: Font.DemiBold
            text: page.shell.search ? "No results for “" + page.shell.search.trim() + "”"
                : parent.peer ? "No videos from " + parent.peer.name
                : page.shell.device === "local" ? "No videos on this device"
                : "No videos yet"
        }
        KText {
            visible: !page.shell.search
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            color: Theme.muted
            text: parent.peer ? parent.peer.name + " shares no videos. Pick another device above."
                : "Clips, recordings and anything that is not a film or series go here. Add files, or set a watched folder to Videos in Settings → Library."
        }
        Row {
            visible: !page.shell.search && !parent.peer
            anchors.horizontalCenter: parent.horizontalCenter
            topPadding: 6
            spacing: 10
            KButton { accent: true; implicitHeight: 42; text: "Add Files"; onClicked: page.shell.addFiles() }
            KButton { implicitHeight: 42; iconName: "folder"; text: "Add Folder"; onClicked: page.shell.addFolder() }
        }
    }
}
