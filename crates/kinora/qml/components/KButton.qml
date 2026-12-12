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
    // A style's button look: Theme.st.lineButtons (Swiss: 1 px boxes, the accent one filled with the
    // text colour), or outline, hardShadow and buttonAccent (Bold).
    readonly property bool line: Theme.st.lineButtons
    readonly property bool ownFill: accent && Theme.st.buttonAccent.a > 0
    readonly property color ink: line ? (accent ? Theme.bg : Theme.text) : ownFill ? Theme.text : accent ? Theme.accentInk : Theme.text
    background: Rectangle {
        radius: Theme.r(height / 2)
        border.width: b.line ? (b.visualFocus ? 2 : 1) : b.visualFocus ? Math.max(2, Theme.st.outline + 1) : Theme.st.outline
        border.color: b.line ? (b.visualFocus ? Theme.accent : Theme.text) : b.accent || Theme.st.outline > 0 ? Theme.text : Theme.accent
        color: b.line ? (b.accent ? (b.hovered ? Theme.accent : Theme.text) : (b.hovered ? Theme.hover : "transparent"))
             : b.ownFill ? (b.hovered ? Qt.lighter(Theme.st.buttonAccent, 1.1) : Theme.st.buttonAccent)
             : b.accent ? (b.hovered ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
             : Theme.st.outline > 0 ? (b.hovered ? Theme.accentInk : Theme.panel)
             : (b.hovered ? Theme.alpha(Theme.ink, 0.2) : Theme.alpha(Theme.ink, 0.12))
        Rectangle {   // hard shadow, behind the button
            z: -1
            visible: Theme.st.hardShadow > 0
            x: Theme.st.hardShadow; y: Theme.st.hardShadow
            width: parent.width; height: parent.height; radius: parent.radius
            color: Theme.text
        }
    }
    contentItem: Item {
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8
            Icon { name: b.iconName; visible: b.iconName !== ""; size: 16; anchors.verticalCenter: parent.verticalCenter
                   tint: b.accent ? b.ink : "transparent" }
            KText {
                text: b.text
                font.weight: Font.DemiBold
                color: b.ink
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
    scale: pressed ? 0.95 : 1
    Behavior on scale { NumberAnimation { duration: 120 } }
}
