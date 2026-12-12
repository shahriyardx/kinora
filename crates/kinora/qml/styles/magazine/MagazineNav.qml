import QtQuick
import app.kinora

// Magazine's masthead: italic serif wordmark, section links (the open one underlined in red),
// today's date and Settings on the right, a 2 px ink rule below. In Settings: Back and the tabs.
Item {
    id: nav
    property var shell: null   // null, not undefined: Shell sets it only when the property exists
    readonly property string placement: "top"
    width: shell ? shell.width : 0
    height: 68

    readonly property var sections: [["Home", "home"], ["Movies", "movies"], ["Series", "series"], ["Videos", "videos"],
        ["Streams", "streams"], ["Discover", "discover"], ["Wishlist", "wishlist"], ["Downloads", "downloads"]]
    readonly property var tabs: ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing", "Shortcuts", "Plugins", "Advanced"]
    readonly property bool inSettings: !!shell && shell.settings

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }

    component Link: Text {
        id: link
        property bool on
        signal activated()
        color: on ? Theme.text : hov.hovered ? Theme.text : Theme.muted
        font.family: Theme.ui; font.pixelSize: 13; font.weight: on ? Font.DemiBold : Font.Normal
        textFormat: Text.PlainText
        Rectangle {
            visible: link.on
            y: link.baselineOffset + 6
            width: link.width; height: 2
            color: Theme.accent
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: link.activated() }
    }

    Text {
        id: logo
        x: 40; y: 14
        text: "Kinora"
        color: Theme.text
        font.family: Theme.display; font.italic: true; font.weight: Font.DemiBold; font.pixelSize: 30
        textFormat: Text.PlainText
        TapHandler { onTapped: if (nav.shell) { nav.shell.settings = false; nav.shell.section = "home" } }
    }

    Row {
        id: links
        x: logo.x + logo.width + 30
        y: logo.y + logo.baselineOffset - fm.ascent
        spacing: 18
        Link {
            visible: nav.inSettings
            text: "← Back"
            onActivated: nav.shell.settings = false
        }
        Repeater {
            model: nav.inSettings ? nav.tabs : nav.sections
            Link {
                required property var modelData
                readonly property string key: nav.inSettings ? modelData : modelData[1]
                text: nav.inSettings ? modelData : modelData[0]
                on: nav.inSettings ? nav.shell.tab === key : nav.shell.section === key
                onActivated: {
                    if (nav.inSettings) { nav.shell.tab = key; return }
                    nav.shell.section = key; nav.shell.detail = ""; nav.shell.playlist = ""
                }
            }
        }
    }

    FontMetrics { id: fm; font.family: Theme.ui; font.pixelSize: 13 }

    Text {
        // Only while the links leave room for it.
        visible: links.x + links.width + 40 + implicitWidth < x
        anchors { right: settingsLink.visible ? settingsLink.left : parent.right; rightMargin: settingsLink.visible ? 22 : 40 }
        anchors.baseline: logo.baseline
        text: new Date().toLocaleDateString(Qt.locale(), "dddd, d MMMM")
        color: Theme.muted
        font.family: Theme.display; font.italic: true; font.pixelSize: 14
        textFormat: Text.PlainText
    }
    Link {
        id: settingsLink
        visible: !nav.inSettings
        anchors { right: parent.right; rightMargin: 40 }
        anchors.baseline: logo.baseline
        text: "Settings"
        onActivated: nav.shell.openSettings()
    }

    Rectangle { anchors.bottom: parent.bottom; x: 40; width: parent.width - 80; height: 2; color: Theme.text }
}
