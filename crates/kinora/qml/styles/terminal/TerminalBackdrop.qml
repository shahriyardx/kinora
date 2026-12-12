import QtQuick
import app.kinora

// Terminal: CRT scanlines (a dark line every 3 px) and a faint green glow from the middle.
Item {
    id: bd
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0; color: "#081409" }
            GradientStop { position: 0.5; color: "#0a1a0d" }
            GradientStop { position: 1; color: "#050c06" }
        }
    }
    Column {
        Repeater {
            model: Math.ceil(bd.height / 3)
            Item {
                width: bd.width; height: 3
                Rectangle { y: 2; width: parent.width; height: 1; color: Qt.rgba(0, 0, 0, 0.28) }
            }
        }
    }
}
