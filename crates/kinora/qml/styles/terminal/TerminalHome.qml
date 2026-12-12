import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Terminal: Home as a screen of text. What to watch next as a block (small framed picture, title,
// facts, overview, [⏎] Resume / [R] Start over, a block progress bar), then "Continue watching"
// and "Recently added" as lists with tiny posters. Up/Down pick a line, Enter opens it (or resumes
// the top title when none is picked), R starts over, Esc drops the pick.
Flickable {
    id: page
    property var shell: null
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    contentHeight: content.height + 40
    clip: true
    focus: true
    ScrollBar.vertical: ScrollBar {}

    readonly property var media: shell ? shell.shown.filter(t => t.kind !== "video") : []
    readonly property var continuing: media.filter(t => t.continuing).sort((a, b) => b.lastPlayedMs - a.lastPlayedMs)
    readonly property var recent: media.slice().reverse().slice(0, 24)
    readonly property var hero: continuing.length ? continuing[0] : recent[0]
    readonly property var item: hero && hero.resume >= 0 ? hero.items[hero.resume] : null
    readonly property bool started: !!item && item.inProgress
    readonly property var rest: continuing.slice(1)
    readonly property var rows: rest.concat(recent)
    property int sel: -1

    FontMetrics { id: fm; font.family: Theme.mono; font.pixelSize: 14 }
    readonly property real cw: fm.advanceWidth("0")

    function minutes(s) { return Math.max(1, Math.round(s / 60)) + " min" }
    function bar(f, n) { const k = Math.round(Math.max(0, Math.min(1, f)) * n); return "█".repeat(k) + "░".repeat(n - k) }
    function play(fromStart) { if (hero) Library.play(hero.id, item ? item.path : "", fromStart) }
    function move(d) {
        sel = Math.max(0, Math.min(rows.length - 1, sel + d))
        // Keep the picked line in view.
        const r = rowsTop(sel)
        if (r < contentY + 96) contentY = Math.max(0, r - 96)
        else if (r + 44 > contentY + height) contentY = r + 44 - height
    }
    // y of line i in the page: two headed lists, the second under the first.
    function rowsTop(i) { return i < rest.length ? contShelf.y + contShelf.rowY + i * 44 : recShelf.y + recShelf.rowY + (i - rest.length) * 44 }

    Keys.onPressed: e => {
        if (e.key === Qt.Key_Down || e.key === Qt.Key_Up) { move(e.key === Qt.Key_Down ? 1 : -1); e.accepted = true }
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { if (sel >= 0) shell.activate(rows[sel]); else play(false); e.accepted = true }
        else if (e.key === Qt.Key_R && started) { play(true); e.accepted = true }
        else if (e.key === Qt.Key_Escape && sel >= 0) { sel = -1; e.accepted = true }
        else if (e.key === Qt.Key_Menu && sel >= 0) { shell.titleMenu(rows[sel]); e.accepted = true }
    }
    Component.onCompleted: if (shell && !shell.search) forceActiveFocus()
    onHeroChanged: if (hero) Library.wantPalette(hero.id)

    Column {
        id: content
        x: 40; width: page.width - 80
        topPadding: 92 + Theme.barShift
        spacing: 18

        KText { text: "> whatnext"; color: Theme.muted; font.pixelSize: 14 }
        DeviceChips { shell: page.shell; width: parent.width }
        Notice {}

        // What to watch next.
        Row {
            visible: !!page.hero
            spacing: 32
            Item {
                id: pic
                readonly property bool wide: !!page.hero && !!page.hero.backdropFile
                width: wide ? Math.min(400, content.width * 0.36) : 150; height: wide ? Math.round(width * 9 / 16) : 225
                Poster {
                    anchors.fill: parent; anchors.margins: 1
                    radius: 0
                    source: !page.hero ? "" : page.hero.backdropFile ? Library.images + page.hero.backdropFile
                            : page.hero.posterFile ? Library.images + page.hero.posterFile : ""
                    name: page.hero ? page.hero.name : ""
                    decodeWidth: 800
                }
                Rectangle { anchors.fill: parent; color: "transparent"; border.color: Theme.muted }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.titleMenu(page.hero) }
            }
            Column {
                width: content.width - pic.width - 32
                spacing: 10
                KText {
                    width: parent.width
                    text: !page.hero ? "" : !page.hero.continuing ? "RECENTLY ADDED"
                          : page.item && page.item.season != null ? "CONTINUE · SEASON " + page.item.season + ", EPISODE " + page.item.episode
                          : "CONTINUE WATCHING"
                    color: Theme.muted; font.pixelSize: 13
                }
                Text {
                    width: parent.width
                    text: page.hero ? page.hero.name : ""
                    color: Theme.text
                    font.family: Theme.display; font.pixelSize: 34; font.weight: Font.Bold
                    wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
                KText {
                    width: parent.width
                    text: {
                        const h = page.hero, i = page.item
                        if (!h) return ""
                        const parts = []
                        if (h.kind === "series") { if (i && i.name) parts.push(i.name) }
                        else {
                            if (h.year) parts.push(h.year)
                            if (h.rating) parts.push("★ " + h.rating.toFixed(1))
                            parts.push(...h.genres.slice(0, 3))
                        }
                        if (i && i.duration > 0) parts.push(page.minutes(i.duration))
                        return parts.join(" · ")
                    }
                    color: Theme.muted
                }
                KText {
                    width: Math.min(parent.width, 640)
                    text: page.hero ? (page.item && page.item.overview) || page.hero.overview : ""
                    visible: text !== ""
                    color: Theme.soft
                    lineHeight: 1.3
                    wrapMode: Text.Wrap; maximumLineCount: 3
                }
                Row {
                    topPadding: 6
                    spacing: 12
                    KButton {
                        accent: true
                        text: "[⏎] " + (page.started ? "Resume · " + page.minutes(page.item.duration - page.item.position) + " left"
                                                     : "Play" + (page.item && page.item.code ? " " + page.item.code : ""))
                        onClicked: page.play(false)
                    }
                    KButton { visible: page.started; text: "[R] Start over"; onClicked: page.play(true) }
                }
                KText {
                    visible: page.started
                    text: page.bar(page.item ? page.item.fraction : 0, 30) + "  " + Math.round((page.item ? page.item.fraction : 0) * 100) + "%"
                    color: Theme.text
                }
            }
        }

        Shelf { id: contShelf; heading: "> ls continue"; list: page.rest; first: 0 }
        Shelf { id: recShelf; heading: "> ls recent --limit=24"; list: page.recent; first: page.rest.length }
        KText { visible: !!page.hero; text: "↑↓ pick · ⏎ open · R start over · right-click menu"; color: Theme.muted; font.pixelSize: 13 }
    }
    // Nothing to watch here: what to do about it.
    Column {
        readonly property var peer: page.shell ? page.shell.sharePeers.find(p => p.id === page.shell.device) || null : null
        visible: !page.hero
        x: 40; y: 200
        width: Math.min(page.width - 80, 560)
        spacing: 12
        KText { text: "> ls"; color: Theme.muted }
        KText {
            width: parent.width; wrapMode: Text.Wrap
            text: parent.peer ? "no films or series from " + parent.peer.name
                : page.shell && page.shell.device === "local" ? "no films or series on this device" : "nothing to watch yet"
        }
        Row {
            visible: !parent.peer
            spacing: 12
            KButton { accent: true; text: "Add Folder"; onClicked: page.shell.addFolder() }
            KButton { text: "Add Files"; onClicked: page.shell.addFiles() }
        }
    }

    // A headed list of titles: tiny poster, #, title, what is next, a progress bar, where it is.
    component Shelf: Column {
        id: shelf
        property string heading
        property var list: []
        property int first: 0
        readonly property real rowY: head.height + rule.height + spacing * 2
        visible: list.length > 0
        width: content.width
        spacing: 6
        KText { id: head; text: shelf.heading; color: Theme.muted; topPadding: 8 }
        Rectangle { id: rule; width: parent.width; height: 1; color: Theme.alpha(Theme.muted, 0.6) }
        Column {
            width: parent.width
            Repeater {
                model: shelf.list
                Rectangle {
                    id: line
                    required property var modelData
                    required property int index
                    readonly property int n: shelf.first + index
                    readonly property bool on: page.sel === n
                    readonly property var next: modelData.resume >= 0 ? modelData.items[modelData.resume] : null
                    readonly property color ink: on ? Theme.bg : Theme.text
                    width: shelf.width; height: 44
                    color: on ? Theme.text : "transparent"
                    opacity: modelData.offline ? 0.4 : 1
                    Poster {
                        x: 8; width: 26; height: 39; anchors.verticalCenter: parent.verticalCenter
                        radius: 0
                        source: line.modelData.posterFile ? Library.images + line.modelData.posterFile : ""
                        name: line.modelData.name
                        decodeWidth: 80
                    }
                    Row {
                        x: 48; anchors.verticalCenter: parent.verticalCenter
                        spacing: 2 * page.cw
                        KText { width: 2 * page.cw; text: String(line.index + 1).padStart(2, "0"); color: line.ink }
                        KText { width: line.width - 56 - 50 * page.cw; text: line.modelData.name; color: line.ink; font.weight: Font.Bold }
                        KText {
                            width: 22 * page.cw; color: line.ink
                            text: line.modelData.kind === "series"
                                  ? (line.next && line.next.code ? line.next.code : line.modelData.items.length + " ep")
                                  : [line.modelData.year, line.next && line.next.duration > 0 ? page.minutes(line.next.duration) : ""].filter(s => s).join(" · ")
                        }
                        KText {
                            width: 6 * page.cw; color: line.ink
                            text: page.bar(line.modelData.allWatched ? 1 : line.next ? line.next.fraction : 0, 6)
                        }
                        KText { width: 12 * page.cw; color: line.on ? Theme.bg : Theme.muted; text: line.modelData.remote ? line.modelData.deviceName : "this-pc" }
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor; onHoveredChanged: if (hovered) page.sel = line.n }
                    TapHandler { onTapped: { page.forceActiveFocus(); page.shell.activate(line.modelData) } }
                    TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.titleMenu(line.modelData) }
                }
            }
        }
    }
}
