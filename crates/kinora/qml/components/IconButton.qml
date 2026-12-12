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
    property bool accent: false   // the main action: tinted with the accent
    // A tool on its own (top bar): with a style's outline (Theme.st.outline) a square box with
    // the outline and hard shadow, readable over any picture.
    property bool boxed: false
    readonly property bool box: boxed && Theme.st.outline > 0
    implicitWidth: size; implicitHeight: size
    hoverEnabled: true
    focusPolicy: Qt.TabFocus   // Tab reaches it (with a focus ring); clicks leave the keyboard focus alone
    opacity: enabled ? 1 : 0.35
    background: Rectangle {
        radius: Theme.r(width / 2)
        border.width: b.box ? (b.visualFocus ? Theme.st.outline + 1 : Theme.st.outline) : b.visualFocus ? 2 : b.accent ? 1 : 0
        border.color: b.box ? Theme.text : b.visualFocus || !b.accent ? Theme.accent : Theme.alpha(Theme.accent, 0.45)
        color: b.box ? (b.hovered ? Theme.hover : Theme.card)
             : b.accent ? Theme.alpha(Theme.accent, b.hovered ? 0.28 : 0.18) : b.hovered ? Theme.hover : "transparent"
        Behavior on color { ColorAnimation { duration: 120 } }
        Rectangle {   // hard shadow, behind the box
            z: -1
            visible: b.box && Theme.st.hardShadow > 0
            x: Theme.st.hardShadow; y: Theme.st.hardShadow
            width: parent.width; height: parent.height
            color: Theme.text
        }
    }
    contentItem: Item {
        Icon {
            anchors.centerIn: parent
            name: b.iconName
            tint: b.accent ? Theme.accent : "transparent"
            size: Math.round(b.size * b.iconScale)
            scale: b.pressed ? 0.88 : 1
            Behavior on scale { NumberAnimation { duration: 120 } }
        }
    }
    ToolTip.visible: tip !== "" && hovered
    ToolTip.delay: 600
    ToolTip.text: tip
}
