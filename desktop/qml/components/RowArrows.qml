import QtQuick
import app.kinora

// Left/right page buttons for a horizontal list: a desktop mouse does not drag lists, and a
// plain wheel scrolls the page. Shown while the pointer is over the row and there is more that way.
// Declare it inside the ListView; it moves itself out of the scrolling content.
Item {
    id: r
    required property ListView view
    anchors.fill: parent
    Component.onCompleted: parent = view

    HoverHandler { id: hover }

    function page(dir) {
        const v = view
        const min = v.originX - v.leftMargin
        const max = Math.max(min, v.originX + v.contentWidth + v.rightMargin - v.width)
        anim.to = Math.max(min, Math.min(max, v.contentX + dir * Math.max(200, v.width - 160)))
        anim.restart()
    }
    NumberAnimation { id: anim; target: r.view; property: "contentX"; duration: 420; easing.type: Easing.OutCubic }

    Repeater {
        model: [-1, 1]
        IconButton {
            required property int modelData
            // The cards sit 14 px down in the row (see the views); centre on the poster, not the title.
            y: Math.round((r.height - 62) / 2 - size / 2 + 7)
            x: modelData < 0 ? 22 : r.width - width - 30
            size: 44
            iconName: modelData < 0 ? "chevron-left" : "chevron-right"
            tip: modelData < 0 ? "Back" : "More"
            opacity: hover.hovered && (modelData < 0 ? !r.view.atXBeginning : !r.view.atXEnd) ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 160 } }
            background: Rectangle {
                radius: width / 2
                color: parent.hovered ? Qt.rgba(0.06, 0.1, 0.13, 0.95) : Qt.rgba(0.06, 0.1, 0.13, 0.75)
                border.color: Theme.line
            }
            onClicked: r.page(modelData)
        }
    }
}
