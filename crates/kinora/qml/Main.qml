import QtQuick
import app.kinora

Window {
    id: win
    width: 1280; height: 760
    // A Wayland compositor only takes our size through the min/max hints, so resizes pin both.
    // 900×560 at least, unless the screen itself is smaller.
    minimumWidth: pinned.width > 0 ? pinned.width : mini ? 200 : Math.min(900, Screen.desktopAvailableWidth || 900)
    minimumHeight: pinned.height > 0 ? pinned.height : mini ? 112 : Math.min(560, Screen.desktopAvailableHeight || 560)
    maximumWidth: pinned.width > 0 ? pinned.width : 16777215
    maximumHeight: pinned.height > 0 ? pinned.height : 16777215
    title: "Kinora"
    color: Theme.bg
    // Windows: startSystemMove/Resize only work with a system menu (WS_SYSMENU), and the
    // min/max hints keep taskbar-click minimize and Win+arrow snapping. No frame is drawn.
    flags: Qt.Window | Qt.FramelessWindowHint | Qt.WindowSystemMenuHint | Qt.WindowMinimizeButtonHint
           | Qt.WindowMaximizeButtonHint | (onTop ? Qt.WindowStaysOnTopHint : 0)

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

    // With sharing on, closing keeps Kinora running for the other devices: in the tray, or minimized
    // where there is no tray. Otherwise it quits (the app no longer quits by itself on the last window).
    onClosing: close => {
        if (!Share.enabled) { Qt.quit(); return }
        close.accepted = false
        if (Player.active) Player.stop()
        if (Share.tray) win.hide()
        else win.showMinimized()
    }

    // Hidden in a tray that went away: show the window, or Kinora could not be reached.
    Connections {
        target: Share
        function onTrayChanged() { if (!Share.tray && !win.visible) win.showNormal() }
    }

    function openUrls(urls) {
        Library.open(urls.map(u => u.toString()))
    }

    // Settings opened from the player (subtitle search) show over the paused video until Back.
    Shell {
        id: shell
        anchors.fill: parent
        visible: !Player.active || settings
        dropping: drop.containsDrag
        onOpenUrl: openUrl.show()
    }

    PlayerView {
        id: player
        anchors.fill: parent
        visible: Player.active && !shell.settings
        onSettingsWanted: tab => { Player.set("pause", "yes"); shell.openSettings(tab) }
        onShortcutsWanted: shortcuts.open()
    }
    // Over video the app keeps its dark colours, whatever the theme (Theme.inPlayer).
    Binding { target: Theme; property: "inPlayer"; value: player.visible }

    DropArea {
        id: drop
        anchors.fill: parent
        onDropped: d => {
            // Subtitle files dropped on a playing video are added to it; other drops open as usual.
            const subs = d.hasUrls && d.urls.every(u => /\.(srt|ass|ssa|vtt|sub)$/i.test(u.toString()))
            if (subs) { if (Player.active) d.urls.forEach(u => Player.addSubtitle(u.toString())) }
            else if (d.hasUrls) win.openUrls(d.urls)
            else if (d.hasText) Library.open([d.text.trim()])
        }
    }

    ResizeHandles { visible: !Prefs.tiling }

    Shortcut { sequence: "Ctrl+O"; onActivated: shell.addFiles() }
    Shortcut { sequence: "Ctrl+L"; onActivated: Player.stop() }
    Shortcut { sequence: "Ctrl+U"; onActivated: openUrl.show() }
    OpenUrl { id: openUrl }
    Shortcuts { id: shortcuts }
    Shortcut {
        sequences: ["?", "Shift+?"]
        enabled: !shell.settings
        onActivated: shortcuts.opened ? shortcuts.close() : shortcuts.open()
    }

    // Torrent connecting (TorrentManager.state before "ready"): name · status, spinner, Cancel.
    Rectangle {
        visible: Torrents.active && !Torrents.playing
        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: 24 }
        width: Math.min(parent.width - 48, connecting.implicitWidth + 36); height: 52
        radius: Theme.r(26)
        color: Theme.panel; border.color: Theme.line
        Row {
            id: connecting
            anchors.centerIn: parent
            spacing: 12
            Spinner { anchors.verticalCenter: parent.verticalCenter }
            KText { text: Torrents.status; width: Math.min(implicitWidth, win.width - 220); anchors.verticalCenter: parent.verticalCenter }
            KButton { text: "Cancel"; implicitHeight: 34; onClicked: Torrents.stop() }
        }
    }
    Connections {
        target: Torrents
        function onFailed(message) { ask.show("Playback failed", message) }
    }
    // Window closed, SIGTERM or Ctrl+C: save the position and stop the torrent helper.
    Connections {
        target: Qt.application
        function onAboutToQuit() {
            if (Player.active) Player.shutdown()
            Torrents.stop()
        }
        // Mac: a Dock click on Kinora hidden by closing (sharing on) is a reopen; Qt reports it as
        // becoming active, even when it already was.
        function onStateChanged(state) {
            if (Qt.platform.os === "osx" && state === Qt.ApplicationActive && !win.visible) win.showNormal()
        }
    }

    // Settings reach mpv 300 ms after the last change.
    Timer { id: applyPrefs; interval: 300; onTriggered: Player.applyPrefs() }
    Connections {
        target: Prefs
        function onValuesChanged() { applyPrefs.restart() }
        function onUpdateChecked(title, text, url, installable) {
            const go = installable ? { text: "Install and Restart", accent: true, action: () => Prefs.installUpdate() }
                                   : { text: "Download", accent: true, action: () => Qt.openUrlExternally(url) }
            ask.show(title, text, url ? [{ text: "Later" }, go] : null)
        }
        // aboutToQuit saves the playback position first.
        function onUpdateInstalled() { Qt.quit() }
    }
    Ask { id: ask }
    PairDialog {}

    // Self-install progress.
    Rectangle {
        visible: Prefs.updateProgress >= 0
        z: 1000
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 24 }
        width: status.implicitWidth + 40; height: 40; radius: Theme.r(20)
        color: Theme.side; border.color: Theme.line
        KText {
            id: status
            anchors.centerIn: parent
            text: Prefs.updateProgress >= 1 ? "Installing the update…"
                                            : "Downloading the update… " + Math.round(Prefs.updateProgress * 100) + " %"
        }
    }

    Connections {
        target: Library
        function onRaiseWindow() {
            if (win.visibility === Window.Minimized || win.visibility === Window.Hidden) win.showNormal()
            win.raise()
            win.requestActivate()
        }
    }

    Connections {
        target: Player
        function onProgress(target, position, duration) { Library.updateProgress(target, position, duration) }
        // A paired device went away while its file played.
        function onUnreachable(device, position, queue, index) {
            ask.show(device + " is no longer reachable",
                     "Playback stopped at " + Theme.time(position) + ". Kinora keeps your place and resumes when " + device + " is back.",
                     [{ text: "Back to library" }, { text: "Try again", accent: true, action: () => Player.playQueue(queue, index) }])
        }
        function onStopped() {
            Torrents.playerStopped()
            if (win.mini) win.toggleMini()
            if (win.visibility === Window.FullScreen) win.showNormal()
        }
    }

    Component.onCompleted: {
        // The first window fits the screen (at most 90 % of it) and sits in its middle.
        const aw = Screen.desktopAvailableWidth, ah = Screen.desktopAvailableHeight
        if (aw > 0 && ah > 0) {
            width = Math.max(minimumWidth, Math.min(width, Math.round(aw * 0.9)))
            height = Math.max(minimumHeight, Math.min(height, Math.round(ah * 0.9)))
            x = Screen.virtualX + Math.round((aw - width) / 2)
            y = Screen.virtualY + Math.round((ah - height) / 2)
        }
        // `--background` (start at login with sharing on): no window until Kinora is opened again or
        // from the tray, as long as there is a tray icon to open it from.
        if (!(Qt.application.arguments.includes("--background") && Share.tray)) win.visible = true
        const files = Qt.application.arguments.slice(1).filter(a => !a.startsWith("-"))
        if (files.length) Library.open(files)
        if (Config.s.autoCheckUpdates) Prefs.checkUpdates(true)
    }

    // Screenshot run (crates/kinora/shots.sh): --shots=<test video>
    Loader {
        id: shots
        readonly property string clip: (Qt.application.arguments.find(a => a.startsWith("--shots=")) || "").slice(8)
        active: clip !== ""
        sourceComponent: Shots { target: shell; clip: shots.clip }
    }
}
