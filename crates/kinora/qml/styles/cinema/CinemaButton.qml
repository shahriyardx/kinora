import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Cinema's banner button: square, light filled (`filled`) or a thin outline.
AbstractButton {
    id: b
    property bool filled: false
    property string iconName
    implicitHeight: 42
    implicitWidth: row.implicitWidth + 44
    hoverEnabled: true
    focusPolicy: Qt.TabFocus
    background: Rectangle {
        color: b.filled ? (b.hovered ? Theme.accent : Theme.text) : (b.hovered ? Theme.alpha(Theme.text, 0.1) : "transparent")
        border.width: b.filled ? (b.visualFocus ? 2 : 0) : 1
        border.color: b.visualFocus ? Theme.accent : Theme.alpha(Theme.text, b.hovered ? 0.7 : 0.4)
        Behavior on color { ColorAnimation { duration: 140 } }
    }
    contentItem: Item {
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 10
            Icon { visible: b.iconName !== ""; name: b.iconName; size: 14; anchors.verticalCenter: parent.verticalCenter
                   tint: b.filled ? Theme.bg : Theme.text }
            KText {
                anchors.verticalCenter: parent.verticalCenter
                text: b.text
                color: b.filled ? Theme.bg : Theme.text
                font.pixelSize: 13; font.weight: Font.DemiBold; font.letterSpacing: 0.6
            }
        }
    }
    scale: pressed ? 0.97 : 1
    Behavior on scale { NumberAnimation { duration: 100 } }
}
