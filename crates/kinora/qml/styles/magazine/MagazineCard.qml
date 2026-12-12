import QtQuick
import app.kinora

// Magazine's poster card: a flat square poster with a thin ink frame, the name in serif and a
// small grey line under it (year, episodes, device, download). No zoom or shadow on hover.
Item {
    id: root
    property var card
    readonly property var job: card ? JSON.parse(Share.downloads).find(d => d.title === card.title.id
                                     || card.title.items.some(i => d.paths.includes(i.path))) || null : null

    Poster {
        id: art
        width: root.card ? root.card.posterWidth : 0
        height: Math.round(width * Theme.st.posterAspect)
        radius: 0
        source: root.card && root.card.title.posterFile ? Library.images + root.card.title.posterFile : ""
        name: root.card ? root.card.title.name : ""
        decodeWidth: 320
        opacity: root.card && root.card.hovered ? 0.88 : 1
    }
    Rectangle { anchors.fill: art; color: "transparent"; border.color: Theme.alpha(Theme.text, 0.12) }
    // How far into the film: a red line along the poster's foot.
    Rectangle {
        visible: !!root.card && root.card.movie && root.card.resume !== null && root.card.resume.fraction > 0
        anchors.bottom: art.bottom
        width: root.card && root.card.resume ? art.width * root.card.resume.fraction : 0
        height: 4
        color: Theme.accent
    }
    Rectangle {
        visible: !!root.card && root.card.title.allWatched
        anchors { top: art.top; right: art.right; margins: 8 }
        width: 22; height: 22
        color: Theme.accent
        Icon { anchors.centerIn: parent; name: "check"; size: 13; tint: Theme.bg }
    }

    Text {
        id: name
        y: art.height + 8
        width: art.width
        text: root.card ? root.card.title.name : ""
        color: root.card && root.card.hovered ? Theme.accent : Theme.text
        font.family: Theme.display; font.pixelSize: 15; font.weight: Font.Medium
        elide: Text.ElideRight
        textFormat: Text.PlainText
    }
    KText {
        y: name.y + name.height + 2
        width: art.width
        color: root.job && root.job.state === "failed" ? Theme.danger : Theme.dim
        font.pixelSize: 12
        text: {
            const c = root.card, j = root.job
            if (!c) return ""
            if (j) return j.state === "queued" ? "Waiting to download" : j.state === "failed" ? "Download stopped"
                        : (j.state === "paused" ? "Paused at " : "Downloading ") + Math.floor(j.progress * 100) + "%"
            return [c.subtitle(), c.title.remote ? c.title.deviceName : ""].filter(s => s).join(" · ")
        }
    }
}
