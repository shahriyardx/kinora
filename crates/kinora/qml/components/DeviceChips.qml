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
            // Theme.st.lineButtons (Swiss): 1 px boxes in the text colour, the picked one filled with it.
            background: Rectangle {
                radius: Theme.r(16)
                // A style's chips: 1 px boxes (Theme.st.lineButtons, Swiss) or outlined boxes
                // (Theme.st.outline, Bold); the picked one filled with the text colour.
                readonly property bool line: Theme.st.lineButtons
                readonly property bool boxed: Theme.st.outline > 0
                border.width: line ? 1 : Theme.st.outline; border.color: Theme.text
                color: line ? (chip.on ? Theme.text : chip.hovered ? Theme.hover : "transparent")
                     : boxed ? (chip.on ? Theme.text : chip.hovered ? Theme.accentInk : Theme.panel)
                     : chip.on ? Theme.alpha(Theme.accent, 0.18) : chip.hovered ? Theme.alpha(Theme.ink, 0.1) : Theme.card
            }
            contentItem: KText { id: label; text: chip.modelData.name; font.pixelSize: 13
                                 color: Theme.st.lineButtons || Theme.st.outline > 0 ? (chip.on ? Theme.bg : Theme.text) : chip.on ? Theme.accent : Theme.text
                                 font.weight: Font.DemiBold; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
            onClicked: chips.shell.device = modelData.id
        }
    }
}
