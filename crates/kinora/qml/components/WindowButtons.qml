import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Our own minimize / maximize (or full screen) / close buttons: round, like the app's other icon
// buttons (the back button beside them). Close turns red on hover. Hidden under tiling compositors.
Row {
    id: r
    property bool fullscreenButton: false   // the middle button toggles full screen instead of maximize
    signal fullscreenClicked()
    property bool trafficLights: false
    visible: !Prefs.tiling
    spacing: r.trafficLights ? 0 : 6
    z: 10

    function zoom() {
        if (fullscreenButton) fullscreenClicked()
        else if (Window.window.visibility === Window.Maximized) Window.window.showNormal()
        else Window.window.showMaximized()
    }

    component Caption: AbstractButton {
        id: c
        property string iconName
        property real iconSize: 16
        property bool danger: false
        property string tip
        property color lightColor: "transparent"
        implicitWidth: r.trafficLights ? 20 : 36
        implicitHeight: r.trafficLights ? 24 : 36
        hoverEnabled: true
        focusPolicy: Qt.TabFocus
        background: Rectangle {
            visible: !r.trafficLights
            radius: Theme.r(width / 2)
            color: c.danger && (c.hovered || c.pressed) ? (c.pressed ? "#a32518" : "#c42b1c")
                 : c.pressed ? Theme.alpha(Theme.ink, 0.14) : c.hovered ? Theme.alpha(Theme.ink, 0.08) : "transparent"
            border.width: c.visualFocus ? 2 : 0
            border.color: Theme.accent
            Behavior on color { ColorAnimation { duration: 90 } }
        }
        contentItem: Item {
            Rectangle {
                visible: r.trafficLights
                anchors.centerIn: parent
                width: 12; height: 12; radius: Theme.r(6)
                color: c.pressed ? Qt.darker(c.lightColor, 1.2) : c.lightColor
                border.width: c.visualFocus ? 1 : 0
                border.color: Theme.text
            }
            Icon {
                anchors.centerIn: parent
                visible: !r.trafficLights || c.hovered || c.visualFocus
                name: c.iconName; size: r.trafficLights ? 8 : c.iconSize
                tint: r.trafficLights ? "#3b2520" : "transparent"
                opacity: c.hovered ? 1 : 0.85
            }
        }
        ToolTip.visible: tip !== "" && hovered
        ToolTip.delay: 800
        ToolTip.text: tip
    }

    Caption { visible: r.trafficLights; iconName: "x"; lightColor: "#ff5f57"; tip: "Close"; onClicked: Window.window.close() }
    Caption { iconName: "minus"; lightColor: "#febc2e"; tip: "Minimize"; onClicked: Window.window.showMinimized() }
    Caption {
        iconName: r.fullscreenButton ? (Window.window.visibility === Window.FullScreen ? "minimize" : "maximize")
                                     : (r.trafficLights ? "plus" : Window.window.visibility === Window.Maximized ? "copy" : "square")
        lightColor: "#28c840"
        iconSize: r.fullscreenButton ? 15 : 13
        tip: r.fullscreenButton ? "Full screen (F)" : Window.window.visibility === Window.Maximized ? "Restore" : "Maximize"
        onClicked: r.zoom()
    }
    Caption { visible: !r.trafficLights; iconName: "x"; danger: true; tip: "Close"; onClicked: Window.window.close() }
}
