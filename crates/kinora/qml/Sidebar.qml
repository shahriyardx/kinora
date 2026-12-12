import QtQuick
import app.kinora

// Left column: logo and sections, or the settings tabs while Settings is open.
Rectangle {
    id: side
    property string section
    property bool settings: false
    property string tab
    property var counts: ({})
    signal picked(string section)
    signal tabPicked(string tab)
    signal back()
    signal openSettings()

    width: 244
    color: Theme.side
    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.alpha(Theme.ink, 0.06) }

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
        radius: Theme.r(10)
        color: on ? Theme.alpha(Theme.accent, 0.13) : hov.hovered ? Theme.alpha(Theme.ink, 0.05) : "transparent"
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

        WindowButtons {
            visible: Qt.platform.os === "osx" && !Prefs.tiling
            trafficLights: true
            x: 8
            bottomPadding: 8
        }

        Row {
            leftPadding: 12; bottomPadding: 24
            spacing: 4
            Text {
                text: "Kinora"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 23; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.5 * Theme.st.headingTracking
                textFormat: Text.PlainText
            }
            Rectangle { width: 9; height: 9; radius: Theme.r(5); color: Theme.accent; y: 13 }
        }

        Nav {
            visible: side.settings
            icon: "arrow-left"; label: "Back"
            onActivated: side.back()
        }
        Rectangle { visible: side.settings; width: parent.width - 16; x: 8; height: 1; color: Theme.alpha(Theme.ink, 0.07) }
        Item { visible: side.settings; width: 1; height: 10 }
        Repeater {
            model: side.settings ? ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing", "Shortcuts", "Plugins", "Advanced"] : []
            Nav {
                required property string modelData
                label: modelData
                on: side.tab === modelData
                onActivated: side.tabPicked(modelData)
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
                height: modelData ? 42 : 25
                Rectangle { visible: !entry.modelData; x: 8; y: 12; width: parent.width - 16; height: 1; color: Theme.alpha(Theme.ink, 0.07) }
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
        // Paired devices: a green dot while they can be reached, else "off".
        Column {
            width: parent.width
            Repeater {
                model: JSON.parse(Share.peers)
                Item {
                    required property var modelData
                    width: parent.width; height: 30
                    Icon { name: "monitor"; size: 16; x: 14; anchors.verticalCenter: parent.verticalCenter; tint: Theme.dim }
                    KText { x: 42; width: parent.width - 90; anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name; color: Theme.soft; font.pixelSize: 13 }
                    Rectangle { visible: modelData.online; width: 8; height: 8; radius: Theme.r(4); color: Theme.good
                                anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter } }
                    KText { visible: !modelData.online; text: "off"; color: Theme.dim; font.pixelSize: 12
                            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } }
                }
            }
        }
        // Settings live here on every system (not in the top bar).
        Nav {
            icon: "settings"; label: "Settings"
            onActivated: side.openSettings()
        }
    }
}
