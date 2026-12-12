import QtQuick
import app.kinora

// Bold's sidebar: an orange panel with a tilted wordmark; every section a white box with a black
// outline and hard shadow, the open one yellow and lifted. In Settings: Back and the settings tabs.
Rectangle {
    id: nav
    property var shell: null   // null, not undefined: Shell sets it only when the property exists
    readonly property string placement: "left"
    width: 224
    height: shell ? shell.height : 0
    color: Theme.side
    Rectangle { anchors.right: parent.right; width: 3; height: parent.height; color: Theme.text }

    readonly property var counts: !shell ? ({}) : ({
        movies: shell.titles.filter(t => t.kind === "movie").length, series: shell.titles.filter(t => t.kind === "series").length,
        videos: shell.videos.length, streams: shell.playlists.length, wishlist: shell.wishlist.length, downloads: shell.downloads.length })
    function go(s) { shell.section = s; shell.detail = ""; shell.playlist = "" }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }

    component Box: Item {
        id: box
        property string icon
        property string label
        property string count
        property bool on
        signal activated()
        width: parent.width - 6; height: 38
        readonly property int lift: on ? 2 : hov.hovered ? 1 : 0
        Rectangle {   // hard shadow
            x: 4 + box.lift; y: 4 + box.lift
            width: parent.width; height: parent.height
            color: Theme.text
        }
        Rectangle {
            x: -box.lift; y: -box.lift
            width: parent.width; height: parent.height
            color: box.on ? "#ffd23f" : hov.hovered ? "#fff6d6" : "#ffffff"
            border.width: 3; border.color: Theme.text
            Icon { visible: box.icon !== ""; name: box.icon; size: 16; x: 11; anchors.verticalCenter: parent.verticalCenter; tint: Theme.text }
            KText {
                x: box.icon !== "" ? 36 : 12
                width: parent.width - x - (cnt.visible ? cnt.width + 14 : 8)
                anchors.verticalCenter: parent.verticalCenter
                text: box.label.toUpperCase()
                font.family: Theme.display; font.pixelSize: 14; font.letterSpacing: 0.3
            }
            Rectangle {   // count badge: black with yellow numbers
                id: cnt
                visible: box.count !== ""
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                width: num.implicitWidth + 10; height: 20
                color: Theme.text
                KText { id: num; anchors.centerIn: parent; text: box.count; color: "#ffd23f"; font.family: Theme.display; font.pixelSize: 11 }
            }
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: box.activated() }
    }

    Text {
        id: mark
        x: 24; y: 40   // on the search row (KStyle.barInset)
        text: "KINORA!"
        rotation: -4
        color: Theme.text
        font.family: Theme.display; font.pixelSize: 32; font.letterSpacing: -0.5
        textFormat: Text.PlainText
    }

    Column {
        x: 24; y: 120   // where the pages' headings start
        width: parent.width - 48
        spacing: 10

        Box {
            visible: !!nav.shell && nav.shell.settings
            icon: "arrow-left"; label: "Back"
            onActivated: nav.shell.settings = false
        }
        Item { visible: !!nav.shell && nav.shell.settings; width: 1; height: 4 }
        Repeater {
            model: nav.shell && nav.shell.settings ? ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing", "Shortcuts", "Plugins", "Advanced"] : []
            Box {
                required property string modelData
                label: modelData
                on: nav.shell.tab === modelData
                onActivated: nav.shell.tab = modelData
            }
        }

        Repeater {
            model: !nav.shell || nav.shell.settings ? [] : [
                ["house", "Home", "home"], ["film", "Movies", "movies"], ["tv", "Series", "series"], ["play", "Videos", "videos"],
                ["radio-tower", "Streams", "streams"], null, ["sparkles", "Discover", "discover"], ["bookmark", "Wishlist", "wishlist"],
                ["circle-arrow-down", "Downloads", "downloads"]]
            Item {
                id: entry
                required property var modelData
                width: parent.width
                height: modelData ? 38 : 6
                Box {
                    visible: !!entry.modelData
                    icon: entry.modelData ? entry.modelData[0] : ""
                    label: entry.modelData ? entry.modelData[1] : ""
                    count: entry.modelData && nav.counts[entry.modelData[2]] ? nav.counts[entry.modelData[2]] : ""
                    on: !!entry.modelData && nav.shell.section === entry.modelData[2]
                    onActivated: nav.go(entry.modelData[2])
                }
            }
        }
    }

    Column {
        visible: !!nav.shell && !nav.shell.settings
        x: 24; width: parent.width - 48
        anchors { bottom: parent.bottom; bottomMargin: 40 }
        spacing: 8
        // Paired devices: a green square while they can be reached, else "OFF".
        Repeater {
            model: JSON.parse(Share.peers)
            Item {
                required property var modelData
                width: parent.width; height: 24
                Icon { name: "monitor"; size: 16; x: 4; anchors.verticalCenter: parent.verticalCenter; tint: Theme.text }
                KText { x: 28; width: parent.width - 70; anchors.verticalCenter: parent.verticalCenter
                        text: modelData.name; font.pixelSize: 13; font.weight: Font.DemiBold }
                Rectangle { visible: modelData.online; width: 10; height: 10; color: "#4ade80"; border.width: 2; border.color: Theme.text
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter } }
                KText { visible: !modelData.online; text: "OFF"; font.family: Theme.display; font.pixelSize: 11
                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter } }
            }
        }
        Box {
            icon: "settings"; label: "Settings"
            onActivated: nav.shell.openSettings()
        }
    }
}
