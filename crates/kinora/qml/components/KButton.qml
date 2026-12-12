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
    focusPolicy: Qt.TabFocus   // Tab reaches it (with a focus ring); clicks leave the keyboard focus alone
    opacity: enabled ? 1 : 0.4
    // Theme.st.lineButtons (Swiss): a 1 px box in the text colour, the accent one filled with it.
    readonly property bool line: Theme.st.lineButtons
    background: Rectangle {
        radius: Theme.r(height / 2)
        border.width: b.visualFocus ? 2 : b.line ? 1 : 0
        border.color: b.line ? (b.visualFocus ? Theme.accent : Theme.text) : b.accent ? Theme.text : Theme.accent
        color: b.line ? (b.accent ? (b.hovered ? Theme.accent : Theme.text) : (b.hovered ? Theme.hover : "transparent"))
             : b.accent ? (b.hovered ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
                        : (b.hovered ? Theme.alpha(Theme.ink, 0.2) : Theme.alpha(Theme.ink, 0.12))
    }
    contentItem: Item {
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8
            Icon { name: b.iconName; visible: b.iconName !== ""; size: 16; anchors.verticalCenter: parent.verticalCenter
                   tint: b.accent ? (b.line ? Theme.bg : Theme.onAccent) : "transparent" }
            KText {
                text: b.text
                font.weight: Font.DemiBold
                color: b.accent ? (b.line ? Theme.bg : Theme.onAccent) : Theme.text
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
    scale: pressed ? 0.95 : 1
    Behavior on scale { NumberAnimation { duration: 120 } }
}
