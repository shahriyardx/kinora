import QtQuick
import app.kinora

// Swiss sidebar: the wordmark, then sections as plain text (inactive grey, active black and bold
// after a red arrow) and a 1 px black rule on the right. In Settings: Back and the settings tabs.
Rectangle {
    id: nav
    property var shell: null   // must not be undefined: Shell sets it only when the property exists
    readonly property string placement: "left"
    height: shell ? shell.height : 0
    width: 200
    color: Theme.bg
    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.text }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }

    // One line of the list: plain text, the active one bold black after a red arrow.
    component Entry: Item {
        id: e
        property string label
        property string count
        property bool on
        property bool back: false
        signal activated()
        width: parent.width; height: 28
        Text {
            id: arrow
            visible: e.on || e.back
            anchors.verticalCenter: parent.verticalCenter
            text: e.back ? "←" : "→"
            color: Theme.accent
            font.family: Theme.ui; font.pixelSize: 15; font.weight: Font.Bold
        }
        Text {
            x: arrow.visible ? arrow.implicitWidth + 6 : 0
            width: parent.width - x - cnt.implicitWidth - 6
            anchors.verticalCenter: parent.verticalCenter
            text: e.label
            elide: Text.ElideRight
            textFormat: Text.PlainText
            color: e.on || e.back || hov.hovered ? Theme.text : Theme.dim
            font.family: Theme.ui; font.pixelSize: 15; font.weight: e.on ? Font.Bold : Font.Medium
        }
        Text {
            id: cnt
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            text: e.count
            color: e.on ? Theme.accent : Theme.dim
            font.family: Theme.ui; font.pixelSize: 11; font.weight: Font.Bold; font.features: { "tnum": 1 }
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: e.activated() }
    }

    readonly property var counts: !shell ? ({}) : ({
        movies: shell.titles.filter(t => t.kind === "movie").length, series: shell.titles.filter(t => t.kind === "series").length,
        videos: shell.videos.length, streams: shell.playlists.length, wishlist: shell.wishlist.length, downloads: shell.downloads.length })

    // Spacing as on the pages: 40 px from the window's left edge and top, 24 px before the rule.
    Column {
        x: 40; y: Theme.st.barTop
        width: parent.width - 64

        WindowButtons {
            visible: Qt.platform.os === "osx" && !Prefs.tiling
            trafficLights: true
            bottomPadding: 12
        }

        // As tall as the search box beside it, so the two share a centre line.
        Text {
            height: 40
            verticalAlignment: Text.AlignVCenter
            text: "Kinora"
            color: Theme.text
            font.family: Theme.display; font.pixelSize: 22; font.weight: Font.ExtraBold; font.letterSpacing: -0.8
            textFormat: Text.PlainText
        }
        Item { width: 1; height: 40 }

        Entry {
            visible: !!nav.shell && nav.shell.settings
            back: true; label: "Back"
            onActivated: nav.shell.settings = false
        }
        Item { visible: !!nav.shell && nav.shell.settings; width: 1; height: 16 }
        Repeater {
            model: nav.shell && nav.shell.settings ? ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing", "Shortcuts", "Plugins", "Advanced"] : []
            Entry {
                required property string modelData
                label: modelData
                on: nav.shell.tab === modelData
                onActivated: nav.shell.tab = modelData
            }
        }

        Repeater {
            model: !nav.shell || nav.shell.settings ? [] : [
                ["Home", "home"], ["Movies", "movies"], ["Series", "series"], ["Videos", "videos"], ["Streams", "streams"],
                null, ["Discover", "discover"], ["Wishlist", "wishlist"], ["Downloads", "downloads"]]
            Item {
                id: slot
                required property var modelData
                width: parent.width
                height: modelData ? 28 : 16
                Entry {
                    visible: !!slot.modelData
                    label: slot.modelData ? slot.modelData[0] : ""
                    count: slot.modelData && nav.counts[slot.modelData[1]] ? nav.counts[slot.modelData[1]] : ""
                    on: !!slot.modelData && nav.shell.section === slot.modelData[1]
                    onActivated: { nav.shell.section = slot.modelData[1]; nav.shell.detail = ""; nav.shell.playlist = "" }
                }
            }
        }
    }

    Column {
        visible: !!nav.shell && !nav.shell.settings
        x: 40; width: parent.width - 64
        anchors { bottom: parent.bottom; bottomMargin: 40 }
        // Paired devices: a red square while they can be reached, else "off".
        Repeater {
            model: JSON.parse(Share.peers)
            Item {
                required property var modelData
                width: parent.width; height: 24
                Text {
                    width: parent.width - 30; anchors.verticalCenter: parent.verticalCenter
                    text: modelData.name; elide: Text.ElideRight; textFormat: Text.PlainText
                    color: Theme.muted; font.family: Theme.ui; font.pixelSize: 12
                }
                Rectangle { visible: modelData.online; width: 6; height: 6; color: Theme.accent
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
                Text { visible: !modelData.online; text: "off"; color: Theme.dim; font.family: Theme.ui; font.pixelSize: 11
                       anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
            }
        }
        Rectangle { width: parent.width; height: 1; color: Theme.text; visible: JSON.parse(Share.peers).length > 0 }
        Item { width: 1; height: 8; visible: JSON.parse(Share.peers).length > 0 }
        Entry {
            label: "Settings"
            onActivated: nav.shell.openSettings()
        }
    }
}
