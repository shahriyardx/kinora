import QtQuick
import app.kinora

// Thin white scrubber. The whole strip is draggable; the knob shows on hover.
// With `preview` it shows the time under the pointer and the scrub-preview picture.
Item {
    id: bar
    property real value: 0
    property real from: 0
    property real to: 1
    property var marks: []
    property bool preview: false
    property color fill: Theme.text
    property string thumb: ""          // image source for the preview picture
    readonly property bool active: mouse.containsMouse || mouse.pressed
    readonly property real hoverValue: at(mouse.mouseX)
    signal moved(real value)            // while dragging
    signal committed(real value)        // on release
    signal hoveredAt(real value)

    implicitHeight: 28
    function at(x) { return from + (to - from) * Math.min(Math.max(x / Math.max(width, 1), 0), 1) }
    readonly property real frac: to > from ? Math.min(Math.max((value - from) / (to - from), 0), 1) : 0
    readonly property real h: active ? 8 : 5

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width; height: bar.h; radius: height / 2
        color: Qt.rgba(1, 1, 1, 0.28)
        Behavior on height { NumberAnimation { duration: 120 } }
        Rectangle { width: parent.width * bar.frac; height: parent.height; radius: parent.radius; color: bar.fill }
        Repeater {
            model: bar.marks
            Rectangle {
                x: track.width * (modelData - bar.from) / Math.max(bar.to - bar.from, 1) - 1
                width: 2; height: track.height
                color: Theme.bg
            }
        }
    }
    Rectangle {
        width: 15; height: 15; radius: 7.5
        color: Theme.text
        x: bar.width * bar.frac - 7.5
        anchors.verticalCenter: parent.verticalCenter
        opacity: bar.active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.topMargin: -6; anchors.bottomMargin: -6
        hoverEnabled: true
        preventStealing: true
        onPressed: e => bar.moved(bar.at(e.x))
        onPositionChanged: e => {
            if (pressed) bar.moved(bar.at(e.x))
            else bar.hoveredAt(bar.at(e.x))
        }
        onReleased: e => bar.committed(bar.at(e.x))
    }
    // Hover bubble: picture and time.
    Rectangle {
        visible: bar.preview && bar.active
        width: col.width + 12; height: col.height + 12
        radius: 12
        color: Theme.panel
        border.color: Theme.line
        x: Math.min(Math.max(mouse.mouseX - width / 2, -20), bar.width - width + 20)
        y: -height - 10
        Column {
            id: col
            x: 6; y: 6
            spacing: 4
            Image {
                id: pic
                visible: bar.thumb !== "" && status === Image.Ready
                source: bar.thumb
                cache: false
                width: 160; height: visible ? 160 * implicitHeight / Math.max(implicitWidth, 1) : 0
                fillMode: Image.PreserveAspectFit
            }
            KText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Theme.time(bar.hoverValue)
                font.pixelSize: Theme.small; font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
        }
    }
}
