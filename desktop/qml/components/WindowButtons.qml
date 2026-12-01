import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Our own minimize / maximize (or full screen) / close buttons, shaped like Windows caption
// buttons: flat 46×32 blocks meant to sit flush in the window's top-right corner, apart from
// the app's round buttons. Close turns red on hover. Hidden under tiling compositors.
Row {
    id: r
    property bool fullscreenButton: false   // the middle button toggles full screen instead of maximize
    signal fullscreenClicked()
    visible: !Prefs.tiling
    z: 10

    component Caption: AbstractButton {
        id: c
        property string iconName
        property real iconSize: 16
        property bool danger: false
        property string tip
        implicitWidth: 46; implicitHeight: 32
        hoverEnabled: true
        focusPolicy: Qt.TabFocus
        background: Rectangle {
            color: c.danger && (c.hovered || c.pressed) ? (c.pressed ? "#a32518" : "#c42b1c")
                 : c.pressed ? Qt.rgba(1, 1, 1, 0.14) : c.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
            border.width: c.visualFocus ? 2 : 0
            border.color: Theme.accent
            Behavior on color { ColorAnimation { duration: 90 } }
        }
        contentItem: Item {
            Icon { anchors.centerIn: parent; name: c.iconName; size: c.iconSize; opacity: c.hovered || c.danger && c.hovered ? 1 : 0.85 }
        }
        ToolTip.visible: tip !== "" && hovered
        ToolTip.delay: 800
        ToolTip.text: tip
    }

    Caption { iconName: "minus"; tip: "Minimize"; onClicked: Window.window.showMinimized() }
    Caption {
        iconName: r.fullscreenButton ? (Window.window.visibility === Window.FullScreen ? "minimize" : "maximize")
                                     : (Window.window.visibility === Window.Maximized ? "copy" : "square")
        iconSize: r.fullscreenButton ? 15 : 13
        tip: r.fullscreenButton ? "Full screen (F)" : Window.window.visibility === Window.Maximized ? "Restore" : "Maximize"
        onClicked: {
            if (r.fullscreenButton) r.fullscreenClicked()
            else if (Window.window.visibility === Window.Maximized) Window.window.showNormal()
            else Window.window.showMaximized()
        }
    }
    Caption { iconName: "x"; danger: true; tip: "Close"; onClicked: Window.window.close() }
}
