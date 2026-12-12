import QtQuick
import app.kinora

// Cinema's top bar: the KINORA wordmark and the sections as tabs, the active one underlined in the
// accent; Wishlist, Downloads and Settings on the right. While Settings is open: Back and the
// settings tabs. The tabs scroll sideways when the window is too narrow for them.
Rectangle {
    id: bar
    readonly property string placement: "top"
    property var shell: null
    width: shell ? shell.width : 0
    height: 60
    color: Theme.bg

    readonly property bool inSettings: !!shell && shell.settings
    readonly property var sections: [["Home", "home"], ["Movies", "movies"], ["Series", "series"], ["Videos", "videos"],
                                     ["Streams", "streams"], ["Discover", "discover"]]
    readonly property var settingsTabs: ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing",
                                         "Shortcuts", "Plugins", "Advanced"]

    function go(s) { shell.section = s; shell.detail = ""; shell.playlist = ""; shell.settings = false }

    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.alpha(Theme.text, 0.1) }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }
    TapHandler { onDoubleTapped: { const w = parent.Window.window; w.visibility === Window.Maximized ? w.showNormal() : w.showMaximized() } }

    // One tab: a label, underlined in the accent while on.
    component Tab: Item {
        id: tab
        property string label
        property string icon
        property string count
        property bool on
        signal activated()
        width: row.implicitWidth + 2; height: bar.height
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 5
            Icon { visible: tab.icon !== ""; name: tab.icon; size: 15; anchors.verticalCenter: parent.verticalCenter
                   tint: tab.on || hov.hovered ? Theme.text : Theme.muted }
            KText {
                anchors.verticalCenter: parent.verticalCenter
                text: tab.label
                color: tab.on || hov.hovered ? Theme.text : Theme.muted
                font.pixelSize: 13; font.weight: tab.on ? Font.DemiBold : Font.Medium; font.letterSpacing: 0.4
                Behavior on color { ColorAnimation { duration: 120 } }
            }
            KText {
                visible: tab.count !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: tab.count
                color: Theme.accent
                font.pixelSize: 11; font.weight: Font.DemiBold
            }
        }
        Rectangle {
            anchors { bottom: parent.bottom; bottomMargin: 14; horizontalCenter: parent.horizontalCenter }
            width: tab.on ? row.implicitWidth : 0; height: 1.5
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: tab.activated() }
    }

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

    // Settings: Back, after the wordmark.
    Tab {
        id: back
        visible: bar.inSettings
        anchors.left: mark.right; anchors.leftMargin: 34
        icon: "arrow-left"; label: "Back"
        onActivated: bar.shell.settings = false
    }
    Rectangle {
        visible: bar.inSettings
        anchors { left: back.right; leftMargin: 20; verticalCenter: parent.verticalCenter }
        width: 1; height: 18; color: Theme.alpha(Theme.text, 0.18)
    }

    ListView {
        id: tabs
        anchors { left: bar.inSettings ? back.right : mark.right; leftMargin: bar.inSettings ? 41 : 34
                  right: bar.inSettings ? parent.right : end.left; rightMargin: 20 }
        height: bar.height
        orientation: ListView.Horizontal
        spacing: 24
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: bar.inSettings ? bar.settingsTabs : bar.sections
        delegate: Tab {
            required property var modelData
            label: bar.inSettings ? modelData : modelData[0]
            on: bar.inSettings ? bar.shell.tab === modelData : bar.shell.section === modelData[1]
            onActivated: bar.inSettings ? bar.shell.tab = modelData : bar.go(modelData[1])
        }
    }

    Row {
        id: end
        visible: !bar.inSettings
        anchors { right: parent.right; rightMargin: 24 }
        height: bar.height
        spacing: 24
        Tab { label: "Wishlist"; on: !!bar.shell && bar.shell.section === "wishlist"
              count: bar.shell && bar.shell.wishlist.length ? String(bar.shell.wishlist.length) : ""
              onActivated: bar.go("wishlist") }
        Tab { label: "Downloads"; on: !!bar.shell && bar.shell.section === "downloads"
              count: bar.shell && bar.shell.downloads.length ? String(bar.shell.downloads.length) : ""
              onActivated: bar.go("downloads") }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            size: 40; iconName: "settings"; tip: "Settings"
            onClicked: bar.shell.openSettings()
        }
    }
}
