import QtQuick
import app.kinora

// Compact's poster card: a small poster with a thin border and resume line, the name, and a mono
// meta line (year · length or episodes · resume %). Clicks and the menu stay with PosterCard.
Item {
    id: c
    property var card: null
    readonly property var t: card ? card.title : null
    readonly property var st: Theme.sCompact
    // Downloading from another device: its job, else null.
    readonly property var job: t ? JSON.parse(Share.downloads).find(d => d.title === t.id || t.items.some(i => d.paths.includes(i.path))) || null : null
    readonly property real progress: job ? Math.min(1, job.progress)
                                   : card && card.movie && card.resume ? card.resume.fraction : 0

    function meta() {
        if (!t) return ""
        // A small card fits three short parts: a resume % takes the year's place.
        const parts = t.year && !(progress > 0) ? [String(t.year)] : []
        if (job) parts.push(job.state === "queued" ? "queued" : job.state === "failed" ? "stopped" : job.state === "paused" ? "paused" : "↓")
        else if (t.remote) parts.push(t.deviceName)
        else if (card.movie) { const d = (t.items[0] || {}).duration || 0; if (d > 0) parts.push(c.st.hm(d)) }
        else parts.push(t.items.length + " ep")
        return parts.join(" · ")
    }

    Rectangle {
        id: frame
        width: c.width; height: Math.round(width * Theme.st.posterAspect)
        radius: Theme.r(10)
        color: "transparent"
        border.color: c.card && c.card.hovered ? Theme.accent : c.st.border
        z: 1
    }
    Poster {
        anchors.fill: frame
        anchors.margins: 1
        radius: Theme.r(8)
        source: c.t && c.t.posterFile ? Library.images + c.t.posterFile : ""
        name: c.t ? c.t.name : ""
        decodeWidth: 240
    }
    // Resume or download progress along the bottom of the poster.
    Rectangle {
        visible: c.progress > 0
        anchors { left: frame.left; right: frame.right; bottom: frame.bottom; margins: 1 }
        height: 3
        color: Qt.rgba(0, 0, 0, 0.6)
        z: 2
        Rectangle { width: parent.width * c.progress; height: parent.height; color: Theme.accent }
    }
    Rectangle {
        visible: !!c.t && c.t.allWatched
        anchors { top: frame.top; right: frame.right; margins: 5 }
        width: 18; height: 18; radius: Theme.r(9)
        color: Qt.rgba(0, 0, 0, 0.65)
        z: 2
        Icon { anchors.centerIn: parent; name: "check"; size: 11; tint: Theme.accent }
    }

    KText {
        id: name
        y: frame.height + 5
        width: c.width
        text: c.t ? c.t.name : ""
        font.pixelSize: 12; font.weight: Font.DemiBold
    }
    Row {
        y: name.y + name.height + 1
        width: c.width
        spacing: 0
        KText {
            id: info
            width: Math.min(implicitWidth, c.width - pct.implicitWidth)
            text: c.meta()
            color: Theme.dim
            font.family: Theme.mono; font.pixelSize: 10
        }
        KText {
            id: pct
            visible: c.progress > 0
            text: (info.text ? " · " : "") + Math.floor(c.progress * 100) + "%"
            color: Theme.accent
            font.family: Theme.mono; font.pixelSize: 10
        }
    }
}
