import QtQuick
import app.kinora

// Glass sidebar: Ambient's Sidebar (sections, settings tabs, devices) inside a floating, rounded,
// see-through panel. With the white accent its active item is a brighter translucent pill.
Item {
    id: nav
    property var shell: null   // set by Shell (it only sets a property that is not undefined)
    readonly property string placement: "left"
    // The panel sits 16 px from the window's edges and ends where the page starts, so the page's
    // own 40 px padding is the gap between them.
    width: 228
    height: shell ? shell.height : 0

    Rectangle {
        id: panel
        x: 16; y: 16
        width: parent.width - 16; height: parent.height - 32
        radius: 24
        color: Theme.alpha("#ffffff", 0.07)
        border.color: Theme.alpha("#ffffff", 0.13)
        // Sidebar draws a 1 px line on its right edge; it is 1 px wider than the panel so the
        // clip hides it.
        clip: true

        Sidebar {
            visible: !!nav.shell
            width: panel.width + 1; height: panel.height
            color: "transparent"
            section: nav.shell ? nav.shell.section : ""
            settings: nav.shell ? nav.shell.settings : false
            tab: nav.shell ? nav.shell.tab : ""
            counts: nav.shell ? { movies: nav.shell.titles.filter(t => t.kind === "movie").length,
                                  series: nav.shell.titles.filter(t => t.kind === "series").length,
                                  videos: nav.shell.videos.length, streams: nav.shell.playlists.length,
                                  wishlist: nav.shell.wishlist.length, downloads: nav.shell.downloads.length } : {}
            onPicked: s => { nav.shell.section = s; nav.shell.detail = ""; nav.shell.playlist = "" }
            onTabPicked: t => nav.shell.tab = t
            onBack: nav.shell.settings = false
            onOpenSettings: nav.shell.openSettings()
        }
    }
}
