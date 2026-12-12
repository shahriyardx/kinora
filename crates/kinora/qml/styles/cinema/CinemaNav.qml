import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Cinema's one top bar (Theme.st.ownTools: Shell shows no bar of its own). Left: the KINORA
// wordmark, Back where there is a way back, the sections as tabs (the active one underlined in the
// accent), or an open playlist's name. Right: search (an icon that opens into a field), the page's
// tools (sort, add, open link, refresh), Wishlist, Downloads, Settings and the window buttons.
// While Settings is open: Back and the settings tabs.
Rectangle {
    id: bar
    readonly property string placement: "top"
    property var shell: null
    width: shell ? shell.width : 0
    height: 64
    color: Theme.bg

    readonly property bool inSettings: !!shell && shell.settings
    readonly property var guide: shell && !inSettings ? shell.guideList : null
    readonly property bool canBack: !!shell && !inSettings && (!!shell.detailTitle || !!shell.discoverItem || !!guide)
    readonly property string section: shell ? shell.section : ""
    readonly property var sections: [["Home", "home"], ["Movies", "movies"], ["Series", "series"], ["Videos", "videos"],
                                     ["Streams", "streams"], ["Discover", "discover"]]
    readonly property var settingsTabs: ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing",
                                         "Shortcuts", "Plugins", "Advanced"]

    function go(s) { shell.section = s; shell.detail = ""; shell.playlist = ""; shell.settings = false }
    function back() {
        if (inSettings) shell.settings = false
        else if (shell.discoverItem && !shell.detailTitle) shell.discoverStack = shell.discoverStack.slice(0, -1)
        else { shell.detail = ""; shell.playlist = "" }
    }
    // KMenu builds its entries when created, so make a fresh one each time (as Shell does).
    function popup(items, at) {
        const m = menuC.createObject(bar, { items: items })
        m.closed.connect(() => Qt.callLater(() => m.destroy()))
        m.popup(at, 0, at.height + 6)
    }
    Component { id: menuC; KMenu {} }

    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.alpha(Theme.text, 0.1) }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }
    TapHandler { onDoubleTapped: { const w = parent.Window.window; w.visibility === Window.Maximized ? w.showNormal() : w.showMaximized() } }

    // One tab: a label (and an icon), underlined in the accent while on.
    component Tab: Item {
        id: tab
        property string label
        property string icon
        property bool on
        signal activated()
        width: row.implicitWidth + 2; height: bar.height
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 6
            Icon { visible: tab.icon !== ""; name: tab.icon; size: 15; anchors.verticalCenter: parent.verticalCenter
                   tint: tab.on || hov.hovered ? Theme.text : Theme.muted }
            KText {
                anchors.verticalCenter: parent.verticalCenter
                text: tab.label
                color: tab.on || hov.hovered ? Theme.text : Theme.muted
                font.pixelSize: 13; font.weight: tab.on ? Font.DemiBold : Font.Medium; font.letterSpacing: 0.4
                Behavior on color { ColorAnimation { duration: 120 } }
            }
        }
        Rectangle {
            anchors { bottom: parent.bottom; bottomMargin: 16; horizontalCenter: parent.horizontalCenter }
            width: tab.on ? row.implicitWidth : 0; height: 1.5
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: tab.activated() }
    }
    // A tool: an icon button, amber while its page is open, with a small count beside it.
    component Tool: IconButton {
        id: tool
        property string count
        size: 36
        Text {
            visible: tool.count !== ""
            x: parent.width - 9; y: 3
            text: tool.count
            color: Theme.accent
            font.family: Theme.ui; font.pixelSize: 10; font.weight: Font.Bold
        }
    }
    component Divider: Rectangle { width: 1; height: 18; anchors.verticalCenter: parent.verticalCenter; color: Theme.alpha(Theme.text, 0.16) }

    Text {
        id: mark
        x: 40; anchors.verticalCenter: parent.verticalCenter
        text: "KINORA"
        color: Theme.text
        font.family: Theme.display; font.pixelSize: 16; font.weight: Font.DemiBold; font.letterSpacing: 5
        textFormat: Text.PlainText
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: bar.go("home") }
    }

    Row {
        id: lead
        anchors { left: mark.right; leftMargin: 32; top: parent.top; bottom: parent.bottom }
        spacing: 20
        Tab {
            visible: bar.inSettings || bar.canBack
            icon: "arrow-left"; label: "Back"
            onActivated: bar.back()
        }
        Divider { visible: bar.inSettings || bar.canBack }
        // An open playlist: its name and size instead of the tabs.
        Row {
            visible: !!bar.guide
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Text {
                id: guideName
                text: bar.guide ? bar.guide.name : ""
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 20; font.weight: Font.Medium
                textFormat: Text.PlainText
                elide: Text.ElideRight
                width: Math.min(implicitWidth, 300)
            }
            KText {
                anchors.baseline: guideName.baseline
                text: bar.guide ? bar.guide.channels.length.toLocaleString(Qt.locale(), "f", 0) + " channels" : ""
                color: Theme.dim; font.pixelSize: 12; font.letterSpacing: 0.5
            }
        }
    }

    ListView {
        id: tabs
        visible: !bar.guide
        anchors { left: lead.right; leftMargin: lead.width > 0 ? 20 : 0; right: tools.left; rightMargin: 24 }
        height: bar.height
        orientation: ListView.Horizontal
        spacing: bar.inSettings ? 22 : 24
        clip: true
        interactive: contentWidth > width
        boundsBehavior: Flickable.StopAtBounds
        model: bar.inSettings ? bar.settingsTabs : bar.sections
        delegate: Tab {
            required property var modelData
            label: bar.inSettings ? modelData : modelData[0]
            on: bar.inSettings ? bar.shell.tab === modelData : bar.section === modelData[1] && !bar.shell.search
            onActivated: bar.inSettings ? bar.shell.tab = modelData : bar.go(modelData[1])
        }
    }

    Row {
        id: tools
        anchors { right: parent.right; rightMargin: winButtons.visible ? 16 : 32; verticalCenter: parent.verticalCenter }
        spacing: 4

        // Search: an icon that opens into a field; stays open while there is text.
        Rectangle {
            id: search
            visible: !bar.inSettings && !bar.guide
            readonly property bool open: field.activeFocus || (!!bar.shell && bar.shell.search !== "")
            anchors.verticalCenter: parent.verticalCenter
            width: open ? Math.min(260, Math.max(160, bar.width - 940)) : 36; height: 36
            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            color: open ? Theme.alpha(Theme.text, 0.06) : "transparent"
            border.width: open ? 1 : 0
            border.color: field.activeFocus ? Theme.alpha(Theme.accent, 0.7) : Theme.alpha(Theme.text, 0.2)
            clip: true
            IconButton {
                size: 36; iconName: "search"; tip: search.open ? "" : "Search"
                background: null
                onClicked: field.forceActiveFocus()
            }
            TextField {
                id: field
                x: 34; width: parent.width - 34 - (clear.visible ? 30 : 6); height: parent.height
                visible: search.open
                background: null
                color: Theme.text
                placeholderText: bar.section === "discover" ? "Search TMDB" : bar.section === "videos" ? "Search videos"
                               : bar.section === "streams" ? "Search channels" : "Search movies and series"
                placeholderTextColor: Theme.dim
                font.family: Theme.ui; font.pixelSize: 13
                text: bar.shell ? bar.shell.search : ""
                onTextEdited: bar.shell.search = text
                Keys.onEscapePressed: { bar.shell.search = ""; focus = false }
            }
            IconButton {
                id: clear
                visible: search.open && field.text !== ""
                anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
                size: 30; iconName: "x"; tip: "Clear"
                onClicked: { bar.shell.search = ""; field.focus = false }
            }
        }

        // Sort (Movies, Series, Videos), as Shell's sort button.
        Tool {
            id: sortBtn
            visible: !bar.inSettings && !bar.canBack && !!bar.shell && bar.shell.sortable
                     && (bar.section === "videos" ? bar.shell.videos.length > 0 : bar.shell.titles.some(t => t.kind === (bar.section === "series" ? "series" : "movie")))
            iconName: "arrow-up-down"; tip: bar.shell && bar.shell.sortable ? "Sort: " + bar.shell.sortLabel() : ""
            onClicked: bar.popup(bar.shell.sortItems(), sortBtn)
        }
        // An open playlist: the channel played last, and download the playlist again.
        CinemaButton {
            visible: !!bar.guide && !!bar.shell && !!bar.shell.lastChannel
            anchors.verticalCenter: parent.verticalCenter
            implicitHeight: 36
            iconName: "play"
            text: bar.shell && bar.shell.lastChannel ? "Last played · " + bar.shell.lastChannel.name : ""
            onClicked: Streams.play(bar.guide.id, bar.shell.lastChannel.id)
        }
        Item { visible: !!bar.guide; width: 8; height: 1 }
        Tool {
            id: addBtn
            visible: !!bar.shell && !bar.inSettings && !bar.shell.detailTitle && !bar.shell.discoverItem
                     && bar.section !== "discover" && bar.section !== "wishlist" && bar.section !== "downloads"
            iconName: "plus"; tip: bar.section === "streams" ? "Add Playlist" : "Add to Library"
            onClicked: bar.section === "streams" ? bar.shell.addPlaylist()
                     : bar.popup([{ text: "Add Files…", action: () => bar.shell.addFiles() }, { text: "Add Folder…", action: () => bar.shell.addFolder() }], addBtn)
        }
        Tool { visible: !bar.inSettings; iconName: "link"; tip: "Open URL (Ctrl+U)"; onClicked: bar.shell.openUrl() }
        Tool {
            id: refresh
            visible: !bar.inSettings && (!!bar.guide || !!bar.shell && bar.shell.hasMetadata && !bar.canBack)
            iconName: "refresh-cw"; tip: bar.guide ? "Download the playlist again" : "Refresh Metadata"
            enabled: bar.guide ? !Streams.busy : !Library.enriching
            onClicked: bar.guide ? Streams.refresh(bar.guide.id) : Library.refresh()
            RotationAnimation on rotation { running: Library.enriching && !bar.guide; from: 0; to: 360; duration: 1200; loops: Animation.Infinite
                                            onStopped: refresh.rotation = 0 }
        }
        Item { visible: !bar.inSettings; width: 12; height: 1 }
        Divider { visible: !bar.inSettings }
        Item { visible: !bar.inSettings; width: 12; height: 1 }
        // (Not in Settings: its tabs need the room.)
        Tool {
            visible: !bar.inSettings
            iconName: "bookmark"; tip: "Wishlist"
            accent: !!bar.shell && !bar.inSettings && bar.section === "wishlist"
            count: bar.shell && bar.shell.wishlist.length ? String(bar.shell.wishlist.length) : ""
            onClicked: bar.go("wishlist")
        }
        Tool {
            visible: !bar.inSettings
            iconName: "circle-arrow-down"; tip: "Downloads"
            accent: !!bar.shell && !bar.inSettings && bar.section === "downloads"
            count: bar.shell && bar.shell.downloads.length ? String(bar.shell.downloads.length) : ""
            onClicked: bar.go("downloads")
        }
        Tool {
            iconName: "settings"; tip: "Settings"
            accent: bar.inSettings
            onClicked: bar.inSettings ? bar.shell.settings = false : bar.shell.openSettings()
        }
        Item { visible: winButtons.visible; width: 12; height: 1 }
        WindowButtons {
            id: winButtons
            visible: Qt.platform.os !== "osx" && !Prefs.tiling
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
