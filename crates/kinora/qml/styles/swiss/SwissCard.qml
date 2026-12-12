import QtQuick
import QtQuick.Effects
import app.kinora

// Swiss poster card: a square-cut poster in black and white that turns to colour on hover, a red
// progress line, black labels, then the title in bold and the year in grey.
Item {
    id: c
    property var card
    readonly property bool hot: !!card && card.hovered
    readonly property var job: !card ? null : JSON.parse(Share.downloads).find(d => d.title === card.title.id
                                     || card.title.items.some(i => d.paths.includes(i.path))) || null

    Poster {
        id: art
        width: c.card ? c.card.posterWidth : 0; height: Math.round(width * Theme.st.posterAspect)
        source: c.card && c.card.title.posterFile ? Library.images + c.card.title.posterFile : ""
        name: c.card ? c.card.title.name : ""
        decodeWidth: 320
        layer.enabled: true
        layer.effect: MultiEffect { saturation: c.hot ? 0 : -1; contrast: c.hot ? 0 : 0.1 }
    }
    Bar {
        anchors { left: art.left; right: art.right; bottom: art.bottom }
        implicitHeight: 4
        visible: !!c.card && c.card.movie && c.card.resume !== null && c.card.resume.fraction > 0
        value: c.card && c.card.resume ? c.card.resume.fraction : 0
        color: Theme.alpha("#000000", 0.5)
    }
    // Watched: a black square with a white check in the corner.
    Rectangle {
        visible: !!c.card && c.card.title.allWatched
        anchors { top: art.top; right: art.right }
        width: 24; height: 24; color: "#000000"
        Icon { anchors.centerIn: parent; name: "check"; size: 14; tint: "#ffffff" }
    }
    // All of its files are on another device: that device's name, black on white.
    Rectangle {
        visible: !!c.card && c.card.title.remote
        anchors { top: art.top; left: art.left }
        width: Math.min(art.width - 28, dev.implicitWidth + 12); height: 20; color: "#000000"
        KText { id: dev; x: 6; width: parent.width - 12; anchors.verticalCenter: parent.verticalCenter
                text: c.card ? c.card.title.deviceName : ""; color: "#ffffff"; font.pixelSize: 11; font.weight: Font.Bold }
    }
    // Downloading from another device: a black strip with how far, or why it stopped.
    Rectangle {
        visible: c.job !== null
        anchors { left: art.left; right: art.right; bottom: art.bottom }
        height: 24; color: "#000000"
        Rectangle {
            visible: !!c.job && c.job.state === "downloading"
            anchors.bottom: parent.bottom
            width: c.job ? parent.width * Math.min(1, c.job.progress) : 0; height: 3
            color: Theme.accent
        }
        KText {
            x: 8; width: parent.width - 16; anchors.verticalCenter: parent.verticalCenter
            font.pixelSize: 11; font.weight: Font.Bold; color: "#ffffff"
            text: !c.job ? "" : c.job.state === "queued" ? "Waiting to download"
                : c.job.state === "failed" ? "Download stopped"
                : c.job.state === "paused" ? "Paused at " + Math.floor(c.job.progress * 100) + "%"
                : "Downloading " + Math.floor(c.job.progress * 100) + "%"
        }
    }
    KText {
        id: name
        y: art.height + 12
        width: art.width
        text: c.card ? c.card.title.name : ""
        font.pixelSize: 14; font.weight: Font.Bold
    }
    KText {
        y: name.y + name.height + 1
        width: art.width
        text: c.card ? c.card.subtitle() : ""
        color: Theme.muted
        font.pixelSize: 12
    }
}
