import QtQuick
import app.kinora

// Terminal: the inside of a poster card. A square poster in a thin green frame, tags in inverted
// text ("@device", "[x]" watched, download state), a solid progress line, and a monospace caption
// that inverts on hover.
Item {
    id: c
    property var card: null
    readonly property var t: card ? card.title : ({ name: "", items: [] })
    readonly property bool hov: !!card && card.hovered
    readonly property var job: t.id ? JSON.parse(Share.downloads).find(d => d.title === t.id || t.items.some(i => d.paths.includes(i.path))) || null : null

    component Tag: Rectangle {
        property alias text: label.text
        width: Math.min(label.implicitWidth + 8, art.width - 8); height: 18
        color: Theme.text
        KText { id: label; x: 4; width: parent.width - 8; anchors.verticalCenter: parent.verticalCenter
                color: Theme.bg; font.pixelSize: 11; font.weight: Font.Bold }
    }

    Poster {
        id: art
        width: c.card ? c.card.posterWidth : 0; height: Math.round(width * Theme.st.posterAspect)
        radius: 0
        source: c.t.posterFile ? Library.images + c.t.posterFile : ""
        name: c.t.name
        decodeWidth: 320
    }
    Rectangle {   // green wash on hover, like a selected line
        anchors.fill: art
        color: Theme.alpha(Theme.text, c.hov ? 0.12 : 0)
        border.color: c.hov ? Theme.text : Theme.muted; border.width: c.hov ? 2 : 1
    }
    Rectangle {
        visible: !!c.card && c.card.movie && c.card.resume !== null && c.card.resume.fraction > 0
        anchors { left: art.left; bottom: art.bottom; margins: 1 }
        width: (art.width - 2) * (c.card && c.card.resume ? c.card.resume.fraction : 0); height: 4
        color: Theme.text
    }
    Tag { visible: !!c.t.remote; anchors { top: art.top; left: art.left; margins: 6 } text: "@" + (c.t.deviceName || "") }
    Tag { visible: !!c.t.allWatched; anchors { top: art.top; right: art.right; margins: 6 } text: "[x]" }
    Tag {
        visible: c.job !== null
        anchors { bottom: art.bottom; left: art.left; margins: 8 }
        text: !c.job ? "" : c.job.state === "queued" ? "DL waiting" : c.job.state === "failed" ? "DL stopped"
            : (c.job.state === "paused" ? "DL paused " : "DL ") + Math.floor(c.job.progress * 100) + "%"
    }

    Rectangle {
        id: name
        y: art.height + 8
        width: Math.min(c.width, label.implicitWidth + 8); height: 20
        x: -4
        color: c.hov ? Theme.text : "transparent"
        KText { id: label; x: 4; width: c.width; anchors.verticalCenter: parent.verticalCenter
                text: c.t.name; color: c.hov ? Theme.bg : Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
    }
    KText {
        y: name.y + name.height + 1
        width: c.width
        text: c.card ? c.card.subtitle() : ""
        color: Theme.muted
        font.pixelSize: 12
    }
}
