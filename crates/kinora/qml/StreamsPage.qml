import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Streams: saved M3U playlists; opening one shows a TV guide: categories, a numbered channel list and the selected channel.
Item {
    id: page
    property var shell
    readonly property var lists: shell.playlists
    readonly property var current: shell.playlist ? lists.find(p => p.id === shell.playlist) || null : null
    property string group: ""          // "" = All
    readonly property var shown: {
        if (!current) return []
        const q = shell.search.trim().toLowerCase()
        return current.channels.filter(c => (!group || c.groups.includes(group)) && (!q || c.name.toLowerCase().includes(q)))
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

    // One playlist as a TV guide: categories | channels | the selected channel.
    Item {
        id: guide
        visible: !!page.current
        anchors { fill: parent; leftMargin: 40; rightMargin: 40; bottomMargin: 16 }
        // Narrow windows drop the side panel; a click then plays straight away.
        readonly property bool wide: width > 900
        readonly property var sel: channels.currentIndex >= 0 && channels.currentIndex < page.shown.length ? page.shown[channels.currentIndex] : null
        function play(c) { if (c) Streams.play(page.current.id, c.id) }
        function info(c) { return c ? c.groups.concat(c.tags).join(" · ") : "" }

        Heading {
            id: name
            y: 96
            width: Math.min(implicitWidth, parent.width - 260)
            text: page.current ? page.current.name : ""
        }
        KText {
            anchors { left: name.right; leftMargin: 14; baseline: name.baseline }
            text: page.current ? page.current.channels.length.toLocaleString(Qt.locale(), "f", 0) + " channels" : ""
            color: Theme.muted; font.pixelSize: 14
        }
        IconButton {
            anchors { right: parent.right; verticalCenter: name.verticalCenter }
            iconName: "refresh-cw"; tip: "Download the playlist again"
            enabled: !Streams.busy
            onClicked: Streams.refresh(page.current.id)
        }
        Rectangle { id: rule; y: name.y + name.height + 18; width: parent.width; height: 1; color: Theme.line }

        // Categories, biggest first ("Animation;Kids" counts under both).
        ListView {
            id: cats
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            visible: page.current && page.current.groups.length > 0
            y: rule.y + 12; width: visible ? 190 : 0; height: parent.height - y
            clip: true
            spacing: 2
            model: page.current ? [{ name: "", count: page.current.channels.length }].concat(page.current.groups) : []
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: cat
                required property var modelData
                readonly property bool selected: page.group === modelData.name
                width: ListView.view.width - 12; height: 34
                radius: 8
                color: selected ? Theme.card : catHover.hovered ? Theme.alpha(Theme.text, 0.05) : "transparent"
                KText {
                    x: 10; width: parent.width - 60; anchors.verticalCenter: parent.verticalCenter
                    text: cat.modelData.name || "All"
                    color: cat.selected ? Theme.text : Theme.muted; font.weight: cat.selected ? Font.DemiBold : Font.Normal
                }
                KText {
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    text: cat.modelData.count; color: Theme.dim; font.pixelSize: 11
                }
                HoverHandler { id: catHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: { page.group = cat.modelData.name; channels.currentIndex = 0 } }
            }
        }
        Rectangle { visible: cats.visible; x: cats.width; y: rule.y; width: 1; height: parent.height - y; color: Theme.line }

        ListView {
            id: channels
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            x: cats.width + (cats.visible ? 12 : 0); y: rule.y + 8
            width: parent.width - x - (guide.wide ? panel.width + 13 : 0); height: parent.height - y
            clip: true
            spacing: 2
            model: page.shown
            keyNavigationEnabled: true
            highlightMoveDuration: 0
            Keys.onReturnPressed: guide.play(guide.sel)
            Keys.onEnterPressed: guide.play(guide.sel)
            onModelChanged: currentIndex = 0
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: ch
                required property var modelData
                required property int index
                readonly property bool selected: guide.wide && ListView.isCurrentItem
                width: ListView.view.width - 12; height: 52
                radius: 10
                color: selected ? Theme.alpha(Theme.accent, 0.09) : chHover.hovered ? Theme.hover : "transparent"
                border.color: selected ? Theme.alpha(Theme.accent, 0.35) : "transparent"
                KText {
                    x: 4; width: 34; horizontalAlignment: Text.AlignRight; anchors.verticalCenter: parent.verticalCenter
                    text: ch.index + 1; color: Theme.dim; font.pixelSize: 12; font.features: { "tnum": 1 }
                }
                Item {
                    x: 50; width: 48; height: 32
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
                    x: 112; width: parent.width - x - badges.width - 20
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    KText { width: parent.width; text: ch.modelData.name; font.weight: Font.Medium }
                    KText { width: parent.width; visible: ch.modelData.groups.length > 0; text: ch.modelData.groups.join(" · "); color: Theme.dim; font.pixelSize: 12 }
                }
                Row {
                    id: badges
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    Repeater {
                        model: ch.modelData.tags
                        Rectangle {
                            required property string modelData
                            width: tagText.implicitWidth + 10; height: 18; radius: 4
                            color: "transparent"; border.color: Theme.line
                            KText { id: tagText; anchors.centerIn: parent; text: parent.modelData; font.pixelSize: 10; color: Theme.dim }
                        }
                    }
                }
                HoverHandler { id: chHover; cursorShape: Qt.PointingHandCursor }
                TapHandler {
                    onTapped: {
                        channels.currentIndex = ch.index
                        channels.forceActiveFocus()
                        if (!guide.wide) guide.play(ch.modelData)
                    }
                    onDoubleTapped: guide.play(ch.modelData)
                }
            }
        }
        KText {
            visible: page.shown.length === 0
            anchors.centerIn: channels
            text: "No channels"
            color: Theme.muted; font.pixelSize: 18
        }

        // The selected channel.
        Rectangle { visible: guide.wide; x: panel.x - 13; y: rule.y; width: 1; height: parent.height - y; color: Theme.line }
        Column {
            id: panel
            visible: guide.wide && !!guide.sel
            x: parent.width - width; y: rule.y + 16
            width: 300
            spacing: 12
            Rectangle {
                width: parent.width; height: width * 9 / 16
                radius: 10
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#1d3440" }
                    GradientStop { position: 1; color: "#0c1a22" }
                }
                Image {
                    id: big
                    anchors.centerIn: parent
                    width: parent.width * 0.5; height: parent.height * 0.5
                    source: guide.sel ? guide.sel.logo : ""
                    sourceSize.height: 160
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                }
                Icon { visible: big.status !== Image.Ready; anchors.centerIn: parent; name: "tv"; size: 40; opacity: 0.4 }
            }
            Column {
                width: parent.width
                spacing: 3
                KText { width: parent.width; text: guide.sel ? guide.sel.name : ""; font.family: Theme.display; font.pixelSize: 19; font.weight: Font.Bold; wrapMode: Text.Wrap; maximumLineCount: 2 }
                KText { width: parent.width; visible: text !== ""; text: guide.info(guide.sel); color: Theme.dim; font.pixelSize: 12; wrapMode: Text.Wrap }
            }
            KButton { width: parent.width; implicitHeight: 40; accent: true; text: "Watch"; onClicked: guide.play(guide.sel) }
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
