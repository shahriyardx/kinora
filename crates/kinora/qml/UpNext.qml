import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// The queue: episodes, playlist entries or files that follow the current one.
Rectangle {
    id: panel
    property var queue: []
    signal closeRequested()
    width: 320
    implicitHeight: header.height + list.contentHeight + 16
    radius: 20
    color: Theme.panel
    border.color: Theme.line

    HoverHandler {}
    Item {
        id: header
        width: parent.width; height: 48
        KText {
            anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
            text: "Up Next"
            font.family: Theme.display; font.pixelSize: 18; font.weight: Font.ExtraBold
        }
        IconButton {
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            iconName: "x"; size: 30
            onClicked: panel.closeRequested()
        }
    }
    ListView {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        id: list
        anchors { top: header.bottom; left: parent.left; right: parent.right; bottom: parent.bottom; margins: 8; topMargin: 0 }
        clip: true
        model: panel.queue
        currentIndex: Player.queueIndex
        onVisibleChanged: if (visible) positionViewAtIndex(currentIndex, ListView.Center)
        ScrollIndicator.vertical: ScrollIndicator {}
        delegate: AbstractButton {
            id: row
            required property var modelData
            required property int index
            readonly property bool current: index === Player.queueIndex
            width: ListView.view.width; height: 36
            hoverEnabled: true
            focusPolicy: Qt.NoFocus
            onClicked: Player.jump(index)
            background: Rectangle {
                radius: 10
                color: row.current ? Theme.alpha(Theme.accent, 0.18) : row.hovered ? Theme.hover : "transparent"
            }
            contentItem: Row {
                leftPadding: 10
                spacing: 10
                Icon {
                    name: row.current ? "volume-2" : "play"
                    size: 14
                    opacity: row.current ? 1 : 0.35
                    anchors.verticalCenter: parent.verticalCenter
                }
                KText {
                    width: row.width - 50
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.name
                    font.weight: row.current ? Font.DemiBold : Font.Normal
                }
            }
        }
    }
}
