import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import app.kinora

// The library window (LibraryView.swift): sidebar, search and tools, and the current page.
Rectangle {
    id: ui
    property bool dropping: false
    color: Theme.bg

    readonly property var titles: JSON.parse(Library.titles)
    readonly property var prefs: Config.s
    readonly property bool hasKey: (prefs.tmdbKey || "").trim() !== ""
    property string section: "home"
    property string detail: ""          // id of the title whose details are shown
    property bool settings: false
    property string tab: "General"
    property string search: ""

    readonly property var detailTitle: detail ? titles.find(t => t.id === detail) || null : null
    readonly property var movies: titles.filter(t => t.kind === "movie").sort((a, b) => a.name.localeCompare(b.name))
    readonly property var series: titles.filter(t => t.kind === "series").sort((a, b) => a.name.localeCompare(b.name))

    function matches(list) {
        const q = search.trim().toLowerCase()
        return q ? list.filter(t => t.name.toLowerCase().includes(q)) : list
    }
    function openSettings(tabName) { settings = true; tab = tabName || tab }
    function addFiles() { fileDialog.open() }
    function addFolder() { folderDialog.open() }
    // Click on a card: series → details, movie → play (resume item).
    function activate(t) {
        if (t.kind === "series") detail = t.id
        else Library.play(t.id, "", false)
    }
    function titleMenu(t) {
        const items = []
        if (t.kind === "movie") items.push({ text: "Details", action: () => ui.detail = t.id })
        items.push({ text: "Fix Match…", action: () => fixMatch.show(t) },
                   { text: t.allWatched ? "Mark as Unwatched" : "Mark as Watched", action: () => Library.setWatched(t.id, !t.allWatched) },
                   { separator: true },
                   { text: "Remove from Library", action: () => Library.remove(t.id) })
        const m = menuC.createObject(ui, { items: items })
        m.closed.connect(() => Qt.callLater(() => m.destroy()))
        m.popup()
    }
    // Asks whether to keep added folders in sync (AppModel.pickFiles).
    function offerWatch(folders) {
        if (!folders.length) return
        const name = folders[0].split(/[\\/]/).filter(s => s).pop()
        ask.show(folders.length === 1 ? "Keep “" + name + "” in sync?" : "Keep these folders in sync?",
                 "Kinora can watch the folder and add new movies and episodes as soon as they appear.",
                 [{ text: "Just Add Once" }, { text: "Watch Folder", accent: true, action: () => folders.forEach(f => Library.watch(f)) }])
    }

    onSectionChanged: detail = ""
    onSearchChanged: if (search) detail = ""

    Sidebar {
        id: sidebar
        height: parent.height
        section: ui.section
        settings: ui.settings
        tab: ui.tab
        folders: (ui.prefs.watchedFolders || []).length
        counts: ({ movies: ui.movies.length, series: ui.series.length })
        onPicked: s => { ui.section = s; ui.detail = "" }
        onTabPicked: t => ui.tab = t
        onBack: ui.settings = false
    }

    Item {
        id: main
        anchors { left: sidebar.right; right: parent.right; top: parent.top; bottom: parent.bottom }
        clip: true

        Loader {
            anchors.fill: parent
            sourceComponent: ui.settings ? settingsC
                           : ui.detailTitle ? detailC
                           : ["streams", "discover", "wishlist"].includes(ui.section) ? soonC
                           : ui.titles.length === 0 ? emptyC
                           : ui.section === "home" && !ui.search ? homeC : gridC
        }

        // Search and tools along the top (also the window's drag area).
        Item {
            id: tools
            visible: !ui.settings
            width: parent.width; height: 84
            DragHandler { target: null; onActiveChanged: if (active) Window.window.startSystemMove() }
            TapHandler { onDoubleTapped: Window.window.visibility === Window.Maximized ? Window.window.showNormal() : Window.window.showMaximized() }

            IconButton {
                id: back
                visible: !!ui.detailTitle
                x: 28; y: 22
                iconName: "arrow-left"; tip: "Back"
                onClicked: ui.detail = ""
            }
            Rectangle {
                id: searchBox
                x: back.visible ? 80 : 40; y: 22
                width: Math.min(360, parent.width - x - 240); height: 40
                radius: 10
                color: Qt.rgba(0.04, 0.08, 0.1, 0.55)
                border.color: field.activeFocus ? Theme.alpha(Theme.accent, 0.6) : Qt.rgba(1, 1, 1, 0.09)
                Icon { name: "search"; size: 17; x: 14; anchors.verticalCenter: parent.verticalCenter; opacity: 0.6 }
                TextField {
                    id: field
                    x: 38; width: parent.width - 46; height: parent.height
                    background: null
                    color: Theme.text
                    placeholderText: "Search movies and series"
                    placeholderTextColor: "#8ea0ab"
                    font.family: Theme.ui; font.pixelSize: 14
                    text: ui.search
                    onTextEdited: ui.search = text
                    Keys.onEscapePressed: { ui.search = ""; focus = false }
                }
            }
            Row {
                anchors { right: parent.right; rightMargin: 24; top: parent.top; topMargin: 22 }
                spacing: 6
                IconButton { id: addBtn; iconName: "plus"; tip: "Add to Library"; onClicked: addMenu.popup(addBtn, 0, addBtn.height + 6) }
                IconButton {
                    id: refresh
                    iconName: "refresh-cw"; tip: "Refresh Metadata"
                    enabled: !Library.enriching
                    onClicked: Library.refresh()
                    RotationAnimation on rotation { running: Library.enriching; from: 0; to: 360; duration: 1200; loops: Animation.Infinite
                                                    onStopped: refresh.rotation = 0 }
                }
                IconButton { iconName: "settings"; tip: "Settings"; onClicked: ui.openSettings() }
                WindowButtons { anchors.verticalCenter: parent.verticalCenter }
            }
        }
        WindowButtons {
            visible: ui.settings && !Prefs.tiling
            anchors { right: parent.right; rightMargin: 24; top: parent.top; topMargin: 22 }
        }
    }

    KMenu {
        id: addMenu
        items: [{ text: "Add Files…", action: () => ui.addFiles() }, { text: "Add Folder…", action: () => ui.addFolder() }]
    }
    Component { id: menuC; KMenu {} }

    Component { id: homeC; HomePage { shell: ui } }
    Component {
        id: gridC
        GridPage {
            shell: ui
            heading: ui.search ? "Results" : ui.section === "movies" ? "Movies" : ui.section === "series" ? "Series" : "Continue Watching"
            list: ui.matches(ui.search && ui.section === "home" ? ui.titles
                              : ui.section === "movies" ? ui.movies : ui.series)
        }
    }
    Component { id: detailC; TitlePage { shell: ui; title: ui.detailTitle } }
    Component { id: settingsC; SettingsPage { shell: ui; tab: ui.tab } }
    Component {
        id: soonC
        Column {
            spacing: 12
            Item { width: 1; height: 220 }
            Icon { anchors.horizontalCenter: parent.horizontalCenter; size: 48; opacity: 0.5
                   name: ui.section === "streams" ? "radio-tower" : ui.section === "discover" ? "sparkles" : "bookmark" }
            KText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: (ui.section === "streams" ? "Streams" : ui.section === "discover" ? "Discover" : "Wishlist") + " is coming soon"
                font.pixelSize: 20; font.weight: Font.DemiBold
            }
        }
    }
    // Empty library (LibraryView.EmptyLibrary).
    Component {
        id: emptyC
        Item {
            Column {
                anchors.centerIn: parent
                spacing: 14
                Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "clapperboard"; size: 54; opacity: 0.5 }
                KText { anchors.horizontalCenter: parent.horizontalCenter; text: "Drop movies or folders here"; font.pixelSize: 22; font.weight: Font.DemiBold }
                KText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "MKV, MP4, AVI, MOV, WebM and more. Posters and details download automatically."
                    color: Theme.muted
                }
                Item { width: 1; height: 4 }
                KButton {
                    id: addBig
                    anchors.horizontalCenter: parent.horizontalCenter
                    accent: true; implicitHeight: 44; text: "Add to Library"
                    onClicked: addMenu.popup(addBig, 0, addBig.height + 6)
                }
                KButton {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: !ui.hasKey
                    iconName: "key-round"
                    text: "Add your free TMDB key for posters"
                    onClicked: ui.openSettings("Library")
                }
            }
        }
    }

    FileDialog {
        id: fileDialog
        title: "Add to Library"
        fileMode: FileDialog.OpenFiles
        onAccepted: Library.add(selectedFiles.map(u => u.toString()))
    }
    FolderDialog {
        id: folderDialog
        title: "Add to Library"
        onAccepted: ui.offerWatch(Library.add([selectedFolder.toString()]))
    }
    FixMatch { id: fixMatch }
    Ask { id: ask }

    // Playback error from the last attempt.
    Rectangle {
        id: banner
        visible: Player.failure !== ""
        anchors { bottom: parent.bottom; horizontalCenter: main.horizontalCenter; bottomMargin: 36 }
        width: Math.min(main.width - 64, err.implicitWidth + 100); height: 48
        radius: 24
        color: Qt.rgba(1, 0.42, 0.42, 0.16)
        border.color: Qt.rgba(1, 0.42, 0.42, 0.4)
        Icon { name: "triangle-alert"; size: 18; x: 16; anchors.verticalCenter: parent.verticalCenter }
        KText {
            id: err
            x: 44; width: banner.width - 90
            anchors.verticalCenter: parent.verticalCenter
            text: Player.failure
        }
        IconButton { iconName: "x"; size: 28; x: banner.width - 38; anchors.verticalCenter: parent.verticalCenter; onClicked: Player.failure = "" }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 12
        visible: ui.dropping
        color: Qt.rgba(0.5, 0.83, 0.92, 0.08)
        border.color: Theme.accent; border.width: 2
        radius: 20
    }
}
