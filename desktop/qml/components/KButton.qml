import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Pill-shaped text button; `accent` fills it with the accent colour.
AbstractButton {
    id: b
    property bool accent: false
    property string iconName
    implicitHeight: 38
    implicitWidth: row.implicitWidth + 32
    hoverEnabled: true
    focusPolicy: Qt.NoFocus
    opacity: enabled ? 1 : 0.4
    background: Rectangle {
        radius: height / 2
        color: b.accent ? (b.hovered ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
                        : (b.hovered ? Qt.rgba(1, 1, 1, 0.2) : Qt.rgba(1, 1, 1, 0.12))
    }
    contentItem: Item {
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8
            Icon { name: b.iconName; visible: b.iconName !== ""; size: 16; anchors.verticalCenter: parent.verticalCenter
                   tint: b.accent ? Theme.bg : "transparent" }
            KText {
                text: b.text
                font.weight: Font.DemiBold
                color: b.accent ? Theme.bg : Theme.text
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
    scale: pressed ? 0.95 : 1
    Behavior on scale { NumberAnimation { duration: 120 } }
}
