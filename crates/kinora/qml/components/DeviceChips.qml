import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// "All", "This device" and one chip per paired device: shows only titles with files there.
Flow {
    id: chips
    property var shell
    visible: shell.sharePeers.length > 0
    spacing: 8
    Repeater {
        model: [{ id: "", name: "All" }, { id: "local", name: "This device" }].concat(chips.shell.sharePeers.map(p => ({ id: p.id, name: p.name })))
        AbstractButton {
            id: chip
            required property var modelData
            readonly property bool on: chips.shell.device === modelData.id
            implicitHeight: 32; implicitWidth: label.implicitWidth + 28
            hoverEnabled: true
            background: Rectangle {
                radius: Theme.r(16)
                color: chip.on ? Theme.alpha(Theme.accent, 0.18) : chip.hovered ? Theme.alpha(Theme.ink, 0.1) : Theme.card
            }
            contentItem: KText { id: label; text: chip.modelData.name; color: chip.on ? Theme.accent : Theme.text; font.pixelSize: 13
                                 font.weight: Font.DemiBold; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
            onClicked: chips.shell.device = modelData.id
        }
    }
}
