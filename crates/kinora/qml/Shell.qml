import QtQuick
import QtQuick.Effects
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import app.kinora

// The library window (LibraryView.swift): sidebar, search and tools, and the current page.
Rectangle {
    id: ui
    property bool dropping: false
    color: Theme.bg
    // A style's monochrome screen (Theme.st.screenTint): every picture and colour in its shades.
    layer.enabled: Theme.st.screenTint.a > 0
    // A little contrast keeps text as bright as before the tint.
    layer.effect: MultiEffect { colorization: 1; colorizationColor: Theme.st.screenTint; contrast: 0.15 }

    // Every title, and the ones shown: titles only on a device that is off are hidden.
    readonly property var allTitles: JSON.parse(Library.titles)
    readonly property var titles: allTitles.filter(t => !t.offline)
    // Paired devices that are on, and the device chip picked on Home, Movies and Series ("" all, "local" this device, else a device id).
    readonly property var sharePeers: JSON.parse(Share.peers).filter(p => p.online)
    property string device: ""
    readonly property var shown: onDevice(titles)
    // Only the titles on the device picked with the chips (all when none is picked, or it went away).
    function onDevice(list) {
        return device === "" || !(device === "local" || sharePeers.some(p => p.id === device)) ? list
             : list.filter(t => t.devices.includes(device === "local" ? "" : device))
    }
    readonly property var prefs: Config.s
    readonly property bool hasKey: (prefs.tmdbKey || "").trim() !== ""
    property string section: "home"
    property string detail: ""          // id of the title whose details are shown
    property string playlist: ""        // id of the open Streams playlist
    // Discover or wishlist titles opened on their details page; "More like this" stacks them, Back goes one down.
    property var discoverStack: []
    readonly property var discoverItem: discoverStack.length ? discoverStack[discoverStack.length - 1] : null
    function openDiscover(it, stacked) { discoverStack = stacked ? discoverStack.concat([it]) : [it] }
    property bool settings: false
    property string tab: "General"
    property string search: ""
    // Downloads from paired devices (Share.downloads), and the one of title `t` (or null).
    readonly property var downloads: JSON.parse(Share.downloads)
    function jobFor(t) { return downloads.find(d => d.title === t.id || t.items.some(i => d.paths.includes(i.path))) || null }

    readonly property var playlists: JSON.parse(Streams.playlists)
    readonly property var recent: JSON.parse(Streams.recent)   // [{playlist, channel}], newest first
    // An open playlist (the TV guide): its name and tools take the header, its search sits in the channel list.
    readonly property var guideList: section === "streams" && playlist !== "" ? playlists.find(p => p.id === playlist) || null : null
    readonly property var lastChannel: {
        if (!guideList) return null
        const r = recent.find(r => r.playlist === guideList.id)
        return r ? guideList.channels.find(c => c.id === r.channel) || null : null
    }
    readonly property var wishlist: JSON.parse(Discover.wishlist)
    readonly property var detailTitle: detail ? titles.find(t => t.id === detail) || null : null
    // The header's right side belongs to the page: how Movies, Series and Videos are ordered (and filtered).
    property var sortBy: ({ movies: "name", series: "name", videos: "new" })
    property bool hideWatched: false
    readonly property bool sortable: section === "movies" || section === "series" || section === "videos"
    // Refresh Metadata only where posters and details show: not Videos, Live TV, Discover or the wishlist.
    readonly property bool hasMetadata: section === "home" || section === "movies" || section === "series"
    function sorted(list, key) {
        const by = {
            name: (a, b) => a.name.localeCompare(b.name),
            year: (a, b) => (b.year || 0) - (a.year || 0),
            rating: (a, b) => (b.rating || 0) - (a.rating || 0),
            added: (a, b) => (b.addedMs || 0) - (a.addedMs || 0),
            new: (a, b) => (b.addedMs || 0) - (a.addedMs || 0),
            length: (a, b) => ((b.items[0] || {}).duration || 0) - ((a.items[0] || {}).duration || 0)
        }
        return list.slice().sort(by[key] || by.name)
    }
    function sortOptions() {
        return section === "videos" ? [["new", "Newest first"], ["name", "Name A–Z"], ["length", "Longest first"]]
                                    : [["name", "A–Z"], ["year", "Year"], ["rating", "Rating"], ["added", "Recently added"]]
    }
    function sortLabel() { const o = sortOptions().find(o => o[0] === sortBy[section]); return o ? o[1] : "Sort" }
    function sortItems() {
        const items = sortOptions().map(([k, label]) => ({ text: label, checked: sortBy[section] === k,
                                                           action: () => { const s = Object.assign({}, sortBy); s[section] = k; sortBy = s } }))
        if (section !== "videos") items.push({ separator: true }, { text: "Hide watched", checked: hideWatched, action: () => hideWatched = !hideWatched })
        return items
    }
    readonly property var movies: sorted(shown.filter(t => t.kind === "movie" && !(hideWatched && t.allWatched)), sortBy.movies)
    readonly property var series: sorted(shown.filter(t => t.kind === "series" && !(hideWatched && t.allWatched)), sortBy.series)
    readonly property var videos: sorted(titles.filter(t => t.kind === "video"), sortBy.videos)
    readonly property bool hasMedia: titles.some(t => t.kind !== "video")

    function matches(list) {
        const q = search.trim().toLowerCase()
        return q ? list.filter(t => t.name.toLowerCase().includes(q)) : list
    }
    function openSettings(tabName) { settings = true; tab = tabName || tab }
    // Puts the keyboard in the search box (a style's nav may offer it).
    function focusSearch() { settings = false; field.forceActiveFocus() }
    function addFiles() { fileDialog.open() }
    function addFolder() { folderDialog.open() }
    function addPlaylist() { addPlaylistSheet.show() }
    signal openUrl()
    // Click on a card: series → details, movie → play (resume item). Titles of a device that is off do nothing.
    function activate(t) {
        if (t.offline) return
        if (t.kind === "series") detail = t.id
        else Library.play(t.id, "", false)
    }
    // For the files of `t` on other devices that are on: Download and Download to…; while its download
    // is in the list, what fits its state (pause, resume or retry, cancel).
    function downloadItems(t) {
        const job = jobFor(t)
        if (job) {
            const id = job.title
            const first = job.state === "paused" ? { text: "Resume Download", action: () => Share.resumeDownload(id) }
                        : job.state === "failed" ? { text: "Retry Download", action: () => Share.resumeDownload(id) }
                        : { text: "Pause Download", action: () => Share.pauseDownload(id) }
            return [first, { text: "Cancel Download", action: () => Share.cancelDownload(id) }]
        }
        const paths = t.items.filter(i => i.device && !i.offline).map(i => i.path)
        if (!paths.length) return []
        const files = JSON.stringify(paths)
        return [{ text: "Download", action: () => Share.download(t.id, t.name, files, "") },
                { text: "Download to…", action: () => { downloadDialog.job = { id: t.id, name: t.name, files: files }; downloadDialog.open() } }]
    }
    // Asks, then moves the files of title `t` on this device (or only `path`) to the Trash.
    function confirmDelete(t, path, what) {
        const info = JSON.parse(Library.deleteInfo(t.id, path))
        if (!info.files) return
        const gb = info.bytes / 1e9
        const size = gb >= 1 ? gb.toFixed(1) + " GB" : Math.max(1, Math.round(info.bytes / 1e6)) + " MB"
        ask.show("Move " + what + " to the Trash?",
                 (info.files === 1 ? "1 file" : info.files + " files") + ", " + size + ". Subtitles next to "
                 + (info.files === 1 ? "it go" : "them go") + " too. You can get " + (info.files === 1 ? "it" : "them")
                 + " back from the Trash.",
                 [{ text: "Cancel" }, { text: "Move to Trash", accent: true, action: () => {
                     const error = Library.deleteFiles(t.id, path)
                     if (error) ask.show("Some files were not deleted", error)
                 } }])
    }
    // Delete… for a title with files on this device.
    function deleteItem(t) {
        const local = t.items.filter(i => !i.device)
        if (!local.length) return null
        const what = local.length < t.items.length ? "the " + local.length + (local.length === 1 ? " episode" : " episodes")
                     + " of “" + t.name + "” on this computer" : "“" + t.name + "”"
        return { text: "Delete…", action: () => confirmDelete(t, "", what) }
    }
    // Right-click on an episode of series `t`.
    function episodeMenu(t, ep) {
        const items = []
        if (!ep.offline) items.push({ text: "Play", action: () => Library.play(t.id, ep.path, false) })
        if (!ep.device) items.push({ separator: true }, { text: "Delete Episode…", action: () => confirmDelete(t, ep.path,
            ep.season != null && ep.episode != null ? "S" + String(ep.season).padStart(2, "0") + "E" + String(ep.episode).padStart(2, "0") + " of “" + t.name + "”"
                                                    : "“" + (ep.name || ep.file) + "”") })
        const m = menuC.createObject(ui, { items: items })
        m.closed.connect(() => Qt.callLater(() => m.destroy()))
        m.popup()
    }
    function titleMenu(t) {
        const items = []
        if (t.kind === "movie") items.push({ text: "Details", action: () => ui.detail = t.id })
        if (t.remote) {
            // Metadata and files belong to the device that has them.
            if (!t.offline) items.push({ text: t.allWatched ? "Mark as Unwatched" : "Mark as Watched", action: () => Library.setWatched(t.id, !t.allWatched) })
            const dl = downloadItems(t)
            if (dl.length) items.push({ separator: true }, ...dl)
            items.push({ separator: true }, { text: "Change this on " + t.deviceName, enabled: false })
            const rm = menuC.createObject(ui, { items: items })
            rm.closed.connect(() => Qt.callLater(() => rm.destroy()))
            rm.popup()
            return
        }
        if (t.kind !== "video") items.push({ text: "Fix Match…", action: () => fixMatch.show(t) })
        items.push({ text: t.allWatched ? "Mark as Unwatched" : "Mark as Watched", action: () => Library.setWatched(t.id, !t.allWatched) })
        // A film or series that is really just a video, or the other way round.
        items.push(t.kind === "video" ? { text: "Move to Movies or Series", action: () => Library.moveToMedia(t.id) }
                                      : { text: "Move to Videos", action: () => Library.moveToVideos(t.id) })
        // Episodes of this series on other devices.
        const dl = downloadItems(t)
        if (dl.length) items.push({ separator: true }, ...dl)
        items.push({ separator: true }, { text: "Remove from Library", action: () => Library.remove(t.id) })
        const del = deleteItem(t)
        if (del) items.push(del)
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

    onSectionChanged: { detail = ""; playlist = ""; discoverStack = []; search = "" }
    onSearchChanged: if (search) { detail = ""; discoverStack = [] }

    // Behind everything: a style's backdrop (Theme.st.backdrop), if it has one.
    Loader { anchors.fill: parent; sourceComponent: Theme.st.backdrop }

    // The sidebar, or the style's replacement (Theme.st.nav; gets `shell`; `placement` "left" or
    // "top"; sizes itself: a left one as tall as the shell, a top one as wide).
    readonly property bool navTop: sidebar.item !== null && sidebar.item.placement === "top"
    Loader {
        id: sidebar
        sourceComponent: Theme.st.nav || sidebarC
        onLoaded: if ("shell" in item) item.shell = ui   // also when declared without a value
    }
    Component {
        id: sidebarC
        Sidebar {
        readonly property string placement: "left"
        height: ui.height
        section: ui.section
        settings: ui.settings
        tab: ui.tab
        counts: ({ movies: ui.titles.filter(t => t.kind === "movie").length, series: ui.titles.filter(t => t.kind === "series").length, videos: ui.videos.length, streams: ui.playlists.length, wishlist: ui.wishlist.length, downloads: ui.downloads.length })
        onPicked: s => { ui.section = s; ui.detail = ""; ui.playlist = "" }
        onTabPicked: t => ui.tab = t
        onBack: ui.settings = false
        onOpenSettings: ui.openSettings()
        }
    }

    Item {
        id: main
        anchors { left: ui.navTop ? parent.left : sidebar.right; right: parent.right
                  top: ui.navTop ? sidebar.bottom : parent.top; bottom: parent.bottom }
        clip: true

        Item {
            id: pages
            anchors.fill: parent
            Loader {
                id: pageLoader
                anchors.fill: parent
                // A style's own page (Theme.st.home) gets the shell here.
                onLoaded: {
                    if (sourceComponent === Theme.st.home) item.shell = ui
                    // A style's own details page (Theme.st.titlePage) gets the shell and the title.
                    if (sourceComponent === Theme.st.titlePage) { item.shell = ui; item.title = Qt.binding(() => ui.detailTitle) }
                }
                // Stays loaded under an open details page, so going back does not reload Discover or the wishlist.
                visible: !detailLoader.active
                sourceComponent: ui.settings ? settingsC
                               : ui.detailTitle ? Theme.st.titlePage || detailC
                               : ui.section === "streams" ? streamsC
                               : ui.section === "discover" ? discoverC
                               : ui.section === "wishlist" ? wishlistC
                               : ui.section === "downloads" ? downloadsC
                               : ui.titles.length === 0 ? emptyC
                               : ui.section === "videos" && ui.detail === "" ? videosC
                               : ui.section === "home" && !ui.search ? (ui.hasMedia ? Theme.st.home || homeC : videosC) : gridC
            }
            Loader {
                id: detailLoader
                anchors.fill: parent
                active: !!ui.discoverItem && !ui.settings && !ui.detailTitle
                sourceComponent: discoverDetailC
            }
        }

        // Search and tools along the top (also the window's drag area).
        Item {
            id: tools
            visible: !ui.settings && !Theme.st.ownTools   // a style's nav may have them (Theme.st.ownTools)
            width: parent.width; height: 84 + Theme.barShift

            // Frosted backdrop once the page has scrolled: the content under the bar is blurred and
            // darkened instead of running into the search box. Invisible at the top of a page.
            readonly property Flickable scroller: {
                const it = detailLoader.active ? detailLoader.item : pageLoader.item
                return !it ? null : it.scroller !== undefined ? it.scroller : it instanceof Flickable ? it : null
            }
            readonly property bool scrolled: !!scroller && scroller.visible && !scroller.atYBeginning
            Item {
                id: frost
                anchors.fill: parent
                opacity: tools.scrolled || Theme.st.solidBar ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: 180 } }
                ShaderEffectSource {
                    id: under
                    sourceItem: pages
                    sourceRect: Qt.rect(0, -pages.y, frost.width, frost.height)
                    width: frost.width; height: frost.height
                    live: frost.visible && !Theme.st.solidBar
                    visible: false
                }
                MultiEffect {
                    visible: !Theme.st.solidBar   // its blur reaches 40 px below the bar
                    anchors.fill: parent
                    source: under
                    blurEnabled: true; blur: 1; blurMax: 40
                    saturation: 0.1
                }
                Rectangle { anchors.fill: parent; color: Theme.alpha(Theme.bg, Theme.st.solidBar ? 1 : 0.4) }
            }
            // Under a solid bar, a short fade from its colour (Theme.st.barFade px): no hard edge on pictures.
            Rectangle {
                visible: Theme.st.solidBar && Theme.st.barFade > 0
                y: parent.height; width: parent.width; height: Theme.st.barFade
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.bg }
                    GradientStop { position: 1; color: Theme.alpha(Theme.bg, 0) }
                }
            }
            // Handlers are not Items: the attached Window must come from their parent.
            DragHandler { target: null; onActiveChanged: if (active) parent.Window.window.startSystemMove() }
            TapHandler { onDoubleTapped: { const w = parent.Window.window; w.visibility === Window.Maximized ? w.showNormal() : w.showMaximized() } }

            IconButton {
                id: back
                visible: !!ui.detailTitle || !!ui.discoverItem || (ui.section === "streams" && ui.playlist !== "")
                x: Theme.st.outline > 0 ? 40 : 28; y: Theme.st.barTop
                boxed: true
                iconName: "arrow-left"; tip: "Back"
                onClicked: {
                    if (ui.discoverItem && !ui.detailTitle) ui.discoverStack = ui.discoverStack.slice(0, -1)
                    else { ui.detail = ""; ui.playlist = "" }
                }
            }
            // The open playlist's name, after the back button.
            Row {
                visible: !!ui.guideList
                x: back.x + back.width + 14; height: 40; y: Theme.st.barTop
                spacing: 14
                Rectangle { width: 1; height: 22; anchors.verticalCenter: parent.verticalCenter; color: Theme.line }
                KText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: ui.guideList ? ui.guideList.name : ""
                    font.family: Theme.display; font.pixelSize: 24; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps
                    width: Math.min(implicitWidth, 320)
                }
                KText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: ui.guideList ? ui.guideList.channels.length.toLocaleString(Qt.locale(), "f", 0) + " channels" : ""
                    color: Theme.muted; font.pixelSize: 14
                }
            }
            Rectangle {
                id: searchBox
                visible: !ui.guideList
                x: back.visible ? back.x + 52 : 40; y: Theme.st.barTop
                // With window buttons (Windows, floating Linux desktops) the corner holds only those:
                // add and open-link move into the search box, refresh beside it, settings into the sidebar.
                width: Math.min(Prefs.tiling ? 360 : 460, parent.width - x - (Prefs.tiling ? 240 : 220) - (Theme.st.barRight - 24) - (ui.sortable ? 150 : 0)); height: 40
                radius: Theme.r(10)
                color: Theme.st.outline > 0 ? Theme.panel : Theme.alpha(Theme.bg, 0.55)
                border.color: field.activeFocus ? Theme.alpha(Theme.accent, 0.6) : Theme.st.outline > 0 ? Theme.text : Theme.alpha(Theme.ink, 0.09)
                border.width: Math.max(1, Theme.st.outline)   // a style's outline (Theme.st.outline)
                Icon { name: "search"; size: 17; x: 14; anchors.verticalCenter: parent.verticalCenter; opacity: 0.6 }
                TextField {
                    id: field
                    x: 38; width: parent.width - 46 - inline.width; height: parent.height
                    background: null
                    color: Theme.text
                    placeholderText: ui.section === "streams" ? "Search channels" : ui.section === "discover" ? "Search TMDB"
                                   : ui.section === "videos" ? "Search videos" : "Search movies and series"
                    placeholderTextColor: Theme.dim
                    font.family: Theme.ui; font.pixelSize: 14
                    text: ui.search
                    onTextEdited: ui.search = text
                    Keys.onEscapePressed: { ui.search = ""; focus = false }
                }
                Row {
                    id: inline
                    anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                    IconButton { size: 32; visible: field.text !== ""; iconName: "x"; tip: "Clear"; onClicked: ui.search = "" }
                    IconButton { size: 32; visible: !Prefs.tiling; iconName: "link"; tip: "Open URL (Ctrl+U)"; onClicked: ui.openUrl() }
                    IconButton {
                        id: inlineAdd
                        size: 32
                        visible: !Prefs.tiling && ui.section !== "discover" && ui.section !== "wishlist" && ui.section !== "downloads"
                        iconName: "plus"; tip: ui.section === "streams" ? "Add Playlist" : "Add to Library"
                        onClicked: ui.section === "streams" ? ui.addPlaylist() : addMenu.popup(inlineAdd, 0, inlineAdd.height + 8)
                    }
                }
            }
            IconButton {
                id: sideRefresh
                visible: !Prefs.tiling && ui.hasMetadata
                x: searchBox.x + searchBox.width + 8; y: Theme.st.barTop
                boxed: true
                iconName: "refresh-cw"; tip: "Refresh Metadata"
                enabled: !Library.enriching
                onClicked: Library.refresh()
                RotationAnimation on rotation { running: Library.enriching; from: 0; to: 360; duration: 1200; loops: Animation.Infinite
                                                onStopped: sideRefresh.rotation = 0 }
            }
            // The guide's tools: the channel played last, open a link, add a playlist, download this one again.
            Row {
                id: guideRow
                visible: !!ui.guideList
                spacing: Theme.st.outline > 0 ? 14 : 6
                y: Theme.st.barTop; height: 40
                x: (Prefs.tiling ? tilingRow.x : winButtons.visible ? winButtons.x : tools.width) - (Prefs.tiling || winButtons.visible ? 12 + (Theme.st.toolsFill.a > 0 ? 6 : 0) : Theme.st.barRight) - width
                AbstractButton {
                    id: lastBtn
                    visible: !!ui.lastChannel
                    anchors.verticalCenter: parent.verticalCenter
                    height: 40; implicitWidth: lastRow.implicitWidth + 24
                    hoverEnabled: true
                    background: Rectangle { radius: Theme.r(10); color: lastBtn.hovered ? Theme.hover : Theme.card; border.color: Theme.line; border.width: Theme.lineWidth }
                    contentItem: Item {
                        Row {
                            id: lastRow
                            anchors.centerIn: parent
                            spacing: 10
                            Icon { name: "play"; size: 15; anchors.verticalCenter: parent.verticalCenter }
                            Image {
                                visible: status === Image.Ready
                                width: 34; height: 22; anchors.verticalCenter: parent.verticalCenter
                                source: ui.lastChannel ? ui.lastChannel.logo : ""
                                sourceSize.height: 44; fillMode: Image.PreserveAspectFit; asynchronous: true
                            }
                            KText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Last played · " + (ui.lastChannel ? ui.lastChannel.name : "")
                                font.pixelSize: 13; font.weight: Font.DemiBold
                                width: Math.min(implicitWidth, 240)
                            }
                        }
                    }
                    onClicked: Streams.play(ui.guideList.id, ui.lastChannel.id)
                }
                Item { width: 6; height: 1 }
                IconButton { boxed: true; visible: !Prefs.tiling; anchors.verticalCenter: parent.verticalCenter; iconName: "link"; tip: "Open URL (Ctrl+U)"; onClicked: ui.openUrl() }
                IconButton { boxed: true; visible: !Prefs.tiling; anchors.verticalCenter: parent.verticalCenter; iconName: "plus"; tip: "Add Playlist"; onClicked: ui.addPlaylist() }
                IconButton {
                    boxed: true
                    anchors.verticalCenter: parent.verticalCenter
                    iconName: "refresh-cw"; tip: "Download the playlist again"
                    enabled: !Streams.busy
                    onClicked: Streams.refresh(ui.guideList.id)
                }
            }
            // The page's own control: ordering for Movies, Series and Videos, on the right of the search row.
            KButton {
                id: sortBtn
                // Nothing to order on an empty page.
                visible: ui.sortable && (ui.section === "videos" ? ui.videos.length > 0 : ui.titles.some(t => t.kind === (ui.section === "series" ? "series" : "movie")))
                iconName: "arrow-up-down"
                text: ui.sortLabel()
                implicitHeight: 36
                y: Theme.st.barTop + 2
                x: (Prefs.tiling ? tilingRow.x : winButtons.visible ? winButtons.x : tools.width) - (Prefs.tiling || winButtons.visible ? 12 + (Theme.st.toolsFill.a > 0 ? 6 : 0) : Theme.st.barRight) - width
                onClicked: {
                    // KMenu builds its entries when created, so make a fresh one each time (like titleMenu).
                    const m = menuC.createObject(ui, { items: ui.sortItems() })
                    m.closed.connect(() => Qt.callLater(() => m.destroy()))
                    m.popup(sortBtn, 0, sortBtn.height + 6)
                }
            }
            // A style's capsule behind the tools on the right (Theme.st.toolsFill).
            Rectangle {
                readonly property Item row: Prefs.tiling ? tilingRow : winButtons
                visible: Theme.st.toolsFill.a > 0 && row.visible && row.width > 0
                x: row.x - 6; y: row.y - 6; width: row.width + 12; height: row.height + 12
                radius: height / 2
                color: Theme.st.toolsFill
                border.color: Theme.line
            }
            Row {
                id: tilingRow
                visible: Prefs.tiling
                anchors { right: parent.right; rightMargin: Theme.st.barRight; top: parent.top; topMargin: Theme.st.barTop }
                spacing: Theme.st.outline > 0 ? 14 : 6
                IconButton {
                    id: addBtn
                    boxed: true
                    visible: ui.section !== "discover" && ui.section !== "wishlist" && ui.section !== "downloads"
                    iconName: "plus"; tip: ui.section === "streams" ? "Add Playlist" : "Add to Library"
                    onClicked: ui.section === "streams" ? ui.addPlaylist() : addMenu.popup(addBtn, 0, addBtn.height + 6)
                }
                IconButton { boxed: true; iconName: "link"; tip: "Open URL (Ctrl+U)"; onClicked: ui.openUrl() }
                IconButton {
                    id: refresh
                    boxed: true
                    visible: ui.hasMetadata
                    iconName: "refresh-cw"; tip: "Refresh Metadata"
                    enabled: !Library.enriching
                    onClicked: Library.refresh()
                    RotationAnimation on rotation { running: Library.enriching; from: 0; to: 360; duration: 1200; loops: Animation.Infinite
                                                    onStopped: refresh.rotation = 0 }
                }
            }
        }
        WindowButtons {
            id: winButtons
            // On the search row's centre line (y = 42), with the same side margin as the player's top row.
            visible: Qt.platform.os !== "osx" && !Prefs.tiling && !Theme.st.ownTools
            anchors { right: parent.right; rightMargin: Theme.st.barRight }
            y: Theme.st.barTop + 20 - height / 2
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
    Component { id: videosC; VideosPage { shell: ui; list: ui.matches(ui.onDevice(ui.videos)) } }
    Component { id: detailC; TitlePage { shell: ui; title: ui.detailTitle } }
    Component { id: discoverDetailC; DiscoverDetail { shell: ui; item: ui.discoverItem } }
    Component { id: settingsC; SettingsPage { shell: ui; tab: ui.tab } }
    Component { id: streamsC; StreamsPage { shell: ui } }
    Component { id: discoverC; DiscoverPage { shell: ui } }
    Component { id: wishlistC; WishlistPage { shell: ui } }
    Component { id: downloadsC; DownloadsPage { shell: ui } }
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
    FolderDialog {
        id: downloadDialog
        property var job: null
        title: "Download To"
        onAccepted: if (job) Share.download(job.id, job.name, job.files, selectedFolder.toString())
    }
    FixMatch { id: fixMatch }
    AddPlaylist { id: addPlaylistSheet }
    // A playlist was added from anywhere (sheet, Open URL, a dropped .m3u): show it.
    Connections { target: Streams; function onAdded() { ui.settings = false; ui.section = "streams" } }
    Ask { id: ask }

    // Playback error from the last attempt.
    Rectangle {
        id: banner
        visible: Player.failure !== ""
        anchors { bottom: parent.bottom; horizontalCenter: main.horizontalCenter; bottomMargin: 36 }
        width: Math.min(main.width - 64, err.implicitWidth + 100); height: 48
        radius: Theme.r(24)
        color: Theme.alpha(Theme.danger, 0.16)
        border.color: Theme.alpha(Theme.danger, 0.4)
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
        color: Theme.alpha(Theme.accent, 0.08)
        border.color: Theme.accent; border.width: 2
        radius: Theme.r(20)
    }
}
