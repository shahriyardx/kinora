import QtQuick
import QtQuick.Controls.Basic
import app.kinora

MenuItem {
    id: c
    implicitHeight: 32
    implicitWidth: label.implicitWidth + 64
    leftPadding: 10; rightPadding: 10
    indicator: Item {}
    arrow: Icon {
        name: "chevron-right"; size: 14
        visible: !!c.subMenu
        x: c.width - width - 10
        y: (c.height - height) / 2
        opacity: 0.7
    }
    contentItem: Item {
        Icon {
            id: check
            name: "check"; size: 14
            visible: c.checked
            anchors.verticalCenter: parent.verticalCenter
        }
        KText {
            id: label
            x: 22
            width: parent.width - x - 18
            anchors.verticalCenter: parent.verticalCenter
            text: c.text
            opacity: c.enabled ? 1 : 0.4
        }
    }
    background: Rectangle {
        radius: Theme.r(8)
        // Light styles: a tint of the accent; a grey hover is too faint on a white menu.
        color: c.highlighted && c.enabled ? (Theme.light ? Theme.alpha(Theme.accent, 0.16) : Theme.hover) : "transparent"
    }
}
