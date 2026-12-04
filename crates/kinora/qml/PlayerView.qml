import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import app.kinora
import app.kinora.video

// Port of PlayerView.swift: video, scrim with title/timeline/controls, menus, toasts, keys.
Item {
    id: view
    readonly property var win: Window.window
    readonly property bool fullscreen: win && win.visibility === Window.FullScreen
    readonly property bool mini: win && win.mini

    readonly property var tracks: JSON.parse(Player.tracks || "[]")
    readonly property var chapters: JSON.parse(Player.chapters || "[]")
    readonly property var queue: JSON.parse(Player.queue || "[]")
    property var added: ({})   // files added to the library from the menu this session
    readonly property var keymap: JSON.parse(Prefs.keymap)
    readonly property bool hasVideo: tracks.length === 0 || tracks.some(t => t.type === "video")
    readonly property bool music: !hasVideo && Player.duration > 0
    readonly property bool isLocal: /^(\/|[A-Za-z]:[\\/])/.test(Player.target)
    // A library item on a paired device ("kinora://<device id>/<item>"): that device's name.
    readonly property string streamingFrom: {
        const m = /^kinora:\/\/([^\/]+)\//.exec(Player.target)
        if (!m) return ""
        const p = JSON.parse(Share.peers).find(p => p.id === m[1])
        return p ? p.name : "another device"
    }

    // "S1E2 · Name" entries (from the library) put the code in the eyebrow.
    readonly property var code: /^(S\d+E\d+) · (.*)$/.exec(Player.name)
    readonly property string titleText: !hasVideo && Player.tagTitle ? Player.tagTitle : code ? code[2] : Player.name
    readonly property string eyebrow: code ? code[1].replace(/S(\d+)E(\d+)/, "Season $1 · Episode $2") : Player.live ? "Live" : queue.length > 1
                                      ? (Player.queueIndex + 1) + " of " + queue.length : "Now playing"

    property bool showControls: true
    property bool cursorHidden: false
    property int menusOpen: 0
    property bool upNext: false
    property real scrub: -1
    readonly property bool overBars: topHover.hovered || bottomHover.hovered || miniHover.hovered
    signal settingsWanted(string tab)
    signal shortcutsWanted()
    // The bottom-right Skip Intro / Skip Credits / Next Episode button, from (first match wins):
    // 1. chapters named like that ("Intro", "Credits"); credits become "Next Episode" when the queue goes on;
    // 2. the season's learned intro (Player.introStart/introEnd: the user skipped it in another episode);
    // 3. the last moments of an episode without a credits chapter, when a next episode is queued.
    // A post-credits scene still plays: the button only offers the jump.
    readonly property string chapterSkip: !Player.live && Player.duration > 0 && Player.chapter >= 0 && Player.chapter < chapters.length
                                          ? Player.chapterKind(chapters[Player.chapter].title || "") : ""
    readonly property bool hasNext: Player.queueIndex + 1 < queue.length
    readonly property bool learnedIntro: !Player.live && Player.introEnd > 0
                                         && Player.position >= Player.introStart - 1 && Player.position < Player.introEnd - 3
    readonly property bool creditsChapter: chapters.some(c => Player.chapterKind(c.title || "") === "credits")
    readonly property bool nearEnd: !Player.live && hasNext && !creditsChapter && Player.duration > 300
                                    && Player.duration - Player.position < Math.max(45, Player.duration * 0.025)
    readonly property string skipKind: chapterSkip || (learnedIntro ? "intro" : nearEnd ? "credits" : "")
    readonly property bool skipToNext: skipKind === "credits" && hasNext
    function skipChapter() {
        if (skipToNext) Player.next()
        else if (chapterSkip) Player.seek(Player.chapter + 1 < chapters.length ? chapters[Player.chapter + 1].time : Player.duration)
        else if (learnedIntro) Player.seek(Player.introEnd)
    }
    readonly property bool controlsVisible: showControls || Player.paused || menusOpen > 0 || adjust.opened

    onVisibleChanged: if (visible) { forceActiveFocus(); poke() } else upNext = false
    onControlsVisibleChanged: liftSubtitles()
    onHeightChanged: liftSubtitles()

    // MARK: behaviour

    function poke() {
        showControls = true
        cursorHidden = false
        hideTimer.restart()
    }

    /// Keep subtitles clear of the controls: raise them while those show.
    function liftSubtitles() {
        if (!Player.active) return
        Player.set("sub-pos", String(Math.floor(controlsVisible ? Math.max(55, 100 - 190 / height * 100) : 100)))
    }

    function flash(icon, text, progress, ms) {
        hud.icon = icon
        hud.text = text
        hud.progress = progress === undefined ? -1 : progress
        hud.shown = true
        hudTimer.interval = ms || 900
        hudTimer.restart()
    }

    function volumeIcon(v) { return v === 0 ? "volume-x" : v < 70 ? "volume-1" : "volume-2" }

    function setVolume(v) {
        v = Math.min(200, Math.max(0, v))
        if (Player.muted) Player.set("mute", "no")
        Player.set("volume", String(v))
        return v
    }

    function setSpeed(s) {
        Player.set("speed", String(s))
        flash("gauge", s + "×")
    }

    function takeScreenshot() {
        const path = Player.screenshot(Player.name, Qt.formatDateTime(new Date(), "yyyy-MM-dd HH.mm.ss"))
        if (path) flash("camera", "Saved to Pictures/Kinora")
        else flash("triangle-alert", "Screenshot failed")
    }

    function toggleFullscreen() { win.toggleFullscreen() }

    function showMenu(items, parentItem) {
        const m = menuC.createObject(view, { items: items })
        menusOpen++
        m.closed.connect(() => {
            menusOpen--
            view.forceActiveFocus()
            Qt.callLater(() => m.destroy())
        })
        if (parentItem) {   // above the button
            m.parent = parentItem
            m.y = Qt.binding(() => -m.height - 8)
            m.open()
        } else {
            m.popup()
        }
    }

    // Movie name, "Show S01E02" for episodes, else the queue entry's name (SubtitleSearchSheet.onAppear).
    function subtitleQuery() {
        const t = JSON.parse(Library.titles).find(t => t.items.some(i => i.path === Player.target))
        if (!t) return Player.name
        const item = t.items.find(i => i.path === Player.target)
        return t.kind === "series" && item.code ? t.name + " " + item.code.replace("S", "S0").replace("E", "E0") : t.name
    }

    function trackLabel(t) { return [t.title || "", t.lang || ""].filter(s => s).join(" · ") || "Track " + t.id }

    function trackItems(type, withOff) {
        const list = tracks.filter(t => t.type === type)
        const prop = type === "sub" ? "sid" : "aid"
        const items = []
        if (withOff) items.push({ text: "Off", checked: !list.some(t => t.selected), action: () => Player.set("sid", "no") })
        for (const t of list)
            items.push({ text: trackLabel(t), checked: !!t.selected, action: () => Player.set(prop, String(t.id)) })
        if (!list.length && !withOff) items.push({ text: "No tracks", enabled: false })
        items.push({ separator: true })
        if (type === "sub") {
            items.push({ text: "Add Subtitle File…", action: () => subDialog.open() })
            items.push({ text: "Search Online…", action: () => subSearch.show(subtitleQuery()) })
        }
        const delay = type === "sub" ? "sub-delay" : "audio-delay"
        const shift = d => () => {
            const v = Math.round(((parseFloat(Player.get(delay)) || 0) + d) * 10) / 10
            Player.set(delay, String(v))
            flash(type === "sub" ? "captions" : "audio-lines", (v > 0 ? "+" : "") + v.toFixed(1) + " s")
        }
        items.push({ text: "Delay", items: [-1, -0.1, 0.1, 1].map(d => ({ text: (d > 0 ? "+" : "") + d.toFixed(1) + " s", action: shift(d) }))
                                       .concat([{ text: "Reset", action: () => Player.set(delay, "0") }]) })
        return items
    }

    function speedItems(values) {
        return values.map(s => ({ text: s + "×", checked: Math.abs(Player.speed - s) < 0.001, action: () => setSpeed(s) }))
    }

    function chapterItems() {
        return chapters.map((c, i) => ({ text: Theme.time(c.time) + "  " + chapterTitle(i), action: () => Player.seek(c.time) }))
    }

    function chapterTitle(i) { return i >= 0 && i < chapters.length ? (chapters[i].title || "Chapter " + (i + 1)) : "" }
    function chapterLabel(i) {
        if (i < 0 || i >= chapters.length) return ""
        return chapters[i].title ? "Chapter " + (i + 1) + " · " + chapters[i].title : "Chapter " + (i + 1)
    }

    /// Right-click menu, built from the current state each time.
    function contextItems() {
        const skip = [["Back 10 s", -10], ["Forward 10 s", 10], ["Back 30 s", -30], ["Forward 30 s", 30],
                      ["Back 1 min", -60], ["Forward 1 min", 60]].map(([t, d]) => ({ text: t, action: () => Player.seekBy(d) }))
        if (queue.length > 1) skip.push({ separator: true }, { text: "Next", action: () => Player.next() },
                                        { text: "Previous", action: () => Player.previous() })
        const aspect = [["Default", "-1"], ["16:9", "16:9"], ["4:3", "4:3"], ["21:9", "21:9"], ["1:1", "1:1"]]
            .map(([n, v]) => ({ text: n, action: () => { Player.set("panscan", "0"); Player.set("video-aspect-override", v) } }))
        aspect.push({ text: "Fill Window (Crop)", action: () => { Player.set("video-aspect-override", "-1"); Player.set("panscan", "1") } })
        const items = [{ text: Player.paused ? "Play" : "Pause", action: () => Player.togglePause() },
                       { text: "Skip", items: skip }]
        if (chapters.length) items.push({ text: "Chapters", items: chapterItems() })
        items.push({ text: "Speed", items: speedItems([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]) },
                   { separator: true },
                   { text: "Subtitles", items: trackItems("sub", true) },
                   { text: "Audio", items: trackItems("audio", false) },
                   { text: "Video", items: [
                       { text: "Aspect Ratio", items: aspect },
                       { text: "Rotate 90°", action: () => Player.set("video-rotate", String(((parseInt(Player.get("video-rotate")) || 0) + 90) % 360)) },
                       { text: "Deinterlace", checked: Player.get("deinterlace") === "yes", action: () => Player.command(["cycle", "deinterlace"]) }] },
                   { separator: true },
                   { text: "Loop Video", checked: Player.get("loop-file") !== "no", action: () => Player.command(["cycle-values", "loop-file", "inf", "no"]) },
                   { text: "A–B Loop (press to set A, B, clear)", action: () => Player.command(["ab-loop"]) },
                   { text: mini ? "Exit Mini Player" : "Mini Player", action: () => win.toggleMini() },
                   { text: "Always on Top", checked: win.onTop, enabled: !win.wayland, action: () => win.onTop = !win.onTop },
                   { separator: true })
        const pluginItems = JSON.parse(Player.pluginMenu || "[]").map(p => p.checked === null
            ? { text: p.label, action: () => Player.command(["script-message", p.id]) }
            : { text: p.label, checked: p.checked, action: () => Player.command(["script-message", p.id]) })
        if (pluginItems.length) items.push({ text: "Plugins", items: pluginItems }, { separator: true })
        items.push({ text: "Screenshot", action: takeScreenshot })
        if (isLocal) items.push({ text: "Show in Folder", action: () => Player.showInFolder() })
        // A file opened without being in the library can be kept on purpose.
        const cur = queue[Player.queueIndex]
        if (isLocal && cur && !cur.library && !view.added[cur.target])
            items.push({ text: "Add to Library", action: () => { Library.add([cur.target]); const a = view.added; a[cur.target] = true; view.added = a } })
        items.push({ text: "Fullscreen", action: toggleFullscreen },
                   { separator: true },
                   { text: "Back to Library", action: () => Player.stop() })
        return items
    }

    /// Plugins (mpv scripts) register their own key bindings: pass keys Kinora does not use on to
    /// them, named as mpv names them ("x", "Ctrl+x", "Shift+LEFT", "F5"). On a Mac, Command is mpv's Meta.
    function pluginKey(e) {
        if (!Player.plugins) return
        const named = { [Qt.Key_Left]: "LEFT", [Qt.Key_Right]: "RIGHT", [Qt.Key_Up]: "UP", [Qt.Key_Down]: "DOWN",
                        [Qt.Key_Space]: "SPACE", [Qt.Key_Return]: "ENTER", [Qt.Key_Enter]: "KP_ENTER",
                        [Qt.Key_Escape]: "ESC", [Qt.Key_Tab]: "TAB", [Qt.Key_Backspace]: "BS", [Qt.Key_Delete]: "DEL",
                        [Qt.Key_Insert]: "INS", [Qt.Key_Home]: "HOME", [Qt.Key_End]: "END",
                        [Qt.Key_PageUp]: "PGUP", [Qt.Key_PageDown]: "PGDWN" }
        const m = e.modifiers
        // With Ctrl, Alt or Command the text is a control or special character: use the key itself.
        const chord = m & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier)
        let name = named[e.key], shift = true
        if (!name && e.key >= Qt.Key_F1 && e.key <= Qt.Key_F24) name = "F" + (e.key - Qt.Key_F1 + 1)
        else if (!name && chord && e.key >= 0x21 && e.key < 0x7f) name = String.fromCharCode(e.key).toLowerCase()
        else if (!name && e.text.length === 1 && e.text.trim() !== "") { name = e.text; shift = false }   // "A" already says Shift
        if (!name) return
        const mac = Qt.platform.os === "osx"
        let mods = ""
        if (m & Qt.ControlModifier) mods += mac ? "Meta+" : "Ctrl+"
        if (m & Qt.MetaModifier) mods += mac ? "Ctrl+" : "Meta+"
        if (m & Qt.AltModifier) mods += "Alt+"
        if (shift && (m & Qt.ShiftModifier)) mods += "Shift+"
        Player.command(["keypress", mods + name])
    }

    Keys.onPressed: e => {
        if (e.modifiers & Qt.ControlModifier) {   // the Mac app's Command shortcuts
            const alt = e.modifiers & Qt.AltModifier
            if (e.key === Qt.Key_Left) Player.seekBy(-10)
            else if (e.key === Qt.Key_Right) Player.seekBy(10)
            else if (e.key === Qt.Key_BracketRight) setSpeed(Math.min(4, Player.speed + 0.25))
            else if (e.key === Qt.Key_BracketLeft) setSpeed(Math.max(0.25, Player.speed - 0.25))
            else if (e.key === Qt.Key_0) setSpeed(1)
            else if (e.key === Qt.Key_M && alt) win.toggleMini()
            else if (e.key === Qt.Key_L) Player.stop()
            else { pluginKey(e); return }
            e.accepted = true
            return
        }
        poke()
        if (e.text === "?") {   // also caught by Main's Shortcut; some keymaps deliver it here instead
            e.accepted = true
            shortcutsWanted()
            return
        }
        if (skipKind && !mini && (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)) {
            e.accepted = true
            skipChapter()
            return
        }
        const action = keymap[Theme.keyName(e)]
        if (!action) {
            pluginKey(e)
            return
        }
        e.accepted = true
        const long = e.modifiers & Qt.ShiftModifier
        const n = long ? Prefs.seekLongStep : Prefs.seekStep
        switch (action) {
        case "playPause": flash(Player.paused ? "play" : "pause", Player.paused ? "Playing" : "Paused"); Player.togglePause(); break
        case "seekBack": Player.seekBy(-n); flash("rotate-ccw", n + " s"); break
        case "seekForward": Player.seekBy(n); flash("rotate-cw", n + " s"); break
        case "volumeUp": case "volumeDown": {
            const v = Math.min(200, Math.max(0, Player.volume + (action === "volumeUp" ? 1 : -1) * Prefs.volumeStep))
            Player.set("volume", String(v))
            flash(volumeIcon(v), Math.round(v) + "%", v / 200)
            break
        }
        case "back": if (fullscreen) toggleFullscreen(); else Player.stop(); break
        case "fullscreen": toggleFullscreen(); break
        case "mute": {
            const m = !Player.muted   // the state after this toggle (the command is asynchronous)
            Player.command(["cycle", "mute"])
            flash(m ? "volume-x" : "volume-2", m ? "Muted" : "Sound on")
            break
        }
        case "next": Player.next(); break
        case "queue": if (queue.length > 1) upNext = !upNext; break
        case "frameStep": Player.command(["frame-step"]); break
        case "frameBackStep": Player.command(["frame-back-step"]); break
        case "slower": setSpeed(Math.max(0.25, Player.speed - 0.25)); break
        case "faster": setSpeed(Math.min(4, Player.speed + 0.25)); break
        case "screenshot": if (hasVideo) takeScreenshot(); break
        }
    }

    Timer {
        id: hideTimer
        interval: Prefs.hideDelay * 1000
        onTriggered: {
            if (view.overBars) return   // never hide under the pointer
            view.showControls = false
            if (!Player.paused) view.cursorHidden = true
        }
    }
    Timer { id: hudTimer; interval: 900; onTriggered: hud.shown = false }
    Timer { id: clickTimer; interval: Qt.styleHints.mouseDoubleClickInterval; onTriggered: { Player.togglePause(); view.poke() } }

    Component { id: menuC; KMenu {} }
    SubtitleSearch { id: subSearch; onSettingsWanted: view.settingsWanted("Subtitles") }

    FileDialog {
        id: subDialog
        title: "Add Subtitle File"
        nameFilters: ["Subtitles (*.srt *.ass *.ssa *.vtt *.sub)"]
        onAccepted: Player.addSubtitle(selectedFile.toString())
    }

    Connections {
        target: Player
        function onActiveChanged() { if (Player.active) { view.poke(); view.liftSubtitles() } }
        function onToast(text, icon) { view.flash(icon, text, -1, 2500) }   // plugin notices are read, not glanced at
    }

    // MARK: video and surface

    // Any pointer movement, also over the controls. Qt re-sends hover every frame, so compare positions.
    HoverHandler {
        property point last
        onPointChanged: {
            if (point.position.x === last.x && point.position.y === last.y) return
            last = point.position
            view.poke()
        }
    }

    Rectangle { anchors.fill: parent; color: "black" }

    MpvItem {
        anchors.fill: parent
        handle: Player.handle
        onReadyChanged: if (ready) Player.videoReady()
        // Window not shown (minimized, another X11 workspace): Qt draws nothing and mpv would wait
        // for each frame, so playback stalls. Switch the picture off until it is back; the sound plays on.
        // The video track comes from the observed track list: no mpv call that waits here.
        property string hiddenVid: ""
        onExposedChanged: {
            if (!exposed && Player.active && hiddenVid === "") {
                const v = JSON.parse(Player.tracks || "[]").find(t => t.type === "video" && t.selected)
                hiddenVid = v ? String(v.id) : "auto"
                Player.set("vid", "no")
            } else if (exposed && hiddenVid !== "") {
                Player.set("vid", hiddenVid)
                hiddenVid = ""
            }
        }
    }
    // Opening a file or stream, or waiting for the network: a spinner in the middle (a live channel can take a while).
    Spinner { visible: Player.waiting; anchors.centerIn: parent; size: 44; opacity: 0.8 }

    MusicBackdrop { anchors.fill: parent; visible: view.music; compact: view.mini }

    MouseArea {
        id: surface
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: view.cursorHidden ? Qt.BlankCursor : Qt.ArrowCursor
        onClicked: e => {
            if (e.button === Qt.RightButton) view.showMenu(view.contextItems())
            else clickTimer.restart()
        }
        onDoubleClicked: e => {
            if (e.button !== Qt.LeftButton) return
            clickTimer.stop()
            view.toggleFullscreen()
        }
        // Up/down changes volume, left/right seeks.
        onWheel: w => {
            if (Math.abs(w.angleDelta.y) >= Math.abs(w.angleDelta.x)) {
                const dy = w.pixelDelta.y !== 0 ? w.pixelDelta.y * 0.4 : w.angleDelta.y / 120 * 3
                const v = view.setVolume(Player.volume + dy)
                view.flash(view.volumeIcon(v), Math.round(v) + "%", v / 200)
            } else if (Math.abs(w.angleDelta.x) > 2) {
                Player.seekBy(w.angleDelta.x > 0 ? -2 : 2)
            }
        }
        DragHandler { target: null; onActiveChanged: if (active) { clickTimer.stop(); view.win.startSystemMove() } }
    }

    // MARK: scrims

    Rectangle {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 130
        opacity: view.controlsVisible && !view.mini ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 250 } }
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.6) }
            GradientStop { position: 1; color: "transparent" }
        }
    }
    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: view.mini ? 90 : 300
        opacity: view.controlsVisible ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 250 } }
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 0.55; color: Qt.rgba(0.043, 0.078, 0.106, 0.72) }
            GradientStop { position: 1; color: Qt.rgba(0.043, 0.078, 0.106, 0.94) }
        }
    }

    // MARK: top bar

    Item {
        id: topBar
        visible: !view.mini
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18; leftMargin: 24; rightMargin: 24 }
        height: 44
        opacity: view.controlsVisible ? 1 : 0
        enabled: opacity > 0.5
        Behavior on opacity { NumberAnimation { duration: 250 } }
        HoverHandler { id: topHover }
        IconButton {
            iconName: "chevron-left"; size: 44; iconScale: 0.55
            tip: "Back to library (Esc)"
            onClicked: Player.stop()
        }
        // Torrent download progress (PlayerView.topBar).
        Rectangle {
            visible: Torrents.playing
            x: 56; anchors.verticalCenter: parent.verticalCenter
            width: badge.implicitWidth + 28; height: 36
            radius: 18
            color: Qt.rgba(0, 0, 0, 0.45)
            Row {
                id: badge
                anchors.centerIn: parent
                spacing: 8
                Icon { name: "circle-arrow-down"; size: 16; anchors.verticalCenter: parent.verticalCenter }
                KText { text: Torrents.badge; font.pixelSize: 13; font.features: ({ "tnum": 1 }); anchors.verticalCenter: parent.verticalCenter }
            }
        }
        Rectangle {
            visible: view.streamingFrom !== ""
            anchors { right: winButtons.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            width: streaming.implicitWidth + 28; height: 36
            radius: 18
            color: Qt.rgba(0, 0, 0, 0.45)
            Row {
                id: streaming
                anchors.centerIn: parent
                spacing: 8
                Icon { name: "monitor"; size: 16; anchors.verticalCenter: parent.verticalCenter }
                KText { text: "Streaming from " + view.streamingFrom; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
            }
        }
        WindowButtons {
            id: winButtons
            // Same row as the back button, at the opposite end.
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            fullscreenButton: true
            onFullscreenClicked: view.toggleFullscreen()
        }
    }

    // MARK: bottom: title, timeline, controls

    MouseArea { anchors.fill: bottom; visible: bottom.visible; enabled: bottom.enabled }   // clicks between buttons do nothing
    Column {
        id: bottom
        visible: !view.mini
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 32; rightMargin: 32; bottomMargin: 22 }
        spacing: 10
        opacity: view.controlsVisible ? 1 : 0
        enabled: opacity > 0.5
        Behavior on opacity { NumberAnimation { duration: 250 } }
        HoverHandler { id: bottomHover }

        Row {
            spacing: 10
            width: parent.width
            KText {
                text: view.eyebrow.toUpperCase()
                color: Theme.accent
                font.pixelSize: Theme.small; font.weight: Font.Bold; font.letterSpacing: 1.6
            }
            KText {
                text: Player.mediaInfo
                visible: text !== ""
                color: Theme.muted
                font.pixelSize: Theme.small; font.weight: Font.DemiBold; font.letterSpacing: 0.6
            }
        }
        Text {
            width: parent.width
            text: view.titleText
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.display; font.pixelSize: Theme.title; font.weight: Font.ExtraBold
        }

        Item {
            width: parent.width; height: 28
            ScrubBar {
                id: timeline
                visible: Player.duration > 0
                anchors.fill: parent
                to: Math.max(Player.duration, 1)
                value: view.scrub >= 0 ? view.scrub : Player.position
                marks: view.chapters.slice(1).map(c => c.time)
                preview: true
                fill: Theme.accent
                thumb: view.hasVideo && Player.thumb > 0 ? "image://thumbs/" + Player.thumb : ""
                onHoveredAt: t => { if (view.hasVideo && !Player.live) Player.requestThumb(t) }
                onMoved: t => view.scrub = t
                onCommitted: t => { Player.seek(t); view.scrub = -1 }
            }
            Row {   // live streams and files still opening
                visible: Player.duration <= 0
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Rectangle { width: 8; height: 8; radius: 4; color: Theme.danger; anchors.verticalCenter: parent.verticalCenter }
                KText {
                    text: Player.live ? "LIVE" : "Loading…"
                    font.pixelSize: Theme.small; font.weight: Font.Bold; font.letterSpacing: 1.2
                    anchors.verticalCenter: parent.verticalCenter
                }
                KText {
                    text: Theme.time(Player.position)
                    color: Theme.muted
                    font.features: { "tnum": 1 }
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }

        Item {
            width: parent.width; height: 48
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                IconButton {
                    iconName: Player.paused ? "play" : "pause"
                    size: 44; iconScale: 0.5
                    tip: Player.paused ? "Play (Space)" : "Pause (Space)"
                    onClicked: Player.togglePause()
                }
                Item { width: 6; height: 1 }
                SkipButton { back: true }
                SkipButton { back: false }
                Item { width: 6; height: 1 }
                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    iconName: Player.muted ? "volume-x" : view.volumeIcon(Player.volume)
                    tip: "Mute (M)"
                    onClicked: Player.command(["cycle", "mute"])
                }
                ScrubBar {
                    width: 96
                    anchors.verticalCenter: parent.verticalCenter
                    to: 200
                    value: Player.muted ? 0 : Player.volume
                    onMoved: v => view.setVolume(v)
                }
                Item { width: 14; height: 1 }
                KText {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Player.duration > 0
                    text: Theme.time(view.scrub >= 0 ? view.scrub : Player.position) + "  /  " + Theme.time(Player.duration)
                    font.features: { "tnum": 1 }
                    font.weight: Font.Medium
                }
            }
            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 2
                KText {   // only when there is room next to all the buttons
                    anchors.verticalCenter: parent.verticalCenter
                    visible: text !== "" && view.width >= 1100
                    width: Math.min(implicitWidth, 220)
                    text: view.chapterLabel(Player.chapter)
                    color: Theme.muted
                    rightPadding: 10
                }
                AbstractButton {
                    id: speedBtn
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: 56; implicitHeight: 40
                    hoverEnabled: true
                    focusPolicy: Qt.NoFocus
                    background: Rectangle { radius: 20; color: speedBtn.hovered ? Theme.hover : "transparent" }
                    contentItem: KText {
                        text: Player.speed + "×"
                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                    }
                    ToolTip.visible: hovered; ToolTip.delay: 600; ToolTip.text: "Speed"
                    onClicked: view.showMenu(view.speedItems([0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]), speedBtn)
                }
                IconButton {
                    id: subBtn
                    visible: view.hasVideo
                    iconName: "captions"; tip: "Subtitles"
                    onClicked: view.showMenu(view.trackItems("sub", true), subBtn)
                }
                IconButton {
                    id: audioBtn
                    iconName: "audio-lines"; tip: "Audio"
                    onClicked: view.showMenu(view.trackItems("audio", false), audioBtn)
                }
                IconButton {
                    id: chapBtn
                    visible: view.chapters.length > 0
                    iconName: "list"; tip: "Chapters"
                    onClicked: view.showMenu(view.chapterItems(), chapBtn)
                }
                IconButton {
                    id: adjustBtn
                    iconName: "sliders-horizontal"; tip: "Picture and sound"
                    onClicked: adjust.opened ? adjust.close() : adjust.open()
                }
                IconButton {
                    visible: view.queue.length > 1
                    iconName: "list-video"; tip: "Up next (P)"
                    onClicked: view.upNext = !view.upNext
                }
                IconButton {
                    visible: view.hasVideo
                    iconName: "camera"; tip: "Screenshot (S)"
                    onClicked: view.takeScreenshot()
                }
                IconButton {
                    visible: view.queue.length > 1
                    enabled: Player.queueIndex > 0
                    iconName: "skip-back"; tip: "Previous"
                    onClicked: Player.previous()
                }
                IconButton {
                    visible: view.queue.length > 1
                    enabled: Player.queueIndex + 1 < view.queue.length
                    iconName: "skip-forward"; tip: "Next (N)"
                    onClicked: Player.next()
                }
                IconButton {
                    iconName: view.fullscreen ? "minimize" : "maximize"; tip: "Full screen (F)"
                    onClicked: view.toggleFullscreen()
                }
            }
        }
    }

    component SkipButton: IconButton {
        property bool back
        anchors.verticalCenter: parent.verticalCenter
        iconName: back ? "rotate-ccw" : "rotate-cw"
        iconScale: 0.6
        tip: (back ? "Back " : "Forward ") + Prefs.seekStep + " s"
        onClicked: Player.seekBy(back ? -Prefs.seekStep : Prefs.seekStep)
        Text {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: 1
            text: Prefs.seekStep
            textFormat: Text.PlainText
            color: Theme.text
            font.family: Theme.ui; font.pixelSize: 8; font.weight: Font.Bold
        }
    }

    // MARK: mini player controls

    Rectangle {
        visible: view.mini
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 8 }
        height: 44; radius: 22
        color: Theme.panel
        opacity: view.controlsVisible ? 1 : 0
        enabled: opacity > 0.5
        Behavior on opacity { NumberAnimation { duration: 250 } }
        HoverHandler { id: miniHover }
        Row {
            anchors { fill: parent; leftMargin: 4; rightMargin: 4 }
            spacing: 6
            IconButton { iconName: Player.paused ? "play" : "pause"; size: 36; anchors.verticalCenter: parent.verticalCenter; onClicked: Player.togglePause() }
            ScrubBar {
                width: parent.width - 2 * 36 - 2 * 6
                anchors.verticalCenter: parent.verticalCenter
                to: Math.max(Player.duration, 1)
                value: view.scrub >= 0 ? view.scrub : Player.position
                onMoved: t => view.scrub = t
                onCommitted: t => { Player.seek(t); view.scrub = -1 }
            }
            IconButton { iconName: "picture-in-picture-2"; size: 36; tip: "Exit mini player"; anchors.verticalCenter: parent.verticalCenter; onClicked: view.win.toggleMini() }
        }
    }

    // MARK: skip intro / credits

    KButton {
        id: skipPill
        readonly property bool shown: view.skipKind !== "" && !view.mini
        visible: opacity > 0
        opacity: shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        anchors { right: parent.right; rightMargin: 32 }
        y: parent.height - height - (view.controlsVisible && !view.mini ? 112 : 40)   // level with the title line, right side
        Behavior on y { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        implicitHeight: 44
        iconName: view.skipToNext ? "skip-forward" : "chevron-right"
        text: view.skipKind === "intro" ? "Skip Intro" : view.skipToNext ? "Next Episode" : "Skip Credits"
        background: Rectangle {
            radius: height / 2
            color: skipPill.hovered ? Qt.rgba(1, 1, 1, 0.24) : Theme.panel
            border.color: Qt.rgba(1, 1, 1, 0.28)
            Behavior on color { ColorAnimation { duration: 120 } }
        }
        ToolTip.visible: hovered; ToolTip.delay: 600; ToolTip.text: "Return"
        onClicked: view.skipChapter()
    }

    // MARK: resume toast

    Rectangle {
        id: resume
        property real remaining: 1
        visible: Player.resumeOffer > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - height - (view.controlsVisible && !view.mini ? 200 : 40)
        Behavior on y { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        width: resumeRow.implicitWidth + 28; height: 48; radius: 24
        color: Theme.panel
        border.color: Theme.line
        onVisibleChanged: if (visible) countdown.restart()
        NumberAnimation {
            id: countdown
            target: resume; property: "remaining"; from: 1; to: 0; duration: 5000
            onFinished: Player.resumeOffer = 0
        }
        Row {
            id: resumeRow
            anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
            spacing: 12
            Canvas {   // 5 s countdown ring
                width: 24; height: 24
                anchors.verticalCenter: parent.verticalCenter
                property real remaining: resume.remaining
                onRemainingChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d")
                    c.reset()
                    c.lineWidth = 3
                    c.lineCap = "round"
                    c.strokeStyle = "rgba(255,255,255,0.25)"
                    c.beginPath(); c.arc(12, 12, 10, 0, 2 * Math.PI); c.stroke()
                    c.strokeStyle = "#f2f5f7"
                    c.beginPath(); c.arc(12, 12, 10, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * remaining); c.stroke()
                }
            }
            KText {
                anchors.verticalCenter: parent.verticalCenter
                text: "Resumed at " + Theme.time(Player.resumeOffer)
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
            KButton {
                anchors.verticalCenter: parent.verticalCenter
                text: "Start Over"
                implicitHeight: 34
                onClicked: { Player.seek(0); Player.resumeOffer = 0 }
            }
        }
    }

    // MARK: Up Next

    UpNext {
        visible: view.upNext && view.queue.length > 1 && !view.mini
        anchors { right: parent.right; top: parent.top; rightMargin: 20; topMargin: view.fullscreen ? 56 : 80 }
        height: Math.min(implicitHeight, 460, parent.height - 80 - 220)
        queue: view.queue
        onCloseRequested: view.upNext = false
    }

    // MARK: picture and sound

    AdjustPanel {
        id: adjust
        hasVideo: view.hasVideo
        parent: view
        x: view.width - width - 32
        y: view.height - height - 110
        onClosed: view.forceActiveFocus()
    }

    // MARK: HUD

    Rectangle {
        id: hud
        property string icon
        property string text
        property real progress: -1
        property bool shown: false
        anchors.centerIn: parent
        width: hudRow.implicitWidth + 52; height: 64; radius: 32
        color: Theme.panel
        opacity: shown ? 1 : 0
        scale: shown ? 1 : 0.85
        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
        Row {
            id: hudRow
            anchors.centerIn: parent
            spacing: 14
            Icon { name: hud.icon; size: 26; anchors.verticalCenter: parent.verticalCenter }
            KText {
                text: hud.text
                font.pixelSize: 20; font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
                anchors.verticalCenter: parent.verticalCenter
            }
            Rectangle {
                visible: hud.progress >= 0
                width: 90; height: 6; radius: 3
                color: Qt.rgba(1, 1, 1, 0.3)
                anchors.verticalCenter: parent.verticalCenter
                Rectangle { width: 90 * Math.max(0, Math.min(1, hud.progress)); height: 6; radius: 3; color: Theme.text }
            }
        }
    }
}
