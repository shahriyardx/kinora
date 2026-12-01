import QtQuick
import QtQuick.Dialogs
import app.kinora

// "Add Playlist": an M3U link or file (StreamsView.AddPlaylistSheet). Closes when the playlist was added.
Sheet {
    id: sheet
    width: 480

    function show() {
        Streams.error = ""
        link.text = ""
        open()
        link.forceActiveFocus()
    }
    function go() { if (link.text.trim()) Streams.add(link.text) }

    Connections { target: Streams; function onAdded() { sheet.close() } }
    FileDialog {
        id: file
        title: "Add M3U playlist"
        nameFilters: ["Playlists (*.m3u *.m3u8)"]
        onAccepted: { link.text = selectedFile.toString(); sheet.go() }
    }

    contentItem: Column {
        spacing: 14
        KText { text: "Add M3U playlist"; font.pixelSize: 17; font.weight: Font.Bold }
        Field { id: link; width: parent.width; placeholderText: "https://example.com/playlist.m3u"; onAccepted: sheet.go() }
        KText { width: parent.width; visible: Streams.error !== ""; text: Streams.error; color: Theme.danger; wrapMode: Text.Wrap }
        Item {
            width: parent.width; height: 38
            KButton { text: "Choose File…"; onClicked: file.open() }
            Row {
                anchors.right: parent.right
                spacing: 10
                Spinner { visible: Streams.busy; anchors.verticalCenter: parent.verticalCenter }
                KButton { text: "Cancel"; onClicked: sheet.close() }
                KButton { text: "Add"; accent: true; enabled: link.text.trim() !== "" && !Streams.busy; onClicked: sheet.go() }
            }
        }
    }
}
