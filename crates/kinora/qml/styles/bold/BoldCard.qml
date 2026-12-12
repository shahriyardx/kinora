import QtQuick
import app.kinora

// Bold's poster card: a white plate with a black outline and hard shadow, the poster inside with
// its own outline, the name in Archivo Black. Hover lifts it up-left and the shadow grows.
Item {
    id: root
    property var card
    readonly property bool up: !!card && card.hovered
    readonly property int pad: 7

    Rectangle {   // hard shadow
        x: root.up ? 8 : 6; y: root.up ? 8 : 6
        width: parent.width; height: parent.height
        color: Theme.text
    }
    Rectangle {
        id: plate
        x: root.up ? -2 : 0; y: root.up ? -2 : 0
        width: parent.width; height: parent.height
        color: "#ffffff"
        border.width: 3; border.color: Theme.text
        Behavior on x { NumberAnimation { duration: 90 } }
        Behavior on y { NumberAnimation { duration: 90 } }

        Poster {
            id: art
            x: root.pad; y: root.pad
            width: parent.width - 2 * root.pad
            height: Math.round(width * Theme.st.posterAspect)
            radius: 0
            source: root.card && root.card.title.posterFile ? Library.images + root.card.title.posterFile : ""
            name: root.card ? root.card.title.name : ""
            decodeWidth: 320
        }
        Rectangle {   // the poster's own outline
            anchors.fill: art
            color: "transparent"
            border.width: 3; border.color: Theme.text
        }
        // Resume point of a movie.
        Rectangle {
            visible: !!root.card && root.card.movie && root.card.resume !== null && root.card.resume.fraction > 0
            anchors { left: art.left; right: art.right; bottom: art.bottom }
            height: 9
            color: Theme.text
            Rectangle {
                x: 3; y: 3; height: 3
                width: (parent.width - 6) * (root.card && root.card.resume ? Math.min(1, root.card.resume.fraction) : 0)
                color: "#ffd23f"
            }
        }
        // Watched: a green square with a check.
        Rectangle {
            visible: !!root.card && root.card.title.allWatched
            anchors { top: art.top; right: art.right; margins: 6 }
            width: 24; height: 24
            color: "#4ade80"; border.width: 2; border.color: Theme.text
            Icon { anchors.centerIn: parent; name: "check"; size: 14; tint: Theme.text }
        }
        // All of its files are on another device: that device's name.
        Rectangle {
            visible: !!root.card && root.card.title.remote
            anchors { top: art.top; left: art.left; margins: 6 }
            width: Math.min(art.width - 12, dev.implicitWidth + 14); height: 22
            color: Theme.text
            Row {
                id: dev
                x: 7; anchors.verticalCenter: parent.verticalCenter
                spacing: 5
                Icon { name: "monitor"; size: 12; tint: "#ffd23f"; anchors.verticalCenter: parent.verticalCenter }
                KText { text: root.card ? root.card.title.deviceName : ""; color: "#ffd23f"; font.pixelSize: 11; font.weight: Font.Bold
                        anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, art.width - 44) }
            }
        }
        // Downloading from another device: how far, or why it stopped.
        Rectangle {
            readonly property var job: !root.card ? null : JSON.parse(Share.downloads).find(d => d.title === root.card.title.id
                                           || root.card.title.items.some(i => d.paths.includes(i.path))) || null
            visible: job !== null
            anchors { left: art.left; right: art.right; bottom: art.bottom }
            height: 24
            color: Theme.text
            Rectangle {
                visible: parent.job !== null && parent.job.state === "downloading"
                anchors.bottom: parent.bottom; height: 3
                width: parent.job ? parent.width * Math.min(1, parent.job.progress) : 0
                color: "#4ade80"
            }
            KText {
                anchors.centerIn: parent
                width: parent.width - 12; horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 11; font.weight: Font.Bold
                color: "#ffd23f"
                text: !parent.job ? "" : parent.job.state === "queued" ? "Waiting to download"
                    : parent.job.state === "failed" ? "Download stopped"
                    : parent.job.state === "paused" ? "Paused at " + Math.floor(parent.job.progress * 100) + "%"
                    : "Downloading " + Math.floor(parent.job.progress * 100) + "%"
            }
        }
        KText {
            id: name
            x: root.pad + 1; y: art.y + art.height + 8
            width: parent.width - 2 * root.pad - 2
            text: root.card ? root.card.title.name : ""
            font.family: Theme.display; font.pixelSize: 13
        }
        KText {
            x: name.x; y: name.y + name.height + 1
            width: name.width
            text: root.card ? root.card.subtitle() : ""
            color: Theme.muted
            font.pixelSize: 12; font.weight: Font.DemiBold
        }
    }
}
