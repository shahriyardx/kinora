import QtQuick
import app.kinora

// Cinema's poster card: a square-cornered poster with the name written on it over a dark
// gradient, progress as a thin accent line along the bottom, a fine accent frame on hover.
Item {
    id: c
    property var card: null
    readonly property var t: card ? card.title : null

    Poster {
        id: art
        width: c.width; height: c.card ? Math.round(c.card.posterWidth * Theme.st.posterAspect) : 0
        radius: 0
        source: c.t && c.t.posterFile ? Library.images + c.t.posterFile : ""
        // The name is written below; the placeholder's own label would say it twice.
        name: ""
        decodeWidth: 360
        // Placeholder colour from the name, as Poster does, when there is no picture.
        Rectangle {
            anchors.fill: parent
            visible: !art.ready && !!c.t
            readonly property real hue: {
                let h = 0
                const n = c.t ? c.t.name : ""
                for (let i = 0; i < n.length; i++) h = (h * 31 + n.charCodeAt(i)) % 360
                return h / 360
            }
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.hsla(parent.hue, 0.4, 0.3, 1) }
                GradientStop { position: 1; color: Qt.hsla((parent.hue + 0.06) % 1, 0.45, 0.09, 1) }
            }
        }
    }

    // Name and year over the bottom of the poster.
    Rectangle {
        anchors { left: art.left; right: art.right; bottom: art.bottom }
        height: Math.min(art.height, caption.height + 46)
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.6) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.88) }
        }
    }
    Column {
        id: caption
        anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 10; bottomMargin: 11 }
        spacing: 2
        Text {
            width: parent.width
            text: c.t ? c.t.name : ""
            color: Theme.imageInk
            font.family: Theme.display; font.pixelSize: c.width < 140 ? 13 : 15; font.weight: Font.Medium
            wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
            lineHeight: 0.95
            textFormat: Text.PlainText
        }
        KText {
            width: parent.width
            visible: text !== ""
            text: c.card ? c.card.subtitle() : ""
            color: "#bdb2a4"
            font.pixelSize: 11; font.letterSpacing: 0.3
        }
    }

    // Progress of the film being watched.
    Rectangle {
        visible: !!c.card && c.card.movie && c.card.resume !== null && c.card.resume.fraction > 0
        anchors { left: art.left; right: art.right; bottom: art.bottom }
        height: 3
        color: Qt.rgba(1, 1, 1, 0.18)
        Rectangle { height: parent.height; width: parent.width * (c.card && c.card.resume ? c.card.resume.fraction : 0); color: Theme.accent }
    }

    // All of its files are on another device: that device's name.
    Rectangle {
        visible: !!c.t && c.t.remote
        anchors { top: art.top; left: art.left; margins: 6 }
        width: Math.min(art.width - 12, device.implicitWidth + 12); height: 20
        color: Qt.rgba(0, 0, 0, 0.7)
        Row {
            id: device
            x: 6; anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Icon { name: "monitor"; size: 11; tint: Theme.imageInk; anchors.verticalCenter: parent.verticalCenter }
            KText { text: c.t ? c.t.deviceName : ""; color: Theme.imageInk; font.pixelSize: 10; font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, art.width - 40) }
        }
    }

    // Downloading from another device: how far, or why it stopped.
    Rectangle {
        readonly property var job: c.t ? JSON.parse(Share.downloads).find(d => d.title === c.t.id
                                       || c.t.items.some(i => d.paths.includes(i.path))) || null : null
        visible: job !== null
        anchors { top: art.top; left: art.left; right: art.right }
        height: 24
        color: Qt.rgba(0, 0, 0, 0.75)
        Rectangle {
            visible: parent.job !== null && parent.job.state === "downloading"
            anchors.bottom: parent.bottom
            width: parent.job ? parent.width * Math.min(1, parent.job.progress) : 0; height: 2
            color: Theme.accent
        }
        KText {
            anchors.centerIn: parent
            width: parent.width - 12; horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 10; font.weight: Font.DemiBold; font.letterSpacing: 0.4
            color: Theme.imageInk
            text: !parent.job ? "" : parent.job.state === "queued" ? "Waiting to download"
                : parent.job.state === "failed" ? "Download stopped"
                : parent.job.state === "paused" ? "Paused at " + Math.floor(parent.job.progress * 100) + "%"
                : "Downloading " + Math.floor(parent.job.progress * 100) + "%"
        }
    }

    // Watched: a small check in the corner.
    Rectangle {
        visible: !!c.t && c.t.allWatched
        anchors { top: art.top; right: art.right; margins: 6 }
        width: 20; height: 20
        color: Qt.rgba(0, 0, 0, 0.7)
        Icon { anchors.centerIn: parent; name: "check"; size: 12; tint: Theme.accent }
    }

    // Hover: the picture brightens a touch and an accent frame comes in.
    Rectangle {
        anchors.fill: art
        color: Qt.rgba(1, 1, 1, c.card && c.card.hovered ? 0.06 : 0)
        border.width: 1
        border.color: c.card && c.card.hovered ? Theme.accent : Qt.rgba(1, 1, 1, 0.06)
        Behavior on border.color { ColorAnimation { duration: 140 } }
    }
}
