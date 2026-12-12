import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Compact's sidebar: a 58 px rail of icons with tooltips. In Settings it shows Back and one icon
// per settings tab.
Rectangle {
    id: rail
    property var shell: null
    readonly property string placement: "left"
    readonly property var st: Theme.sCompact
    width: 58
    height: shell ? shell.height : 0
    color: Theme.side
    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: rail.st.border }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }

    readonly property var counts: shell ? ({
        movies: shell.titles.filter(t => t.kind === "movie").length, series: shell.titles.filter(t => t.kind === "series").length,
        videos: shell.videos.length, streams: shell.playlists.length, wishlist: shell.wishlist.length, downloads: shell.downloads.length }) : ({})

    component Tile: AbstractButton {
        id: tile
        property string iconName
        property string tip
        property bool on
        width: 38; height: 38
        anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
        hoverEnabled: true
        background: Rectangle {
            radius: Theme.r(14)
            color: tile.on || tile.hovered ? rail.st.tile : "transparent"
        }
        contentItem: Item {
            Icon { anchors.centerIn: parent; name: tile.iconName; size: 18; tint: tile.on ? Theme.accent : tile.hovered ? Theme.text : Theme.muted }
        }
        ToolTip.visible: hovered
        ToolTip.delay: 300
        ToolTip.text: tip
    }

    Column {
        y: 14
        width: parent.width
        spacing: 6

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 30; height: 30; radius: Theme.r(14)
            color: Theme.accent
            Text {
                anchors.centerIn: parent
                text: "K"
                color: Theme.accentInk
                font.family: Theme.display; font.pixelSize: 16; font.weight: Font.Bold
            }
        }
        Item { width: 1; height: 14 }

        Tile {
            visible: !!rail.shell && rail.shell.settings
            iconName: "arrow-left"; tip: "Back"
            onClicked: rail.shell.settings = false
        }
        Rectangle { visible: !!rail.shell && rail.shell.settings; width: 26; height: 1; color: rail.st.border; anchors.horizontalCenter: parent.horizontalCenter }
        Repeater {
            model: rail.shell && rail.shell.settings ? [
                ["sliders-horizontal", "General"], ["play", "Playback"], ["film", "Video"], ["volume-2", "Audio"],
                ["captions", "Subtitles"], ["folder", "Library"], ["monitor", "Sharing"], ["keyboard", "Shortcuts"],
                ["puzzle", "Plugins"], ["gauge", "Advanced"]] : []
            Tile {
                required property var modelData
                iconName: modelData[0]; tip: modelData[1]
                on: rail.shell.tab === modelData[1]
                onClicked: rail.shell.tab = modelData[1]
            }
        }

        Repeater {
            model: rail.shell && !rail.shell.settings ? [
                ["house", "Home", "home"], ["film", "Movies", "movies"], ["tv", "Series", "series"], ["play", "Videos", "videos"],
                ["radio-tower", "Streams", "streams"], null, ["sparkles", "Discover", "discover"], ["bookmark", "Wishlist", "wishlist"],
                ["circle-arrow-down", "Downloads", "downloads"]] : []
            Item {
                id: entry
                required property var modelData
                width: rail.width
                height: modelData ? 38 : 13
                Rectangle { visible: !entry.modelData; y: 6; width: 26; height: 1; color: rail.st.border; anchors.horizontalCenter: parent.horizontalCenter }
                Tile {
                    visible: !!entry.modelData
                    iconName: entry.modelData ? entry.modelData[0] : ""
                    tip: !entry.modelData ? "" : entry.modelData[1] + (rail.counts[entry.modelData[2]] ? "  " + rail.counts[entry.modelData[2]] : "")
                    on: !!entry.modelData && rail.shell.section === entry.modelData[2] && !rail.shell.detail
                    onClicked: { rail.shell.section = entry.modelData[2]; rail.shell.detail = ""; rail.shell.playlist = "" }
                }
            }
        }
    }

    Column {
        visible: !!rail.shell && !rail.shell.settings
        width: parent.width
        anchors { bottom: parent.bottom; bottomMargin: 14 }
        spacing: 6
        // Paired devices: a monitor each, a green dot while it can be reached.
        Repeater {
            model: JSON.parse(Share.peers)
            Item {
                required property var modelData
                width: rail.width; height: 30
                Icon { anchors.centerIn: parent; name: "monitor"; size: 16; tint: modelData.online ? Theme.soft : Theme.dim }
                Rectangle { visible: modelData.online; width: 6; height: 6; radius: 3; color: Theme.good; x: parent.width / 2 + 6; y: 6 }
                HoverHandler { id: peerHover }
                ToolTip.visible: peerHover.hovered
                ToolTip.delay: 300
                ToolTip.text: modelData.name + (modelData.online ? "" : " (off)")
            }
        }
        Tile { iconName: "settings"; tip: "Settings"; onClicked: rail.shell.openSettings() }
    }
}
