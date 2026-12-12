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
        return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : bytes >= 1e6 ? Math.round(bytes / 1e6) + " MB" : Math.round(bytes / 1e3) + " KB"
    }
    // "320 MB of 700 MB" of the file being downloaded ("episode …" in a series), or "" before it starts.
    function sizes(d) {
        return d.size > 0 ? (d.count > 1 ? "episode " : "") + size(d.done) + " of " + size(d.size) : ""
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
            topPadding: 96 + Theme.barShift; bottomPadding: 24
            Text {
                text: "Downloads"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 32; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.6 * Theme.st.headingTracking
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
        // One column (name, where from, bar, one status line); only the buttons on the right.
        delegate: Rectangle {
            id: row
            required property var modelData
            readonly property var d: modelData
            readonly property var t: page.titleOf(d)
            readonly property bool running: d.state === "downloading"
            readonly property bool failed: d.state === "failed"
            readonly property int percent: Math.floor(d.progress * 100)
            width: view.width; height: 112
            radius: Theme.r(12)
            color: Theme.card
            border.width: Theme.st.outline; border.color: Theme.line   // a style's outline (KStyle.outline)

            Poster {
                id: art
                x: 14; anchors.verticalCenter: parent.verticalCenter
                width: 56; height: 84
                radius: Theme.r(8)
                source: row.t && row.t.posterFile ? Library.images + row.t.posterFile : ""
                name: row.d.name
                decodeWidth: 112
            }
            Column {
                x: art.x + art.width + 18
                anchors.verticalCenter: parent.verticalCenter
                width: buttons.x - x - 24
                spacing: 3
                KText { width: parent.width; text: row.d.name; font.pixelSize: 16; font.weight: Font.DemiBold; elide: Text.ElideRight }
                KText {
                    width: parent.width; bottomPadding: 7
                    elide: Text.ElideRight; color: Theme.muted; font.pixelSize: 13
                    text: [!row.t ? "" : row.t.kind === "movie" ? "Film" + (row.t.year ? " · " + row.t.year : "") : "Series",
                           row.d.device ? "From " + row.d.device : "",
                           row.d.count > 1 ? "Episode " + row.d.index + " of " + row.d.count : "",
                           row.d.code].filter(s => s).join(" · ")
                }
                Rectangle {
                    width: parent.width; height: 6; radius: Theme.r(3)
                    color: Theme.alpha(Theme.ink, 0.08)
                    Rectangle {
                        width: parent.width * Math.min(1, row.d.progress); height: parent.height; radius: Theme.r(3)
                        color: row.running ? Theme.accent : row.failed ? Theme.alpha(Theme.danger, 0.5) : Theme.dim
                    }
                }
                Row {
                    width: parent.width; topPadding: 5
                    spacing: 0
                    KText {
                        visible: row.running
                        text: row.percent + "%"; color: Theme.accent; font.pixelSize: 13; font.weight: Font.DemiBold
                    }
                    KText {
                        width: parent.width - (row.running ? x : 0)
                        elide: Text.ElideRight; font.pixelSize: 13
                        color: row.failed ? Theme.danger : Theme.dim
                        text: row.running ? " · " + [page.sizes(row.d), row.d.speed > 0 ? page.size(row.d.speed) + "/s" : "Starting…",
                                                   row.d.eta > 0 ? page.timeLeft(row.d.eta) : ""].filter(s => s).join(" · ")
                            : row.d.state === "paused" ? ["Paused at " + row.percent + "%", page.sizes(row.d)].filter(s => s).join(" · ")
                            : row.d.state === "queued" ? "Waiting · starts after the one before"
                            : "Stopped · " + row.d.error
                    }
                }
            }
            // Only what fits the state: pause or resume or retry, and cancel.
            Row {
                id: buttons
                anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                layoutDirection: Qt.RightToLeft
                spacing: 8
                IconButton { size: 36; iconName: "x"; tip: "Cancel"; onClicked: Share.cancelDownload(row.d.title) }
                IconButton {
                    size: 36
                    accent: row.d.state === "paused" || row.failed
                    iconName: row.d.state === "paused" ? "play" : row.failed ? "rotate-cw" : "pause"
                    tip: row.d.state === "paused" ? "Resume" : row.failed ? "Retry" : "Pause"
                    onClicked: row.d.state === "paused" || row.failed ? Share.resumeDownload(row.d.title)
                                                                      : Share.pauseDownload(row.d.title)
                }
            }
        }
    }
}
