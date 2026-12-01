import QtQuick
import QtQuick.Window
import app.kinora
import app.kinora.video

Window {
    width: 1280; height: 760; visible: true
    title: "Kinora"
    color: "#0b141b"

    MpvItem {
        anchors.fill: parent
        handle: Player.handle
        onReadyChanged: if (ready) Player.videoReady()
    }
    Text {
        anchors { left: parent.left; bottom: parent.bottom; margins: 24 }
        color: "white"; font.pixelSize: 18
        text: Player.title + "  " + Player.position.toFixed(1) + " / " + Player.duration.toFixed(1)
    }
    MouseArea { anchors.fill: parent; onClicked: Player.togglePause() }
    Component.onCompleted: {
        for (const a of Qt.application.arguments.slice(1))
            if (!a.startsWith("-")) Player.open(a)
    }
}
