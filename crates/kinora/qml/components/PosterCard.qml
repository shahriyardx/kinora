import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// A title in a grid or row: poster with progress and watched check, name and subtitle (LibraryView.PosterCard).
Item {
    id: card
    property var title
    property int posterWidth: 156
    signal clicked()
    signal menu()
    implicitWidth: posterWidth
    implicitHeight: art.height + 52
    // Files on a paired device that is off: shown, not playable.
    opacity: title.offline ? 0.35 : 1
    // KText: the device name comes from the other device (no rich text).
    ToolTip {
        visible: card.title.offline && hover.hovered
        delay: 400
        contentItem: KText { text: card.title.deviceName + " is off" }
        background: Rectangle { color: Theme.side; radius: 8; border.color: Theme.line }
    }
    readonly property bool movie: title.kind === "movie"
    readonly property var resume: title.resume >= 0 ? title.items[title.resume] : null

    function subtitle() {
        const year = title.year ? String(title.year) : ""
        if (!movie) return [title.items.length + (title.items.length === 1 ? " episode" : " episodes"), year].filter(s => s).join(" · ")
        return year
    }

    Item {
        width: card.width; height: card.height
        scale: hover.hovered ? 1.05 : 1
        y: hover.hovered ? -4 : 0
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
        Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }

        Rectangle {   // shadow
            anchors.fill: art
            anchors.topMargin: hover.hovered ? 10 : 5
            radius: 12
            color: Qt.rgba(0, 0, 0, hover.hovered ? 0.45 : 0.25)
        }
        Poster {
            id: art
            width: card.posterWidth; height: Math.round(width * 1.5)
            source: card.title.posterFile ? Library.images + card.title.posterFile : ""
            name: card.title.name
            decodeWidth: 320
        }
        Bar {
            anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 10 }
            visible: card.movie && card.resume !== null && card.resume.fraction > 0
            value: card.resume ? card.resume.fraction : 0
            fill: Theme.text
        }
        // All of its files are on another device: that device's name.
        Rectangle {
            visible: card.title.remote
            anchors { top: art.top; left: art.left; margins: 8 }
            width: Math.min(art.width - 16, device.implicitWidth + 16); height: 24; radius: 12
            color: Qt.rgba(0, 0, 0, 0.55)
            Row {
                id: device
                x: 8; anchors.verticalCenter: parent.verticalCenter
                spacing: 5
                Icon { name: "monitor"; size: 12; anchors.verticalCenter: parent.verticalCenter }
                KText { text: card.title.deviceName; font.pixelSize: 11; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, art.width - 50) }
            }
        }
        // Downloading from another device, or compressing a file of it: how far, or why it stopped.
        Rectangle {
            readonly property var download: JSON.parse(Share.downloads).find(d => d.title === card.title.id
                                           || card.title.items.some(i => d.paths.includes(i.path))) || null
            readonly property var squeeze: JSON.parse(Compress.jobs).find(j => j.state !== "done"
                                           && card.title.items.some(i => i.path === j.path)) || null
            readonly property var job: download || squeeze
            visible: job !== null
            anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 8 }
            height: 26; radius: 13
            color: Qt.rgba(0, 0, 0, 0.7)
            // A thin line along the bottom, clear of the round ends: a fill of the pill itself showed
            // only a sliver of its round end at a few percent, which looked like a blob.
            Rectangle {
                visible: parent.job !== null && (parent.job.state === "downloading" || parent.job.state === "running")
                x: 13; anchors.bottom: parent.bottom; anchors.bottomMargin: 3
                width: parent.width - 26; height: 2; radius: 1
                color: Qt.rgba(1, 1, 1, 0.15)
                Rectangle {
                    width: parent.parent.job ? parent.width * Math.min(1, parent.parent.job.progress) : 0
                    height: parent.height; radius: 1
                    color: Theme.accent
                }
            }
            KText {
                anchors.centerIn: parent
                width: parent.width - 16; elide: Text.ElideRight; horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 11; font.weight: Font.DemiBold
                text: !parent.job ? "" : !parent.download ? (parent.job.state === "queued" ? "Waiting to compress"
                                                              : parent.job.state === "failed" ? "Compress failed"
                                                              : "Compressing " + Math.floor(parent.job.progress * 100) + "%")
                    : parent.job.state === "queued" ? "Waiting to download"
                    : parent.job.state === "failed" ? "Download stopped"
                    : parent.job.state === "paused" ? "Paused at " + Math.floor(parent.job.progress * 100) + "%"
                    : "Downloading " + Math.floor(parent.job.progress * 100) + "%"
            }
            ToolTip.visible: job !== null && job.state === "failed" && tipHover.hovered
            ToolTip.text: job ? job.error : ""
            HoverHandler { id: tipHover }
        }
        Rectangle {
            visible: card.title.allWatched
            anchors { top: art.top; right: art.right; margins: 8 }
            width: 24; height: 24; radius: 12
            color: Qt.rgba(0, 0, 0, 0.55)
            Icon { anchors.centerIn: parent; name: "check"; size: 14 }
        }
        KText {
            id: name
            y: art.height + 9
            width: card.width
            text: card.title.name
            font.pixelSize: 14; font.weight: Font.DemiBold
        }
        KText {
            y: name.y + name.height + 1
            width: card.width
            text: card.subtitle()
            color: Theme.muted
            font.pixelSize: 13
        }
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: card.clicked() }
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: card.menu() }
}
