import QtQuick
import app.kinora

// Catppuccin's sidebar (based on Sidebar.qml): every section's icon in its own pastel colour, the
// open one on a surface0 fill, and the flavour picker at the bottom.
Rectangle {
    id: side
    readonly property string placement: "left"
    property var shell: null
    readonly property var cat: Theme.sCatppuccin
    readonly property var c: cat.cp
    readonly property bool settings: !!shell && shell.settings
    readonly property var counts: !shell ? ({}) : ({
        movies: shell.titles.filter(t => t.kind === "movie").length, series: shell.titles.filter(t => t.kind === "series").length,
        videos: shell.videos.length, streams: shell.playlists.length, wishlist: shell.wishlist.length, downloads: shell.downloads.length })

    width: 244
    height: shell ? shell.height : 0
    color: c.mantle

    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }

    component Nav: Rectangle {
        id: nav
        property string icon
        property color tint: side.c.overlay1
        property string label
        property string count
        property bool on
        signal activated()
        width: parent.width; height: 40
        radius: Theme.r(10)
        color: on ? side.c.surface0 : hov.hovered ? Theme.alpha(side.c.surface0, 0.55) : "transparent"
        Icon { visible: nav.icon !== ""; name: nav.icon; size: 18; x: 12; anchors.verticalCenter: parent.verticalCenter; tint: nav.tint }
        KText {
            x: nav.icon !== "" ? 42 : 14
            anchors.verticalCenter: parent.verticalCenter
            text: nav.label
            color: nav.on ? side.c.text : side.c.subtext0
            font.pixelSize: 15; font.weight: nav.on ? Font.DemiBold : Font.Medium
        }
        KText {
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            text: nav.count
            color: side.c.overlay0
            font.pixelSize: 12
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: nav.activated() }
    }

    Column {
        x: 12; y: 24
        width: parent.width - 24
        spacing: 3

        WindowButtons {
            visible: Qt.platform.os === "osx" && !Prefs.tiling
            trafficLights: true
            x: 8
            bottomPadding: 8
        }

        // Logo: three pastel dots and the name.
        Row {
            leftPadding: 12; bottomPadding: 22
            spacing: 4
            Repeater {
                model: ["mauve", "pink", "blue"]
                Rectangle { required property string modelData; width: 7; height: 7; radius: 3.5; y: 11; color: side.c[modelData] }
            }
            Item { width: 4; height: 1 }
            Text {
                text: "kinora"
                color: side.c.text
                font.family: Theme.display; font.pixelSize: 22; font.weight: Font.ExtraBold; font.letterSpacing: -0.3
                textFormat: Text.PlainText
            }
        }

        Nav {
            visible: side.settings
            icon: "arrow-left"; label: "Back"
            onActivated: side.shell.settings = false
        }
        Rectangle { visible: side.settings; width: parent.width - 16; x: 8; height: 1; color: side.c.surface0 }
        Item { visible: side.settings; width: 1; height: 10 }
        Repeater {
            model: side.settings ? ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing", "Shortcuts", "Plugins", "Advanced"] : []
            Nav {
                required property string modelData
                label: modelData
                on: !!side.shell && side.shell.tab === modelData
                onActivated: side.shell.tab = modelData
            }
        }

        Repeater {
            model: side.settings ? [] : [
                ["house", "Home", "home"], ["film", "Movies", "movies"], ["tv", "Series", "series"], ["play", "Videos", "videos"],
                ["radio-tower", "Streams", "streams"], null, ["sparkles", "Discover", "discover"], ["bookmark", "Wishlist", "wishlist"],
                ["circle-arrow-down", "Downloads", "downloads"]]
            Item {
                id: entry
                required property var modelData
                width: parent.width
                height: modelData ? 40 : 21
                Rectangle { visible: !entry.modelData; x: 8; y: 10; width: parent.width - 16; height: 1; color: side.c.surface0 }
                Nav {
                    visible: !!entry.modelData
                    icon: entry.modelData ? entry.modelData[0] : ""
                    tint: entry.modelData ? side.cat.sectionColor(entry.modelData[2]) : side.c.overlay1
                    label: entry.modelData ? entry.modelData[1] : ""
                    count: entry.modelData && side.counts[entry.modelData[2]] ? side.counts[entry.modelData[2]] : ""
                    on: !!entry.modelData && !!side.shell && side.shell.section === entry.modelData[2]
                    onActivated: { side.shell.section = entry.modelData[2]; side.shell.detail = ""; side.shell.playlist = "" }
                }
            }
        }
    }

    Column {
        visible: !side.settings
        x: 12; width: parent.width - 24
        anchors { bottom: parent.bottom; bottomMargin: Prefs.tiling ? 24 : 14 }
        spacing: 8
        // Paired devices: a green dot while they can be reached, else "off".
        Column {
            width: parent.width
            Repeater {
                model: JSON.parse(Share.peers)
                Item {
                    required property var modelData
                    required property int index
                    width: parent.width; height: 30
                    Icon { name: "monitor"; size: 16; x: 14; anchors.verticalCenter: parent.verticalCenter; tint: side.c.overlay1 }
                    KText { x: 42; width: parent.width - 90; anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name; color: side.c.subtext1; font.pixelSize: 13 }
                    Rectangle { visible: modelData.online; width: 8; height: 8; radius: 4; color: side.c.green
                                anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter } }
                    KText { visible: !modelData.online; text: "off"; color: side.c.overlay0; font.pixelSize: 12
                            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } }
                }
            }
        }
        CatppuccinFlavours { width: parent.width - 8; x: 4; bottomPadding: 6 }
        Nav {
            icon: "settings"; label: "Settings"
            tint: side.c.lavender
            onActivated: side.shell.openSettings()
        }
    }
}
