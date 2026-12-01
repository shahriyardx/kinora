import QtQuick
import app.kinora

Window {
    id: win
    width: 1280; height: 760
    // A Wayland compositor only takes our size through the min/max hints, so resizes pin both.
    minimumWidth: pinned.width > 0 ? pinned.width : mini ? 200 : 900
    minimumHeight: pinned.height > 0 ? pinned.height : mini ? 112 : 560
    maximumWidth: pinned.width > 0 ? pinned.width : 16777215
    maximumHeight: pinned.height > 0 ? pinned.height : 16777215
    visible: true
    title: "Kinora"
    color: Theme.bg
    flags: Qt.Window | Qt.FramelessWindowHint | (onTop ? Qt.WindowStaysOnTopHint : 0)

    // Wayland apps cannot move their window or keep it on top; there the mini player only resizes.
    readonly property bool wayland: Qt.platform.pluginName.startsWith("wayland")
    property bool onTop: false
    property bool mini: false
    property rect restore
    property size pinned

    function resizeTo(w, h) {
        if (wayland) {
            pinned = Qt.size(w, h)
            unpin.restart()
        }
        width = w; height = h
    }
    // Mini mode stays pinned (keeps its aspect ratio); a restore is released once the compositor applied it.
    Timer { id: unpin; interval: 400; onTriggered: if (!win.mini) win.pinned = Qt.size(0, 0) }

    function toggleFullscreen() {
        if (mini) toggleMini()
        else visibility = visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen
    }

    /// Shrinks the window into a small player at the video's aspect ratio, and back.
    function toggleMini() {
        if (visibility === Window.FullScreen) { showNormal(); return }
        if (mini) {
            mini = false
            onTop = false
            resizeTo(restore.width, restore.height)
            if (!wayland) { x = restore.x; y = restore.y }
        } else {
            restore = Qt.rect(x, y, width, height)
            mini = true
            const ratio = Math.max(0.5, Math.min(2.4, parseFloat(Player.get("video-params/aspect")) || 16 / 9))
            resizeTo(420, Math.round(420 / ratio))
            if (!wayland) {
                onTop = true
                x = screen.virtualX + screen.desktopAvailableWidth - width - 16
                y = screen.virtualY + screen.desktopAvailableHeight - height - 16
            }
        }
    }

    function openUrls(urls) {
        Library.open(urls.map(u => u.toString()))
    }

    Shell {
        id: shell
        anchors.fill: parent
        visible: !Player.active
        dropping: drop.containsDrag
    }

    PlayerView {
        id: player
        anchors.fill: parent
        visible: Player.active
    }

    DropArea {
        id: drop
        anchors.fill: parent
        onDropped: d => {
            if (d.hasUrls) win.openUrls(d.urls)
            else if (d.hasText) Library.open([d.text.trim()])
        }
    }

    ResizeHandles { visible: !Prefs.tiling }

    Shortcut { sequence: "Ctrl+O"; onActivated: shell.addFiles() }
    Shortcut { sequence: "Ctrl+L"; onActivated: Player.stop() }

    // Settings reach mpv 300 ms after the last change.
    Timer { id: applyPrefs; interval: 300; onTriggered: Player.applyPrefs() }
    Connections {
        target: Prefs
        function onValuesChanged() { applyPrefs.restart() }
        function onUpdateChecked(title, text, url) {
            ask.show(title, text, url ? [{ text: "Later" }, { text: "Download", accent: true, action: () => Qt.openUrlExternally(url) }] : null)
        }
    }
    Ask { id: ask }

    Connections {
        target: Player
        function onProgress(target, position, duration) { Library.updateProgress(target, position, duration) }
        function onStopped() {
            if (win.mini) win.toggleMini()
            if (win.visibility === Window.FullScreen) win.showNormal()
        }
    }

    Component.onCompleted: {
        const files = Qt.application.arguments.slice(1).filter(a => !a.startsWith("-"))
        if (files.length) Library.open(files)
        if (Config.s.autoCheckUpdates) Prefs.checkUpdates(true)
    }
}
