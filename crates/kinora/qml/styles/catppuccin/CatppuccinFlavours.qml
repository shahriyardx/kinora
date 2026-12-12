import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// The four Catppuccin flavours as a segmented control (setting `flavour`). `boxed`: as a section of
// Settings → General (title, box, a line about it); else small, for the bottom of the sidebar.
Column {
    id: fl
    property bool boxed: false
    readonly property var cat: Theme.sCatppuccin
    readonly property var c: cat.cp
    spacing: 8

    KText {
        leftPadding: 4
        text: "Flavour"
        color: fl.boxed ? Theme.dim : fl.c.overlay0
        font.pixelSize: 11; font.weight: Font.DemiBold; font.letterSpacing: 0.9; font.capitalization: Font.AllUppercase
    }
    Rectangle {
        width: parent.width
        height: fl.boxed ? 62 : seg.height
        radius: Theme.r(12)
        color: fl.boxed ? Theme.card : "transparent"
        KText {
            visible: fl.boxed
            x: 16; anchors.verticalCenter: parent.verticalCenter
            width: parent.width - seg.width - 48
            text: "Latte is light, the others are dark"
        }
        // The segments.
        Rectangle {
            id: seg
            anchors { right: parent.right; rightMargin: fl.boxed ? 16 : 0; verticalCenter: parent.verticalCenter }
            width: fl.boxed ? row.implicitWidth + 6 : parent.width
            height: fl.boxed ? 34 : 28
            radius: Theme.r(10)
            color: fl.c.crust
            Row {
                id: row
                x: 3; y: 3
                width: parent.width - 6; height: parent.height - 6
                spacing: fl.boxed ? 2 : 0
                Repeater {
                    model: fl.cat.flavourOrder
                    AbstractButton {
                        id: b
                        required property string modelData
                        readonly property bool on: fl.cat.flavour === modelData
                        height: row.height
                        // Sidebar: the width split by name length, so Macchiato fits.
                        width: fl.boxed ? label.implicitWidth + 26
                             : row.width * (fl.cat.flavours[modelData].name.length + 2) / 33
                        hoverEnabled: true
                        focusPolicy: Qt.TabFocus
                        Accessible.name: fl.cat.flavours[modelData].name + " flavour"
                        Keys.onReturnPressed: clicked()
                        onClicked: Config.set("flavour", modelData)
                        background: Rectangle {
                            radius: Theme.r(8)
                            color: b.on ? fl.c.mauve : b.hovered ? fl.c.surface0 : "transparent"
                            border.width: b.visualFocus ? 1 : 0
                            border.color: fl.c.lavender
                        }
                        contentItem: KText {
                            id: label
                            text: fl.cat.flavours[b.modelData].name
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideNone
                            color: b.on ? fl.c.crust : fl.c.subtext0
                            font.pixelSize: fl.boxed ? 13 : 11
                            font.weight: b.on ? Font.Bold : Font.Medium
                        }
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                    }
                }
            }
        }
    }
}
