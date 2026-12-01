import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Round icon button with a hover highlight and an optional tooltip.
AbstractButton {
    id: b
    property string iconName
    property int size: 40
    property real iconScale: 0.5
    property string tip
    implicitWidth: size; implicitHeight: size
    hoverEnabled: true
    focusPolicy: Qt.TabFocus   // Tab reaches it (with a focus ring); clicks leave the keyboard focus alone
    opacity: enabled ? 1 : 0.35
    background: Rectangle {
        radius: width / 2
        border.width: b.visualFocus ? 2 : 0
        border.color: Theme.accent
        color: b.hovered ? Theme.hover : "transparent"
        Behavior on color { ColorAnimation { duration: 120 } }
    }
    contentItem: Item {
        Icon {
            anchors.centerIn: parent
            name: b.iconName
            size: Math.round(b.size * b.iconScale)
            scale: b.pressed ? 0.88 : 1
            Behavior on scale { NumberAnimation { duration: 120 } }
        }
    }
    ToolTip.visible: tip !== "" && hovered
    ToolTip.delay: 600
    ToolTip.text: tip
}
