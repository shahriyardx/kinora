import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Cinema's Home: a banner for the newest title in progress (else the newest one), then shelves of
// posters in tight grids with the names on them.
Flickable {
    id: page
    property var shell: null
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    contentHeight: content.height + 40
    clip: true
    ScrollBar.vertical: ScrollBar {}

    readonly property var media: shell ? shell.shown.filter(t => t.kind !== "video") : []
    readonly property var continuing: media.filter(t => t.continuing).sort((a, b) => b.lastPlayedMs - a.lastPlayedMs)
    readonly property var recent: media.slice().reverse().slice(0, 24)
    readonly property var hero: continuing.length ? continuing[0] : recent[0] || null

    Column {
        id: content
        width: page.width

        CinemaHero {
            width: parent.width
            shell: page.shell
            title: page.hero
            fallback: "Recently added"
        }
        // Device chips and the metadata notice, when there are any.
        Column {
            x: 40; width: parent.width - 80
            spacing: 12; bottomPadding: 40
            visible: chips.visible || note.visible
            DeviceChips { id: chips; shell: page.shell; width: parent.width }
            Notice { id: note }
        }
        Shelf { heading: "Continue watching"; list: page.continuing.slice(1) }
        Shelf { heading: "Recently added"; list: page.recent }
    }

    // Empty: nothing to watch here (for the chosen device), and what to do about it.
    Column {
        readonly property var peer: page.shell ? page.shell.sharePeers.find(p => p.id === page.shell.device) || null : null
        readonly property bool hasVideos: !!page.shell && page.shell.shown.length > 0
        visible: !page.hero
        y: Math.max(120, (page.height - height) / 2)
        x: (page.width - width) / 2
        width: Math.min(page.width - 80, 440)
        spacing: 12
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: parent.peer ? "monitor" : "film"; size: 48; opacity: 0.45 }
        Text {
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            color: Theme.text; font.family: Theme.display; font.pixelSize: 26; font.weight: Font.Medium
            textFormat: Text.PlainText
            text: parent.peer ? "No films or series from " + parent.peer.name
                : page.shell && page.shell.device === "local" ? "No films or series on this device"
                : "Nothing to watch yet"
        }
        KText {
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            color: Theme.muted
            text: parent.hasVideos ? "Its videos are under Videos."
                : parent.peer ? parent.peer.name + " shares none yet. On that computer, add a folder or turn on Movies and Series in Settings → Sharing."
                : "Add a folder with your films and series. Kinora finds posters and details, and keeps the folder in sync."
        }
        Row {
            visible: !parent.peer && !parent.hasVideos
            anchors.horizontalCenter: parent.horizontalCenter
            topPadding: 8
            spacing: 8
            CinemaButton { filled: true; iconName: "folder"; text: "Add Folder"; onClicked: page.shell.addFolder() }
            CinemaButton { text: "Add Files"; onClicked: page.shell.addFiles() }
        }
        CinemaButton {
            visible: parent.hasVideos
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Open Videos"; onClicked: page.shell.section = "videos"
        }
    }

    // A heading and a tight grid of posters (as many as fit the width, then the next row).
    component Shelf: Column {
        id: row
        property string heading
        property var list: []
        visible: list.length > 0
        x: 40; width: page.width - 80
        spacing: 16
        bottomPadding: 40
        Row {
            spacing: 12
            Text {
                id: name
                text: row.heading
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 24; font.weight: Font.Medium
                textFormat: Text.PlainText
            }
            KText {
                anchors.baseline: name.baseline
                text: row.list.length + (row.list.length === 1 ? " title" : " titles")
                color: Theme.dim
                font.pixelSize: 12; font.letterSpacing: 0.5
            }
        }
        Grid {
            id: g
            width: parent.width
            readonly property int gap: Theme.st.gap
            columns: Math.max(2, Math.floor((width + gap) / (Theme.st.posterMin + gap)))
            readonly property int cardWidth: Math.floor((width + gap) / columns - gap)
            columnSpacing: gap; rowSpacing: gap
            Repeater {
                model: row.list
                PosterCard {
                    required property var modelData
                    title: modelData
                    posterWidth: g.cardWidth
                    onClicked: page.shell.activate(title)
                    onMenu: page.shell.titleMenu(title)
                }
            }
        }
    }
}
