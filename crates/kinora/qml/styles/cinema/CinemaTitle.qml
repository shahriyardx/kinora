import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Effects
import app.kinora

// Cinema's details page: the backdrop edge to edge with the poster, the serif name, facts, story
// and cast over it; for a series, seasons as underlined tabs and the episodes as rows.
Flickable {
    id: page
    property var shell: null
    property var title: null
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    contentHeight: body.y + body.height + 40
    clip: true
    ScrollBar.vertical: ScrollBar {}

    readonly property var resume: title && title.resume >= 0 ? title.items[title.resume] : null
    readonly property var seasons: title ? [...new Set(title.items.filter(i => i.season != null).map(i => i.season))].sort((a, b) => a - b) : []
    property int season: resume && resume.season != null ? resume.season : seasons.length ? seasons[0] : 1
    readonly property int current: seasons.includes(season) ? season : seasons.length ? seasons[0] : 1
    readonly property var episodes: title ? title.items.filter(i => (i.season != null ? i.season : seasons.length ? seasons[0] : 1) === current) : []

    function length(s) {
        const m = Math.max(1, Math.round(s / 60))
        return m >= 60 ? Math.floor(m / 60) + "h " + (m % 60) + "m" : m + " min"
    }
    function facts() {
        const t = title, parts = []
        if (!t) return ""
        if (t.year) parts.push(t.year)
        if (t.rating) parts.push("★ " + t.rating.toFixed(1))
        if (t.kind === "series") {
            if (seasons.length > 1) parts.push(seasons.length + " seasons")
            parts.push(t.items.length + (t.items.length === 1 ? " episode" : " episodes"))
        } else if (t.items[0] && t.items[0].duration > 0) parts.push(length(t.items[0].duration))
        parts.push(...t.genres.slice(0, 3))
        return parts.join("   ·   ")
    }

    // The backdrop, behind the facts.
    Item {
        id: hero
        width: page.width; height: info.y + info.height + 56
        clip: true
        Image {
            anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
            width: parent.width * 0.8
            source: page.title && page.title.backdropFile ? Library.images + page.title.backdropFile : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1600
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Theme.bg }
                GradientStop { position: 0.35; color: Theme.alpha(Theme.bg, 0.92) }
                GradientStop { position: 0.75; color: Theme.alpha(Theme.bg, 0.45) }
                GradientStop { position: 1; color: Theme.alpha(Theme.bg, 0.25) }
            }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.6; color: "transparent" }
                GradientStop { position: 1; color: Theme.bg }
            }
        }

        Row {
            id: info
            x: 40; y: 56
            spacing: 40
            Poster {
                id: poster
                width: 200; height: 300
                radius: 0
                source: page.title && page.title.posterFile ? Library.images + page.title.posterFile : ""
                name: page.title ? page.title.name : ""
                Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.08) }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.titleMenu(page.title) }
            }
            Column {
                width: Math.min(640, page.width - 80 - poster.width - 40)
                KText {
                    width: parent.width
                    text: !page.title ? "" : page.title.kind === "series" ? "Series" : "Film"
                    color: Theme.accent
                    font.pixelSize: 11; font.weight: Font.DemiBold; font.letterSpacing: 2.5; font.capitalization: Font.AllUppercase
                }
                Text {
                    width: parent.width
                    topPadding: 12; bottomPadding: 12
                    text: page.title ? page.title.name : ""
                    color: Theme.text
                    font.family: Theme.display; font.weight: Font.Medium; font.letterSpacing: -1
                    font.pixelSize: Math.round(Math.min(56, Math.max(36, page.width / 22)))
                    lineHeight: 1.0
                    wrapMode: Text.Wrap; maximumLineCount: 3; elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
                KText { width: parent.width; text: page.facts(); color: Theme.muted; font.pixelSize: 13; font.letterSpacing: 0.3; wrapMode: Text.Wrap }
                // No match yet, or still looking: say so (and how to fix it).
                KText {
                    width: parent.width
                    topPadding: 8
                    visible: !!page.title && (page.title.status === "pending" || page.title.status === "notFound" && !page.title.remote)
                    text: !page.title ? "" : page.title.status === "pending" ? "Waiting for metadata"
                        : "No match found. Right-click the poster → Fix Match."
                    color: Theme.accent; font.pixelSize: 13
                }
                KText {
                    width: parent.width
                    topPadding: 16
                    visible: text !== ""
                    text: page.title ? page.title.overview : ""
                    color: Theme.soft
                    font.pixelSize: 15
                    lineHeight: 1.35
                    wrapMode: Text.Wrap; maximumLineCount: 5
                }
                KText {
                    width: parent.width
                    topPadding: 12
                    visible: !!page.title && page.title.cast.length > 0
                    text: page.title ? "Starring  " + page.title.cast.slice(0, 5).join(", ") : ""
                    color: Theme.muted
                    font.pixelSize: 13
                    wrapMode: Text.Wrap
                }
                Item { width: 1; height: 24 }
                Row {
                    spacing: 8
                    CinemaButton {
                        visible: !!page.resume
                        enabled: !!page.resume && !page.resume.offline
                        filled: true; iconName: "play"
                        // "Resume", or "Play" with the episode code.
                        text: page.resume ? (page.resume.inProgress ? "Resume" : "Play" + (page.resume.code ? " " + page.resume.code : "")) : ""
                        onClicked: Library.play(page.title.id, page.resume.path, false)
                    }
                    CinemaButton {
                        visible: !!page.resume && page.resume.inProgress
                        enabled: visible && !page.resume.offline
                        text: "Start over"
                        onClicked: Library.play(page.title.id, page.resume.path, true)
                    }
                    CinemaButton {
                        id: more
                        iconName: "ellipsis"; text: "More"
                        onClicked: page.shell.titleMenu(page.title)
                    }
                }
                Item { width: 1; height: 16; visible: !!page.resume && page.resume.inProgress }
                Rectangle {
                    visible: !!page.resume && page.resume.inProgress
                    width: 320; height: 2
                    color: Theme.alpha(Theme.text, 0.18)
                    Rectangle { width: parent.width * (page.resume ? Math.min(1, page.resume.fraction) : 0); height: parent.height; color: Theme.accent }
                }
            }
        }
    }

    // A series: season tabs and episodes.
    Column {
        id: body
        x: 40; y: hero.height
        width: page.width - 80
        visible: !!page.title && page.title.kind === "series"
        spacing: 0

        Item {
            width: parent.width; height: 48
            Text {
                id: epHead
                anchors.verticalCenter: parent.verticalCenter
                text: "Episodes"
                color: Theme.text
                font.family: Theme.display; font.pixelSize: 24; font.weight: Font.Medium
                textFormat: Text.PlainText
            }
            // Seasons as tabs, the picked one underlined in the accent (as in the top bar).
            Row {
                visible: page.seasons.length > 1
                anchors { left: epHead.right; leftMargin: 40; top: parent.top; bottom: parent.bottom }
                spacing: 24
                Repeater {
                    model: page.seasons
                    Item {
                        id: tab
                        required property int modelData
                        readonly property bool on: page.current === modelData
                        width: tabText.implicitWidth; height: parent.height
                        KText {
                            id: tabText
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Season " + tab.modelData
                            color: tab.on || tabHov.hovered ? Theme.text : Theme.muted
                            font.pixelSize: 13; font.weight: tab.on ? Font.DemiBold : Font.Medium; font.letterSpacing: 0.4
                        }
                        Rectangle { visible: tab.on; anchors { bottom: parent.bottom; bottomMargin: 8 } width: parent.width; height: 1.5; color: Theme.accent }
                        HoverHandler { id: tabHov; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: page.season = tab.modelData }
                    }
                }
            }
        }
        Repeater {
            model: page.title && page.title.kind === "series" ? page.episodes : []
            Rectangle {
                id: ep
                required property var modelData
                required property int index
                width: body.width; height: 124
                opacity: modelData.offline ? 0.35 : 1
                color: hov.hovered ? Theme.alpha(Theme.text, 0.05) : "transparent"
                Rectangle { visible: ep.index > 0; width: parent.width; height: 1; color: Theme.alpha(Theme.text, 0.08) }
                Poster {
                    id: still
                    x: 0; y: 16; width: 164; height: 92
                    radius: 0
                    decodeWidth: 330
                    source: ep.modelData.stillFile ? Library.images + ep.modelData.stillFile : ""
                    name: ""
                }
                Icon { anchors.centerIn: still; name: "play"; size: 22; tint: Theme.imageInk; opacity: hov.hovered || !still.ready ? 0.9 : 0 }
                Rectangle {
                    visible: ep.modelData.inProgress
                    anchors { left: still.left; right: still.right; bottom: still.bottom }
                    height: 3
                    color: Qt.rgba(1, 1, 1, 0.18)
                    Rectangle { width: parent.width * Math.min(1, ep.modelData.fraction); height: parent.height; color: Theme.accent }
                }
                Column {
                    x: still.width + 24; anchors.verticalCenter: still.verticalCenter
                    width: parent.width - x - 64
                    spacing: 6
                    Row {
                        spacing: 12
                        width: parent.width
                        KText {
                            visible: ep.modelData.episode != null
                            anchors.baseline: epName.baseline
                            text: String(ep.modelData.episode).padStart(2, "0")
                            color: Theme.accent
                            font.pixelSize: 12; font.weight: Font.DemiBold; font.letterSpacing: 1.5
                        }
                        Text {
                            id: epName
                            width: parent.width - 40
                            // TMDB's name, "Episode 3" without one, the file name only when even the number is unknown.
                            text: ep.modelData.name || (ep.modelData.episode != null ? "Episode " + ep.modelData.episode : ep.modelData.file)
                            color: Theme.text
                            font.family: Theme.display; font.pixelSize: 18; font.weight: Font.Medium
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                    }
                    KText {
                        width: parent.width
                        visible: !!ep.modelData.overview
                        text: ep.modelData.overview || ""
                        color: Theme.muted
                        font.pixelSize: 13
                        lineHeight: 1.25
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                    }
                    // On another device: its name (and "is off" while it cannot play).
                    KText {
                        visible: ep.modelData.device !== ""
                        text: ep.modelData.deviceName + (ep.modelData.offline ? " is off" : "")
                        color: Theme.dim; font.pixelSize: 12
                    }
                }
                Icon {
                    visible: ep.modelData.watched
                    anchors { right: parent.right; rightMargin: 16; verticalCenter: still.verticalCenter }
                    name: "check"; size: 18; tint: Theme.accent
                }
                HoverHandler { id: hov; cursorShape: ep.modelData.offline ? Qt.ArrowCursor : Qt.PointingHandCursor }
                TapHandler { enabled: !ep.modelData.offline; onTapped: Library.play(page.title.id, ep.modelData.path, false) }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.episodeMenu(page.title, ep.modelData) }
            }
        }
    }
}
