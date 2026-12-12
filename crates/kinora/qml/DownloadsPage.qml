import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Downloads from paired devices (Share.downloads): what downloads, waits, is paused or stopped.
// Finished ones leave the list; they are in the library.
Item {
    id: page
    property var shell
    readonly property var list: shell.downloads

    // The library title a download belongs to (its poster, kind and year).
    function titleOf(d) { return page.shell.allTitles.find(t => t.id === d.title || t.items.some(i => d.paths.includes(i.path))) || null }
    function size(bytes) {
        return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB/s" : bytes >= 1e6 ? (bytes / 1e6).toFixed(1) + " MB/s" : Math.round(bytes / 1e3) + " KB/s"
    }
    function timeLeft(s) {  // not "left": that is an Item anchor line
        return s < 60 ? "under a minute left" : s < 3600 ? Math.round(s / 60) + " min left"
             : Math.floor(s / 3600) + " h " + Math.round(s % 3600 / 60) + " min left"
    }

    Column {
        visible: page.list.length === 0
        anchors.centerIn: parent
        width: 440
        spacing: 14
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "circle-arrow-down"; size: 54; opacity: 0.5 }
        KText { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing is downloading"; font.pixelSize: 22; font.weight: Font.DemiBold }
        KText {
            width: parent.width
            text: "Right-click a film or series from another computer and choose Download to watch it when that computer is off."
            color: Theme.muted; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
        }
    }

    readonly property Flickable scroller: view  // what scrolls under the top bar
    ListView {
        id: view
        visible: page.list.length > 0
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        anchors { fill: parent; leftMargin: 40; rightMargin: 40 }
        clip: true
        spacing: 12
        model: page.list
        ScrollBar.vertical: ScrollBar {}
        header: Column {
            topPadding: 96; bottomPadding: 24
            Text {
                text: "Downloads"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 32; font.weight: Font.ExtraBold; font.letterSpacing: -0.6
                textFormat: Text.PlainText
            }
        }
        footer: Row {
            topPadding: 18; bottomPadding: 40
            spacing: 8
            Icon { name: "folder"; size: 14; tint: Theme.dim; anchors.verticalCenter: parent.verticalCenter }
            KText {
                anchors.verticalCenter: parent.verticalCenter
                text: "Films go to " + Share.downloadFolder(false) + ", series to " + Share.downloadFolder(true) + " ·"
                color: Theme.dim; font.pixelSize: 12
            }
            KText {
                anchors.verticalCenter: parent.verticalCenter
                text: "Change in Settings"; color: Theme.accent; font.pixelSize: 12
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: { page.shell.tab = "Library"; page.shell.settings = true } }
            }
        }
        delegate: Rectangle {
            id: row
            required property var modelData
            readonly property var d: modelData
            readonly property var t: page.titleOf(d)
            readonly property bool running: d.state === "downloading"
            width: view.width; height: 124
            radius: 12
            color: Theme.card

            Poster {
                id: art
                x: 14; anchors.verticalCenter: parent.verticalCenter
                width: 64; height: 96
                radius: 8
                source: row.t && row.t.posterFile ? Library.images + row.t.posterFile : ""
                name: row.d.name
                decodeWidth: 128
            }
            Column {
                x: art.x + art.width + 18
                anchors.verticalCenter: parent.verticalCenter
                width: stats.x - x - 20
                spacing: 3
                KText { width: parent.width; text: row.d.name; font.pixelSize: 16; font.weight: Font.DemiBold; elide: Text.ElideRight }
                KText {
                    text: !row.t ? "" : row.t.kind === "movie" ? "Film" + (row.t.year ? " · " + row.t.year : "") : "Series"
                    color: Theme.dim; font.pixelSize: 12
                }
                KText {
                    width: parent.width; topPadding: 5; bottomPadding: 7
                    elide: Text.ElideRight; color: Theme.muted; font.pixelSize: 13
                    text: [row.d.device ? "From " + row.d.device : "",
                           row.d.count > 1 ? "Episode " + row.d.index + " of " + row.d.count : "",
                           row.d.code].filter(s => s).join(" · ")
                }
                Rectangle {
                    width: parent.width; height: 6; radius: 3
                    color: Qt.rgba(1, 1, 1, 0.08)
                    Rectangle {
                        width: parent.width * Math.min(1, row.d.progress); height: parent.height; radius: 3
                        color: row.running ? Theme.accent : Theme.dim
                    }
                }
                KText {
                    visible: row.d.state === "failed"
                    width: parent.width; topPadding: 5
                    text: row.d.error; color: "#ff8a8a"; font.pixelSize: 12; elide: Text.ElideRight
                }
            }
            // How far it is: the percent while it downloads, else its state.
            Column {
                id: stats
                x: buttons.x - width - 16
                anchors.verticalCenter: parent.verticalCenter
                width: 150
                spacing: 3
                Text {
                    visible: row.running
                    anchors.right: parent.right
                    text: Math.floor(row.d.progress * 100) + "%"
                    color: Theme.accent
                    font.family: Theme.display; font.pixelSize: 26; font.weight: Font.ExtraBold; font.letterSpacing: -0.5
                }
                Rectangle {
                    visible: !row.running
                    anchors.right: parent.right
                    width: pill.implicitWidth + 18; height: 22; radius: 11
                    color: row.d.state === "failed" ? Qt.rgba(1, 0.42, 0.42, 0.08) : Qt.rgba(1, 1, 1, 0.06)
                    border.color: row.d.state === "failed" ? Qt.rgba(1, 0.42, 0.42, 0.35) : Theme.line
                    KText {
                        id: pill
                        anchors.centerIn: parent
                        font.pixelSize: 12
                        color: row.d.state === "failed" ? "#ff8a8a" : Theme.muted
                        text: row.d.state === "queued" ? "Waiting" : row.d.state === "paused" ? "Paused" : "Stopped"
                    }
                }
                KText {
                    anchors.right: parent.right
                    color: Theme.dim; font.pixelSize: 12
                    text: row.running ? (row.d.speed > 0 ? page.size(row.d.speed) : "Starting…")
                        : row.d.state === "queued" ? "starts after the one before" : "at " + Math.floor(row.d.progress * 100) + "%"
                }
                KText {
                    visible: row.running && row.d.eta > 0
                    anchors.right: parent.right
                    color: Theme.dim; font.pixelSize: 12
                    text: page.timeLeft(row.d.eta) + (row.d.count > 1 ? " (this episode)" : "")
                }
            }
            Rectangle {
                x: buttons.x - 1; y: 14; width: 1; height: parent.height - 28
                color: Qt.rgba(1, 1, 1, 0.07)
            }
            // Only what fits the state: pause or resume or retry, and cancel.
            Row {
                id: buttons
                anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                width: 96
                layoutDirection: Qt.RightToLeft
                spacing: 8
                IconButton { size: 36; iconName: "x"; tip: "Cancel"; onClicked: Share.cancelDownload(row.d.title) }
                IconButton {
                    size: 36
                    accent: row.d.state === "paused" || row.d.state === "failed"
                    iconName: row.d.state === "paused" ? "play" : row.d.state === "failed" ? "rotate-cw" : "pause"
                    tip: row.d.state === "paused" ? "Resume" : row.d.state === "failed" ? "Retry" : "Pause"
                    onClicked: row.d.state === "paused" || row.d.state === "failed" ? Share.resumeDownload(row.d.title)
                                                                                    : Share.pauseDownload(row.d.title)
                }
            }
        }
    }
}
