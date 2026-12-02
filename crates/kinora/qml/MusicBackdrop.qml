import QtQuick
import app.kinora

// Shown for audio-only files: ambient background with a pulsing note, title, artist and album.
Rectangle {
    property bool compact: false
    gradient: Gradient {
        orientation: Gradient.Vertical
        GradientStop { position: 0; color: Qt.darker(Theme.accent, 2.6) }
        GradientStop { position: 0.55; color: Qt.darker(Theme.accent, 5) }
        GradientStop { position: 1; color: Theme.bg }
    }

    Column {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: compact ? -16 : -60
        width: parent.width - 80
        spacing: 14
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: compact ? 72 : 150; height: width; radius: width / 2
            color: Qt.rgba(1, 1, 1, 0.08)
            border.color: Qt.rgba(1, 1, 1, 0.14)
            Icon {
                id: note
                anchors.centerIn: parent
                name: "music"
                size: parent.width * 0.46
                SequentialAnimation on opacity {
                    running: !Player.paused
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) note.opacity = 1
                    NumberAnimation { to: 0.45; duration: 900; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1; duration: 900; easing.type: Easing.InOutSine }
                }
            }
        }
        Text {
            width: parent.width
            visible: !compact
            horizontalAlignment: Text.AlignHCenter
            text: Player.tagTitle || Player.name
            textFormat: Text.PlainText
            wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.display; font.pixelSize: 34; font.weight: Font.ExtraBold
        }
        KText {
            width: parent.width
            visible: !compact && text !== ""
            horizontalAlignment: Text.AlignHCenter
            text: Player.tagArtist
            color: Theme.text; opacity: 0.85
            font.pixelSize: 19
        }
        KText {
            width: parent.width
            visible: !compact && text !== ""
            horizontalAlignment: Text.AlignHCenter
            text: Player.tagAlbum
            color: Theme.muted
        }
    }
}
