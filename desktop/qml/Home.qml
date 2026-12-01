import QtQuick
import app.kinora

// Placeholder home until the library arrives (step 2): logo, Open file, drop target.
Rectangle {
    id: home
    property bool dropping: false
    signal openRequested()
    color: Theme.bg

    DragHandler { target: null; onActiveChanged: if (active) Window.window.startSystemMove() }
    TapHandler { onDoubleTapped: Window.window.visibility === Window.Maximized ? Window.window.showNormal() : Window.window.showMaximized() }

    Row {
        anchors { top: parent.top; right: parent.right; margins: 14 }
        WindowButtons {}
    }

    Column {
        anchors.centerIn: parent
        spacing: 18
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 84; height: 84; radius: 26
            color: Theme.accent
            Text {
                anchors.centerIn: parent
                text: "K"
                color: Theme.bg
                font.family: Theme.display; font.pixelSize: 52; font.weight: Font.ExtraBold
                textFormat: Text.PlainText
            }
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Kinora"
            color: Theme.text
            font.family: Theme.display; font.pixelSize: 56; font.weight: Font.ExtraBold
            textFormat: Text.PlainText
        }
        KText {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Drop a video, a song or a link here, or open a file."
            color: Theme.muted
            font.pixelSize: 16
        }
        Item { width: 1; height: 6 }
        KButton {
            anchors.horizontalCenter: parent.horizontalCenter
            accent: true
            iconName: "folder-open"
            text: "Open file"
            implicitHeight: 44
            onClicked: home.openRequested()
        }
    }

    // Playback error from the last attempt.
    Rectangle {
        id: banner
        visible: Player.failure !== ""
        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: 36 }
        width: Math.min(parent.width - 64, err.implicitWidth + 100); height: 48
        radius: 24
        color: Qt.rgba(1, 0.42, 0.42, 0.16)
        border.color: Qt.rgba(1, 0.42, 0.42, 0.4)
        Icon { name: "triangle-alert"; size: 18; x: 16; anchors.verticalCenter: parent.verticalCenter }
        KText {
            id: err
            x: 44; width: banner.width - 90
            anchors.verticalCenter: parent.verticalCenter
            text: Player.failure
        }
        IconButton { iconName: "x"; size: 28; x: banner.width - 38; anchors.verticalCenter: parent.verticalCenter; onClicked: Player.failure = "" }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 12
        visible: home.dropping
        color: Qt.rgba(0.5, 0.83, 0.92, 0.08)
        border.color: Theme.accent; border.width: 2
        radius: 20
    }
}
