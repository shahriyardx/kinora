import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Shapes
import app.kinora

// Terminal: Movies, Series and search results as a table (# TITLE YEAR LENGTH FROM WATCHED) under a
// "> ls movies" prompt. Up/Down move, Enter opens, hover selects, click opens, right-click or the
// Menu key the title menu.
Item {
    id: lib
    property var page
    readonly property Flickable scroller: list
    readonly property var shell: page ? page.shell : null

    FontMetrics { id: fm; font.family: Theme.mono; font.pixelSize: 14 }
    readonly property real cw: fm.advanceWidth("0")
    readonly property real gap: 2 * cw
    // Column widths: #, TITLE (the rest), YEAR, LENGTH, FROM, WATCHED.
    readonly property var widths: {
        const fixed = [3, 0, 4, 8, 12, 7].map(n => n * cw)
        fixed[1] = Math.max(8 * cw, list.width - 16 - fixed.reduce((a, b) => a + b, 0) - 5 * gap)
        return fixed
    }
    readonly property bool series: !!shell && shell.section === "series" && !shell.search

    function hm(s) {
        if (!(s > 0)) return "--:--"
        const m = Math.round(s / 60)
        return Math.floor(m / 60) + ":" + String(m % 60).padStart(2, "0")
    }
    function bar(f) { const n = Math.round(Math.max(0, Math.min(1, f)) * 6); return "█".repeat(n) + "░".repeat(6 - n) }
    function cells(t, i) {
        const watched = t.allWatched ? 1 : t.kind === "series" ? t.items.filter(e => e.watched).length / Math.max(1, t.items.length)
                      : t.resume >= 0 ? t.items[t.resume].fraction : 0
        return [String(i + 1).padStart(2, "0"), t.name, t.year ? String(t.year) : "----",
                t.kind === "series" ? t.items.length + " ep" : hm((t.items[0] || {}).duration),
                t.remote ? t.deviceName : "this-pc", bar(watched)]
    }
    function open(i) { if (i >= 0 && i < page.list.length) shell.activate(page.list[i]) }
    function move(d) {
        list.currentIndex = Math.max(0, Math.min(page.list.length - 1, list.currentIndex + d))
        list.positionViewAtIndex(list.currentIndex, ListView.Contain)
    }

    component Cells: Row {
        id: cellRow
        property var cells: []
        property color ink: Theme.text
        x: 8
        spacing: lib.gap
        Repeater {
            model: 6
            KText {
                required property int index
                width: lib.widths[index]
                text: cellRow.cells[index] || ""
                color: cellRow.ink
                font.pixelSize: 14
                horizontalAlignment: index === 0 ? Text.AlignRight : Text.AlignLeft
            }
        }
    }

    ListView {
        id: list
        anchors { fill: parent; leftMargin: 32; rightMargin: 24 }
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        clip: true
        model: lib.page ? lib.page.list : []
        bottomMargin: 56
        // The view does not chase the current row: hovering selects, and only the keys scroll (move()).
        highlightFollowsCurrentItem: false
        ScrollBar.vertical: ScrollBar {}
        Keys.onUpPressed: lib.move(-1)
        Keys.onDownPressed: lib.move(1)
        Keys.onPressed: e => {
            if (e.key === Qt.Key_PageUp || e.key === Qt.Key_PageDown) { lib.move((e.key === Qt.Key_PageUp ? -1 : 1) * 10); e.accepted = true }
            else if (e.key === Qt.Key_Home || e.key === Qt.Key_End) { lib.move(e.key === Qt.Key_Home ? -1e6 : 1e6); e.accepted = true }
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { lib.open(list.currentIndex); e.accepted = true }
            else if (e.key === Qt.Key_Menu && list.currentIndex >= 0) { lib.shell.titleMenu(lib.page.list[list.currentIndex]); e.accepted = true }
        }
        Component.onCompleted: { currentIndex = 0; if (lib.shell && !lib.shell.search) forceActiveFocus() }

        header: Column {

            // A header that grows after loading (chips, a notice) must not leave the page half-scrolled.

            onHeightChanged: if (list.contentY <= 0) Qt.callLater(list.positionViewAtBeginning)
            width: list.width
            topPadding: 92 + Theme.barShift; bottomPadding: 4
            spacing: 10
            Row {
                leftPadding: 8   // in line with the table text
                KText {
                    text: !lib.shell ? "" : lib.shell.search ? "> find \"" + lib.shell.search.trim() + "\""
                        : "> ls " + lib.shell.section
                          + (lib.shell.device ? " --device=" + (lib.shell.device === "local" ? "this-pc"
                             : ((lib.shell.sharePeers.find(p => p.id === lib.shell.device) || {}).name || "all")) : "")
                          + " --sort=" + lib.shell.sortBy[lib.shell.section] + (lib.shell.hideWatched ? " --unwatched" : "")
                    font.pixelSize: 15
                    width: Math.min(implicitWidth, list.width - 20)
                }
                KText {
                    text: "█"; font.pixelSize: 15
                    SequentialAnimation on opacity { loops: Animation.Infinite
                        PropertyAction { value: 1 } PauseAnimation { duration: 530 }
                        PropertyAction { value: 0 } PauseAnimation { duration: 530 } }
                }
            }
            DeviceChips { shell: lib.shell; width: parent.width; visible: !!lib.shell && lib.shell.section !== "home" && lib.shell.sharePeers.length > 0 }
            Notice {}
            Item {
                width: parent.width; height: head.height + 6
                Cells {
                    id: head
                    y: 4
                    cells: ["#", "TITLE", "YEAR", lib.series ? "EPISODES" : "LENGTH", "FROM", "WATCHED"]
                    ink: Theme.muted
                }
                Shape {
                    anchors.bottom: parent.bottom
                    width: parent.width; height: 1
                    ShapePath {
                        strokeColor: Theme.muted; strokeWidth: 1
                        strokeStyle: ShapePath.DashLine; dashPattern: [3, 3]
                        startX: 0; startY: 0.5
                        PathLine { x: list.width; y: 0.5 }
                    }
                }
            }
        }

        delegate: Rectangle {
            id: row
            required property var modelData
            required property int index
            readonly property bool on: ListView.isCurrentItem
            width: list.width; height: 26
            color: on ? Theme.text : "transparent"
            opacity: modelData.offline ? 0.4 : 1
            Cells {
                anchors.verticalCenter: parent.verticalCenter
                cells: lib.cells(row.modelData, row.index)
                ink: row.on ? Theme.bg : Theme.text
            }
            HoverHandler { cursorShape: Qt.PointingHandCursor; onHoveredChanged: if (hovered) list.currentIndex = row.index }
            TapHandler { onTapped: { list.currentIndex = row.index; list.forceActiveFocus(); lib.open(row.index) } }
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: { list.currentIndex = row.index; lib.shell.titleMenu(row.modelData) } }
        }
    }

    // Key hints along the bottom.
    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 40
        color: Theme.bg
        KText {
            x: 40; anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 80
            text: "↑↓ move · ⏎ " + (lib.series ? "open" : "play") + " · right-click menu · [/] search · [?] keys"
            color: Theme.muted
            font.pixelSize: 13
        }
    }
}
