import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Streams (StreamsView.swift): saved M3U playlists; opening one shows its channels with group chips and search.
Item {
    id: page
    property var shell
    readonly property var lists: shell.playlists
    readonly property var current: shell.playlist ? lists.find(p => p.id === shell.playlist) || null : null
    property string group: ""          // "" = All
    readonly property var shown: {
        if (!current) return []
        const q = shell.search.trim().toLowerCase()
        return current.channels.filter(c => (!group || c.group === group) && (!q || c.name.toLowerCase().includes(q)))
    }
    onCurrentChanged: if (!current) group = ""

    function playlistMenu(p) {
        const m = menuC.createObject(page, { items: [
            { text: "Refresh", action: () => Streams.refresh(p.id) },
            { text: "Rename…", action: () => rename.show(p) },
            { separator: true },
            { text: "Remove", action: () => Streams.remove(p.id) }] })
        m.closed.connect(() => Qt.callLater(() => m.destroy()))
        m.popup()
    }

    component Heading: Text {
        color: Theme.text
        font.family: Theme.display; font.pixelSize: 32; font.weight: Font.ExtraBold; font.letterSpacing: -0.6
        textFormat: Text.PlainText
        elide: Text.ElideRight
    }

    // No playlists yet.
    Column {
        visible: page.lists.length === 0
        anchors.centerIn: parent
        width: 440
        spacing: 14
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "radio-tower"; size: 54; opacity: 0.5 }
        KText { anchors.horizontalCenter: parent.horizontalCenter; text: "Live TV and streams"; font.pixelSize: 22; font.weight: Font.DemiBold }
        KText {
            width: parent.width
            text: "Add an M3U playlist (a link or a file) to browse channels. Use Open URL for a single stream or video link."
            color: Theme.muted; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
        }
        Item { width: 1; height: 4 }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 10
            KButton { accent: true; implicitHeight: 44; text: "Add Playlist"; onClicked: page.shell.addPlaylist() }
            KButton { implicitHeight: 44; text: "Open URL"; onClicked: page.shell.openUrl() }
        }
    }

    readonly property Flickable scroller: page.current ? channels : savedLists  // what scrolls under the top bar
    // Saved playlists.
    ListView {
        id: savedLists
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        visible: page.lists.length > 0 && !page.current
        anchors { fill: parent; leftMargin: 40; rightMargin: 40 }
        clip: true
        model: page.lists
        spacing: 4
        ScrollBar.vertical: ScrollBar {}
        header: Column {
            topPadding: 96; bottomPadding: 20
            Heading { text: "Streams" }
        }
        delegate: Rectangle {
            id: row
            required property var modelData
            width: ListView.view.width; height: 66
            radius: 12
            color: rowHover.hovered ? Theme.hover : Theme.card
            Icon { name: "list-video"; size: 24; x: 18; anchors.verticalCenter: parent.verticalCenter; opacity: 0.7 }
            Column {
                x: 58; width: parent.width - 76
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                KText { width: parent.width; text: row.modelData.name; font.pixelSize: 15; font.weight: Font.DemiBold }
                KText {
                    width: parent.width
                    text: row.modelData.channels.length + " channels" + (row.modelData.groups.length ? " · " + row.modelData.groups.length + " groups" : "")
                    color: Theme.muted; font.pixelSize: 12
                }
            }
            HoverHandler { id: rowHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: page.shell.playlist = row.modelData.id }
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.playlistMenu(row.modelData) }
        }
    }

    // One playlist: group chips and channels.
    Item {
        visible: !!page.current
        anchors { fill: parent; leftMargin: 40; rightMargin: 40 }

        Heading {
            id: name
            y: 96
            width: parent.width - 60
            text: page.current ? page.current.name : ""
        }
        IconButton {
            anchors { right: parent.right; verticalCenter: name.verticalCenter }
            iconName: "refresh-cw"; tip: "Download the playlist again"
            enabled: !Streams.busy
            onClicked: Streams.refresh(page.current.id)
        }
        // Group chips wrap onto more lines (no sideways scrolling); past three lines the box scrolls with the wheel.
        Flickable {
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            id: chips
            visible: page.current && page.current.groups.length > 0
            y: name.y + name.height + 16
            width: parent.width; height: visible ? Math.min(chipFlow.height, 3 * 32 + 2 * 8) : 0
            contentHeight: chipFlow.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: chipFlow.height > chips.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
            Flow {
            id: chipFlow
            width: chips.width - 12
            spacing: 8
            Repeater {
            model: page.current ? [{ name: "", count: page.current.channels.length }].concat(page.current.groups) : []
            delegate: AbstractButton {
                id: chip
                required property var modelData
                readonly property bool selected: page.group === modelData.name
                height: 32
                implicitWidth: chipRow.implicitWidth + 28
                hoverEnabled: true
                background: Rectangle {
                    radius: 16
                    color: chip.selected ? Theme.alpha(Theme.accent, 0.22) : chip.hovered ? Theme.hover : Theme.card
                    border.color: chip.selected ? Theme.alpha(Theme.accent, 0.5) : Theme.line
                }
                contentItem: Item {
                    Row {
                        id: chipRow
                        anchors.centerIn: parent
                        spacing: 6
                        KText { text: chip.modelData.name || "All"; font.weight: chip.selected ? Font.DemiBold : Font.Normal
                                color: chip.selected ? Theme.accent : Theme.text; width: Math.min(implicitWidth, 220) }
                        KText { text: chip.modelData.count; font.pixelSize: 11; font.weight: Font.DemiBold; opacity: 0.65
                                anchors.verticalCenter: parent.verticalCenter }
                    }
                }
                onClicked: page.group = modelData.name
            }
            }
            }
        }
        ListView {
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            id: channels
            y: chips.y + chips.height + 14
            width: parent.width; height: parent.height - y
            clip: true
            model: page.shown
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: ch
                required property var modelData
                width: ListView.view.width; height: 52
                radius: 10
                color: chHover.hovered ? Theme.hover : "transparent"
                Item {
                    id: logoBox
                    x: 8; width: 44; height: 32
                    anchors.verticalCenter: parent.verticalCenter
                    Image {
                        id: logo
                        anchors.fill: parent
                        source: ch.modelData.logo   // http(s) only, checked in Rust
                        sourceSize.height: 64
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }
                    Icon { visible: logo.status !== Image.Ready; anchors.centerIn: parent; name: "tv"; size: 20; opacity: 0.5 }
                }
                Column {
                    x: 66; width: parent.width - x - (live.visible ? live.width + 24 : 12)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    KText { width: parent.width; text: ch.modelData.name }
                    KText { width: parent.width; visible: !!ch.modelData.group; text: ch.modelData.group || ""; color: Theme.muted; font.pixelSize: 12 }
                }
                Rectangle {
                    id: live
                    visible: ch.modelData.live
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    width: liveText.implicitWidth + 12; height: 18; radius: 9
                    color: Qt.rgba(0.9, 0.2, 0.2, 0.85)
                    KText { id: liveText; anchors.centerIn: parent; text: "LIVE"; font.pixelSize: 10; font.weight: Font.Bold; color: "white" }
                }
                HoverHandler { id: chHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: Streams.play(page.current.id, ch.modelData.id) }
            }
        }
        KText {
            visible: page.shown.length === 0
            anchors.centerIn: channels
            text: "No channels"
            color: Theme.muted; font.pixelSize: 18
        }
    }

    // Errors from adding or refreshing a playlist.
    Rectangle {
        visible: Streams.error !== ""
        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: 28 }
        width: Math.min(parent.width - 64, errText.implicitWidth + 80); height: 44
        radius: 22
        color: Theme.panel; border.color: Theme.line
        KText { id: errText; x: 20; width: parent.width - 62; anchors.verticalCenter: parent.verticalCenter; text: Streams.error }
        IconButton { iconName: "x"; size: 28; x: parent.width - 38; anchors.verticalCenter: parent.verticalCenter; onClicked: Streams.error = "" }
    }

    Component { id: menuC; KMenu {} }

    // Rename a playlist.
    Sheet {
        id: rename
        width: 400
        property string playlistId
        function show(p) { playlistId = p.id; field.text = p.name; open(); field.forceActiveFocus(); field.selectAll() }
        function go() { Streams.rename(playlistId, field.text); close() }
        contentItem: Column {
            spacing: 14
            KText { text: "Rename playlist"; font.pixelSize: 17; font.weight: Font.Bold }
            Field { id: field; width: parent.width; onAccepted: rename.go() }
            Row {
                anchors.right: parent.right
                spacing: 10
                KButton { text: "Cancel"; onClicked: rename.close() }
                KButton { text: "Rename"; accent: true; enabled: field.text.trim() !== ""; onClicked: rename.go() }
            }
        }
    }
}
