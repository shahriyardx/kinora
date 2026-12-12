import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Compact's Movies, Series and search results: "Library / Movies" with a Grid/List switch, a filter
// row with counts (watch state, and devices when some are paired), then dense posters or a list
// with year, length, quality and progress.
Item {
    id: lib
    property var page: null
    readonly property var st: Theme.sCompact
    readonly property bool listView: st.view === "list"
    readonly property Flickable scroller: listView ? list : grid
    readonly property var shell: page ? page.shell : null
    readonly property int side: 40

    // Watch-state filter: "all", "new" (not started), "progress", "watched".
    property string status: "all"
    function inStatus(t, s) {
        return s === "all" || (s === "watched" ? t.allWatched : s === "progress" ? t.continuing && !t.allWatched : !t.allWatched && !t.continuing)
    }
    readonly property var all: page ? page.list : []
    readonly property var shown: all.filter(t => inStatus(t, status))

    // Device chips count the titles of this page on each device (the page's list is already narrowed to one).
    readonly property var pageTitles: !shell ? [] : shell.matches(shell.search && shell.section === "home" ? shell.titles
                                      : shell.titles.filter(t => t.kind === (shell.section === "series" ? "series" : "movie")))
    function onDevice(id) { return pageTitles.filter(t => id === "" || t.devices.includes(id === "local" ? "" : id)).length }

    // Colour dot of a list row: the poster placeholder's hue, so a title keeps its colour.
    function hue(name) {
        let h = 0
        for (let i = 0; i < name.length; i++) h = (h * 31 + name.charCodeAt(i)) % 360
        return Qt.hsla(h / 360, 0.55, 0.58, 1)
    }
    // How far: the resume point of a movie, watched episodes of a series; 1 when all watched.
    function done(t) {
        if (t.allWatched) return 1
        if (t.kind === "movie") return t.resume >= 0 ? t.items[t.resume].fraction : 0
        return t.items.filter(i => i.watched).length / Math.max(1, t.items.length)
    }

    component Chip: AbstractButton {
        id: chip
        property string label
        property int count: -1
        property bool on
        implicitHeight: 24
        implicitWidth: row.implicitWidth + 18
        hoverEnabled: true
        background: Rectangle {
            radius: Theme.r(10)
            color: chip.hovered && !chip.on ? lib.st.tile : "transparent"
            border.color: chip.on ? Theme.accent : "#2c2f34"
        }
        contentItem: Item {
            Row {
                id: row
                anchors.centerIn: parent
                spacing: 6
                KText { text: chip.label; font.pixelSize: 12; color: chip.on ? Theme.accent : "#a3a8b0"; anchors.verticalCenter: parent.verticalCenter }
                KText { visible: chip.count >= 0; text: chip.count; font.family: Theme.mono; font.pixelSize: 11
                        color: chip.on ? Theme.accent : Theme.dim; anchors.verticalCenter: parent.verticalCenter }
            }
        }
    }

    // Above both views: the crumb and switch, the filters and, for the list, its column names.
    Component {
        id: headerC
        Column {
            width: lib.width
            topPadding: 96 + Theme.barShift
            Item {
                width: parent.width; height: 34
                Row {
                    x: lib.side
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    KText { text: "Library  /"; color: Theme.muted; font.pixelSize: 15; anchors.baseline: head.baseline }
                    Text {
                        id: head
                        text: lib.page ? lib.page.heading : ""
                        color: Theme.text
                        font.family: Theme.display; font.pixelSize: 20; font.weight: Theme.st.headingWeight
                        textFormat: Text.PlainText
                    }
                    KText { text: lib.shown.length; color: Theme.dim; font.family: Theme.mono; font.pixelSize: 12; anchors.baseline: head.baseline }
                }
                // Grid / List switch.
                Rectangle {
                    anchors { right: parent.right; rightMargin: lib.side; verticalCenter: parent.verticalCenter }
                    width: seg.implicitWidth + 2; height: 28
                    radius: Theme.r(14)
                    color: "transparent"
                    border.color: "#2c2f34"
                    clip: true
                    Row {
                        id: seg
                        x: 1; y: 1
                        Repeater {
                            model: [["grid", "Grid", "layout-grid"], ["list", "List", "list"]]
                            AbstractButton {
                                id: segBtn
                                required property var modelData
                                readonly property bool on: lib.st.view === modelData[0]
                                height: 26; implicitWidth: segRow.implicitWidth + 20
                                hoverEnabled: true
                                background: Rectangle { color: segBtn.on ? lib.st.tile : segBtn.hovered ? Theme.alpha(Theme.ink, 0.04) : "transparent" }
                                contentItem: Item {
                                    Row {
                                        id: segRow
                                        anchors.centerIn: parent
                                        spacing: 6
                                        Icon { name: segBtn.modelData[2]; size: 13; tint: segBtn.on ? Theme.accent : Theme.muted; anchors.verticalCenter: parent.verticalCenter }
                                        KText { text: segBtn.modelData[1]; font.pixelSize: 12; color: segBtn.on ? Theme.text : Theme.muted; anchors.verticalCenter: parent.verticalCenter }
                                    }
                                }
                                onClicked: lib.st.view = modelData[0]
                            }
                        }
                    }
                }
            }
            Item { width: 1; height: 10 }
            Rectangle { width: parent.width; height: 1; color: lib.st.border }
            Flow {
                x: lib.side; width: parent.width - 2 * lib.side
                topPadding: 10; bottomPadding: 10
                spacing: 6
                Repeater {
                    model: [["all", "All"], ["new", "Unwatched"], ["progress", "In progress"], ["watched", "Watched"]]
                    Chip {
                        required property var modelData
                        label: modelData[1]
                        count: lib.all.filter(t => lib.inStatus(t, modelData[0])).length
                        on: lib.status === modelData[0]
                        onClicked: lib.status = modelData[0]
                    }
                }
                // Devices, when some are paired and on.
                Item { visible: !!lib.shell && lib.shell.sharePeers.length > 0; width: 12; height: 24
                       Rectangle { anchors.centerIn: parent; width: 1; height: 16; color: lib.st.border } }
                Repeater {
                    model: lib.shell && lib.shell.sharePeers.length > 0
                           ? [{ id: "", name: "Everywhere" }, { id: "local", name: "This device" }].concat(lib.shell.sharePeers.map(p => ({ id: p.id, name: p.name }))) : []
                    Chip {
                        required property var modelData
                        label: modelData.name
                        count: lib.onDevice(modelData.id)
                        on: lib.shell.device === modelData.id
                        onClicked: lib.shell.device = modelData.id
                    }
                }
            }
            Rectangle { width: parent.width; height: 1; color: lib.st.border }
            Notice { x: lib.side; width: parent.width - 2 * lib.side }
            Item { width: 1; height: 14 }
            // The list's column names, the top of its frame.
            Rectangle {
                // Always takes its place in the list: a header that grows after the list is laid out
                // leaves the list scrolled (page arrives after creation).
                visible: lib.listView
                opacity: lib.shown.length > 0 ? 1 : 0
                x: lib.side; width: parent.width - 2 * lib.side; height: 30
                color: Theme.alpha(Theme.ink, 0.025)
                border.color: lib.st.border
                Cols {
                    anchors.fill: parent
                    name: "NAME"; year: "YEAR"; length: "LENGTH"; quality: "QUALITY"; progress: "PROGRESS"
                    labels: true
                }
            }
        }
    }

    // The columns of a list row (and of its header): dot, name, year, length, quality, progress.
    component Cols: Item {
        id: cols
        property color dot: "transparent"
        property string name
        property string sub
        property string year
        property string length
        property string quality
        property string progress
        property real fraction: -1
        property bool labels: false
        readonly property int pad: 12
        readonly property int wYear: 54
        readonly property int wLength: 80
        readonly property int wQuality: 86
        readonly property int wProgress: Math.min(170, Math.max(110, width * 0.16))
        readonly property int nameW: width - 2 * pad - 24 - wYear - wLength - wQuality - wProgress - 3 * 12
        Rectangle { visible: !cols.labels; x: cols.pad; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 2; color: cols.dot }
        Row {
            x: cols.pad + 24; height: parent.height
            spacing: 10
            KText {
                width: Math.min(implicitWidth, cols.nameW - (subText.visible ? subText.implicitWidth + 10 : 0))
                anchors.verticalCenter: parent.verticalCenter
                text: cols.name
                color: cols.labels ? Theme.dim : Theme.text
                font.family: cols.labels ? Theme.mono : Theme.ui
                font.pixelSize: cols.labels ? 10 : 13; font.weight: cols.labels ? Font.Normal : Font.DemiBold
                font.letterSpacing: cols.labels ? 0.8 : 0
            }
            KText {
                id: subText
                visible: cols.sub !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: cols.sub
                color: Theme.dim; font.family: Theme.mono; font.pixelSize: 11
            }
        }
        Row {
            anchors { right: parent.right; rightMargin: cols.pad; verticalCenter: parent.verticalCenter }
            spacing: 12
            Repeater {
                model: [[cols.year, cols.wYear], [cols.length, cols.wLength], [cols.quality, cols.wQuality]]
                KText {
                    required property var modelData
                    width: modelData[1]
                    text: modelData[0]
                    color: cols.labels ? Theme.dim : Theme.muted
                    font.family: Theme.mono; font.pixelSize: cols.labels ? 10 : 12; font.letterSpacing: cols.labels ? 0.8 : 0
                }
            }
            Item {
                width: cols.wProgress; height: 16
                KText {
                    visible: cols.labels
                    anchors.verticalCenter: parent.verticalCenter
                    text: cols.progress; color: Theme.dim; font.family: Theme.mono; font.pixelSize: 10; font.letterSpacing: 0.8
                }
                Rectangle {
                    visible: !cols.labels
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 44; height: 4; radius: 2
                    color: lib.st.border
                    Rectangle { width: parent.width * Math.max(0, cols.fraction); height: parent.height; radius: 2
                                color: cols.fraction >= 1 ? Theme.muted : Theme.accent }
                }
                KText {
                    visible: !cols.labels
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: cols.fraction >= 1 ? "done" : cols.fraction > 0 ? Math.floor(cols.fraction * 100) + "%" : "–"
                    color: cols.fraction > 0 && cols.fraction < 1 ? Theme.accent : Theme.dim
                    font.family: Theme.mono; font.pixelSize: 11
                }
            }
        }
    }

    GridView {
        id: grid
        visible: !lib.listView
        // The last column's gap sits in the right margin; the header shifts back to the page's left edge.
        anchors { fill: parent; leftMargin: lib.side; rightMargin: lib.side - gap }
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        // No clip: the header's lines run to the page's right edge, past the view (the page clips).
        readonly property int gap: Theme.st.gap
        readonly property int avail: width
        readonly property int columns: Math.max(1, Math.floor(avail / (Theme.st.posterMin + gap)))
        readonly property int cardWidth: Math.min(Theme.st.posterMax, cellWidth - gap)
        bottomMargin: 24
        cellWidth: Math.floor(avail / columns)
        cellHeight: Math.round(cardWidth * Theme.st.posterAspect) + Theme.st.captionHeight + 14
        model: lib.listView ? [] : lib.shown
        header: Item {
            width: grid.width; height: h.height
            Loader { id: h; x: -lib.side; width: lib.width; sourceComponent: headerC }
        }
        ScrollBar.vertical: ScrollBar {}
        delegate: PosterCard {
            required property var modelData
            title: modelData
            posterWidth: grid.cardWidth
            onClicked: lib.shell.activate(title)
            onMenu: lib.shell.titleMenu(title)
        }
    }

    ListView {
        id: list
        visible: lib.listView
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        clip: true
        bottomMargin: 24
        model: lib.listView ? lib.shown : []
        header: headerC
        footer: Rectangle {
            visible: lib.shown.length > 0
            x: lib.side; width: list.width - 2 * lib.side; height: 1; color: lib.st.border
        }
        ScrollBar.vertical: ScrollBar {}
        delegate: Item {
            id: row
            required property var modelData
            required property int index
            readonly property var t: modelData
            width: list.width; height: 38
            opacity: t.offline ? 0.35 : 1
            Rectangle {
                x: lib.side; width: parent.width - 2 * lib.side; height: parent.height
                color: rowHover.hovered ? lib.st.tile : row.index % 2 ? Theme.alpha(Theme.ink, 0.015) : "transparent"
                Rectangle { width: 1; height: parent.height; color: lib.st.border }
                Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: lib.st.border }
                Rectangle { visible: row.index > 0; width: parent.width; height: 1; color: lib.st.border }
                Cols {
                    anchors.fill: parent
                    dot: lib.hue(row.t.name)
                    name: row.t.name
                    sub: row.t.remote ? row.t.deviceName : row.t.allWatched ? "watched" : ""
                    year: row.t.year ? row.t.year : "–"
                    length: row.t.kind === "series" ? row.t.items.length + " ep"
                          : (row.t.items[0] || {}).duration > 0 ? lib.st.hm(row.t.items[0].duration) : "–"
                    quality: lib.st.quality((row.t.items[0] || {}).path) || "–"
                    fraction: lib.done(row.t)
                }
            }
            HoverHandler { id: rowHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: lib.shell.activate(row.t) }
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: lib.shell.titleMenu(row.t) }
        }
    }

    KText {
        visible: lib.shown.length === 0 && lib.all.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: 260
        text: "Nothing " + (lib.status === "watched" ? "watched" : lib.status === "progress" ? "in progress" : "unwatched") + " here."
        color: Theme.muted
    }
}
