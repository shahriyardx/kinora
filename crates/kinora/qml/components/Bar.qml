import QtQuick
import app.kinora

// A thin progress bar.
Rectangle {
    property real value: 0
    property color fill: Theme.accent
    implicitHeight: 4
    radius: Theme.r(height / 2)
    color: Theme.alpha(Theme.ink, 0.18)
    Rectangle { width: parent.width * Math.max(0, Math.min(1, parent.value)); height: parent.height; radius: parent.radius; color: parent.fill }
}
