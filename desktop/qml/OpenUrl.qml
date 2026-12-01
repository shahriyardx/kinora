import QtQuick
import app.kinora

// Ctrl+U: paste any video link, stream, playlist or magnet link (StreamsView.OpenURLSheet).
Sheet {
    id: sheet
    width: 480

    function show() {
        clip.text = ""
        clip.paste()
        link.text = clip.text.startsWith("http") || clip.text.startsWith("magnet:") ? clip.text : ""
        open()
        link.forceActiveFocus()
        link.selectAll()
    }
    function go() {
        if (!link.text.trim()) return
        Library.openLink(link.text)
        close()
    }

    TextInput { id: clip; visible: false }   // reads the clipboard

    contentItem: Column {
        spacing: 14
        KText { text: "Open URL"; font.pixelSize: 17; font.weight: Font.Bold }
        Field { id: link; width: parent.width; placeholderText: "Paste a video or magnet link"; onAccepted: sheet.go() }
        KText {
            width: parent.width
            text: "Direct links, HLS streams, M3U playlists, magnet links, .torrent files, and sites like YouTube (needs yt-dlp installed)."
            color: Theme.muted; font.pixelSize: 12
            wrapMode: Text.Wrap
        }
        Row {
            anchors.right: parent.right
            spacing: 10
            KButton { text: "Cancel"; onClicked: sheet.close() }
            KButton { text: "Play"; accent: true; enabled: link.text.trim() !== ""; onClicked: sheet.go() }
        }
    }
}
