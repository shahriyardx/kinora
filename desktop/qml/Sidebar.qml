import QtQuick
import app.kinora

// Left column: logo and sections, or the settings tabs while Settings is open.
Rectangle {
    id: side
    property string section
    property bool settings: false
    property string tab
    property var counts: ({})
    property int folders: 0
    signal picked(string section)
    signal tabPicked(string tab)
    signal back()
    signal openSettings()

    width: 244
    color: Theme.side
    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Qt.rgba(1, 1, 1, 0.06) }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }

    component Nav: Rectangle {
        id: nav
        property string icon
        property string label
        property string count
        property bool on
        signal activated()
        width: parent.width; height: 42
        radius: 10
        color: on ? Theme.alpha(Theme.accent, 0.13) : hov.hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
        Icon { visible: nav.icon !== ""; name: nav.icon; size: 18; x: 12; anchors.verticalCenter: parent.verticalCenter
               tint: nav.on ? Theme.accent : Theme.dim }
        KText {
            x: nav.icon !== "" ? 42 : 14
            anchors.verticalCenter: parent.verticalCenter
            text: nav.label
            color: nav.on ? Theme.accent : Theme.soft
            font.pixelSize: 15; font.weight: nav.on ? Font.DemiBold : Font.Medium
        }
        KText {
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            text: nav.count
            color: Theme.dim
            font.pixelSize: 12
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: nav.activated() }
    }

    Column {
        x: 14; y: 24
        width: parent.width - 28
        spacing: 2

        Row {
            leftPadding: 12; bottomPadding: 24
            spacing: 4
            Text {
                text: "Kinora"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 23; font.weight: Font.ExtraBold; font.letterSpacing: -0.5
                textFormat: Text.PlainText
            }
            Rectangle { width: 9; height: 9; radius: 5; color: Theme.accent; y: 13 }
        }

        Nav {
            visible: side.settings
            icon: "arrow-left"; label: "Back"
            onActivated: side.back()
        }
        Rectangle { visible: side.settings; width: parent.width - 16; x: 8; height: 1; color: Qt.rgba(1, 1, 1, 0.07) }
        Item { visible: side.settings; width: 1; height: 10 }
        Repeater {
            model: side.settings ? ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Shortcuts", "Plugins", "Advanced"] : []
            Nav {
                required property string modelData
                label: modelData
                on: side.tab === modelData
                onActivated: side.tabPicked(modelData)
            }
        }

        Repeater {
            model: side.settings ? [] : [
                ["house", "Home", "home"], ["film", "Movies", "movies"], ["tv", "Series", "series"],
                ["radio-tower", "Streams", "streams"], null, ["sparkles", "Discover", "discover"], ["bookmark", "Wishlist", "wishlist"]]
            Item {
                id: entry
                required property var modelData
                width: parent.width
                height: modelData ? 42 : 25
                Rectangle { visible: !entry.modelData; x: 8; y: 12; width: parent.width - 16; height: 1; color: Qt.rgba(1, 1, 1, 0.07) }
                Nav {
                    visible: !!entry.modelData
                    icon: entry.modelData ? entry.modelData[0] : ""
                    label: entry.modelData ? entry.modelData[1] : ""
                    count: entry.modelData && side.counts[entry.modelData[2]] ? side.counts[entry.modelData[2]] : ""
                    on: !!entry.modelData && side.section === entry.modelData[2]
                    onActivated: side.picked(entry.modelData[2])
                }
            }
        }
    }

    Column {
        visible: !side.settings
        x: 14; width: parent.width - 28
        anchors { bottom: parent.bottom; bottomMargin: Prefs.tiling ? 24 : 14 }
        spacing: 8
        Row {
            visible: side.folders > 0
            leftPadding: 12
            spacing: 10
            Rectangle { width: 7; height: 7; radius: 4; color: "#5bd49a"; anchors.verticalCenter: parent.verticalCenter }
            KText {
                text: "Watching " + side.folders + (side.folders === 1 ? " folder" : " folders")
                color: Theme.dim
                font.pixelSize: 13
            }
        }
        // With window buttons in the corner, settings and refresh live here (see Shell's search box).
        Nav {
            visible: !Prefs.tiling
            icon: "settings"; label: "Settings"
            onActivated: side.openSettings()
            IconButton {
                id: refresh
                anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                size: 32
                iconName: "refresh-cw"; tip: "Refresh Metadata"
                enabled: !Library.enriching
                onClicked: Library.refresh()
                RotationAnimation on rotation { running: Library.enriching; from: 0; to: 360; duration: 1200; loops: Animation.Infinite
                                                onStopped: refresh.rotation = 0 }
            }
        }
    }
}
