import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import app.kinora

// Settings (SettingsView.swift): the tab chosen in the sidebar. Every change is saved at once.
Flickable {
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    id: page
    property var shell
    property string tab

    contentHeight: column.height + 60
    clip: true
    ScrollBar.vertical: ScrollBar {}
    onTabChanged: {
        contentY = 0; recording = ""
        if (tab === "Subtitles" && osPass === null) osPass = Prefs.osPassword()
        if (tab === "Plugins" && store === null && !storeLoading) { storeLoading = true; Prefs.storeLoad() }
        if (tab === "Sharing") { Share.lookAround(); Share.refresh(); lookedLong = false; looking.restart() }
    }
    Component.onCompleted: tabChanged()

    property string recording: ""        // action id waiting for a key (Shortcuts)
    property var osPass: null            // OpenSubtitles password, read from the keyring when needed
    // "Check and save" results per service: { busy, ok, text }.
    property var keyStatus: ({})
    function setStatus(service, st) { const k = Object.assign({}, keyStatus); k[service] = st; keyStatus = k }
    Connections {
        target: Prefs
        function onKeyChecked(service, ok, message) {
            page.setStatus(service, { busy: false, ok: ok, text: message })
            if (ok && service === "tmdb") Library.enrich()
        }
    }
    // Under a key's fields: Check and Save with its result, and where to get a key on the right.
    component CheckLine: Actions {
        id: cl
        property string service
        property string linkText
        property string linkUrl
        signal check()
        readonly property var st: page.keyStatus[service] || {}
        side: Link { visible: cl.linkUrl !== ""; text: cl.linkText; url: cl.linkUrl }
        Btn {
            text: "Check and Save"
            enabled: !cl.st.busy
            onClicked: { page.setStatus(cl.service, { busy: true }); cl.check() }
        }
        KText {
            height: 32; verticalAlignment: Text.AlignVCenter
            text: cl.st.busy ? "Checking…" : (cl.st.text || "")
            color: cl.st.busy ? Theme.muted : cl.st.ok ? Theme.good : Theme.danger
            font.pixelSize: 13
            width: Math.min(implicitWidth, cl.width - 200); elide: Text.ElideRight
        }
    }
    property var plugins: JSON.parse(Prefs.pluginList())
    property string pluginNote: ""
    // New and turned-on plugins load at once; mpv cannot unload or reload a script, so turning one off
    // or replacing a loaded one waits for a restart.
    function reloadPlugins() {
        plugins = JSON.parse(Prefs.pluginList())
        if (Player.loadPlugins()) pluginNote = "Restart Kinora for changes to take effect."
    }
    function removePlugin(p) {
        const error = Prefs.removePlugin(p.name)
        if (error) { pluginNote = error; return }
        pluginNote = ""
        reloadPlugins()   // a running plugin keeps running until a restart: this says so
        if (pluginNote === "") pluginNote = "Removed " + p.title + "."
    }
    function installPlugin(url) {
        const r = JSON.parse(Prefs.installPlugin(url))
        pluginNote = r.error || installed(r.name)
    }
    /// After a plugin was copied in: loads it and says what happened.
    function installed(name) {
        const old = plugins.find(p => p.name === name && p.enabled)   // loaded: keeps its old code until a restart
        reloadPlugins()
        const now = plugins.find(p => p.name === name)
        return old ? "Restart Kinora to use the new version of " + old.title + "."
                   : "Installed " + (now ? now.title : name) + "."
    }
    // The plugin store: its catalogue (null until loaded), the plugins being installed (name → true),
    // what happened to each (name → {text, error}), and why the catalogue did not load.
    property var store: null
    property bool storeLoading: false
    property var storeBusy: ({})
    property var storeResult: ({})
    property string storeNote: ""
    function setStore(prop, name, value) { const m = Object.assign({}, page[prop]); m[name] = value; page[prop] = m }
    function storeGet(name) {
        setStore("storeBusy", name, true)
        setStore("storeResult", name, null)
        Prefs.storeInstall(name)
    }
    Connections {
        target: Prefs
        function onStoreLoaded(list, error) {
            page.storeLoading = false
            page.store = error ? null : JSON.parse(list)
            page.storeNote = error ? "Could not load the plugin store: " + error : ""
        }
        function onStoreInstalled(name, error) {
            page.setStore("storeBusy", name, false)
            const said = error || page.installed(name)
            // The button already says Installed; only errors and "restart" notes are shown.
            page.setStore("storeResult", name, said.indexOf("Installed") === 0 ? null : { text: said, error: !!error })
        }
    }
    property string confirm: ""          // Library maintenance result
    // Sharing: its options, the device lists, and whether 15 s of looking found nobody.
    readonly property var shareOpts: JSON.parse(Share.options)
    readonly property var nearby: JSON.parse(Share.nearby)
    readonly property var paired: JSON.parse(Share.peers)
    property bool lookedLong: false
    Timer { id: looking; interval: 15000; onTriggered: page.lookedLong = true }

    // ---- building blocks ----
    component Section: Column {
        id: sec
        property string title
        property string footer
        default property alias rows: box.data
        width: parent.width
        spacing: 8
        KText { visible: sec.title !== ""; leftPadding: 4; text: sec.title; color: Theme.dim
                font.pixelSize: 11; font.weight: Font.DemiBold; font.letterSpacing: 0.9; font.capitalization: Font.AllUppercase }
        Rectangle {
            width: parent.width; height: box.height
            radius: Theme.r(12)
            color: Theme.card
            border.width: Theme.st.outline; border.color: Theme.line   // a style's outline (KStyle.outline)
            Column { id: box; x: 16; width: parent.width - 32 }
        }
        KText { visible: sec.footer !== ""; leftPadding: 4; rightPadding: 4; width: parent.width; text: sec.footer; color: Theme.dim; font.pixelSize: 13; wrapMode: Text.Wrap }
    }
    // A thin line above every row of a box but the first.
    component Divider: Rectangle {
        visible: parent.y > 0
        width: parent.width; height: 1
        color: Theme.alpha(Theme.ink, 0.07)
    }
    // One setting: its name (and a smaller line under it) on the left, its control on the right.
    component Line: Item {
        id: line
        property string label
        property string sub
        default property alias control: slot.data
        width: parent.width; height: sub !== "" ? 62 : 50
        opacity: enabled ? 1 : 0.4
        Divider {}
        Column {
            width: parent.width - slot.width - 24
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            KText { width: parent.width; text: line.label; elide: Text.ElideRight }
            KText { visible: line.sub !== ""; width: parent.width; text: line.sub; color: Theme.dim; font.pixelSize: 12; elide: Text.ElideMiddle }
        }
        Row { id: slot; anchors { right: parent.right; verticalCenter: parent.verticalCenter } spacing: 8 }
    }
    // Buttons for a box, side by side from the left (they wrap when narrow); `side` sits on the right.
    component Actions: Item {
        id: acts
        default property alias items: flow.data
        property alias side: sideSlot.data
        width: parent.width; height: flow.height + 24
        Divider {}
        Flow { id: flow; y: 12; width: parent.width - sideSlot.width - (sideSlot.width > 0 ? 16 : 0); spacing: 8 }
        Item {
            id: sideSlot
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: childrenRect.width; height: childrenRect.height
        }
    }
    // The settings page's buttons: a little smaller than elsewhere.
    component Btn: KButton { implicitHeight: 32 }
    // A web link in the accent colour.
    component Link: Row {
        id: lk
        property string text
        property string url
        spacing: 5
        KText { text: lk.text; color: Theme.accent; font.pixelSize: 13 }
        Icon { name: "external-link"; size: 13; tint: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: Qt.openUrlExternally(lk.url) }
    }
    // Text in a box (an empty list, a result).
    component Note: KText {
        width: parent.width; topPadding: 14; bottomPadding: 14; color: Theme.muted; font.pixelSize: 13; wrapMode: Text.Wrap
        Divider {}
    }
    component Switch_: AbstractButton {
        id: sw
        property string key
        property bool share: false   // a sharing option (Share.options) instead of a setting
        checked: share ? !!page.shareOpts[key] : !!Config.s[key]
        implicitWidth: 42; implicitHeight: 24
        onClicked: share ? Share.setOption(key, JSON.stringify(!checked)) : Config.set(key, !Config.s[key])
        background: Rectangle {
            radius: Theme.r(12)
            color: sw.checked ? Theme.accent : Theme.alpha(Theme.ink, 0.2)
            Rectangle { y: 3; x: sw.checked ? 21 : 3; width: 18; height: 18; radius: Theme.r(9); color: Theme.knob(sw.checked)
                        Behavior on x { NumberAnimation { duration: 120 } } }
        }
    }
    component Toggle: Line { id: tg; property string key; property bool share: false; Switch_ { key: tg.key; share: tg.share } }
    // A value picked from a menu: options are [label, value] pairs.
    component Choice: Line {
        id: ch
        property string key
        property var options: []
        readonly property var current: options.find(o => o[1] === Config.s[key])
        AbstractButton {
            id: pick
            implicitHeight: 32; implicitWidth: Math.max(140, txt.implicitWidth + 44)
            hoverEnabled: true
            background: Rectangle { radius: Theme.r(8); color: pick.hovered ? Theme.alpha(Theme.ink, 0.12) : Theme.alpha(Theme.ink, 0.07) }
            contentItem: Item {
                KText { id: txt; x: 12; anchors.verticalCenter: parent.verticalCenter; text: ch.current ? ch.current[0] : String(Config.s[ch.key]) }
                Icon { name: "chevron-down"; size: 14; opacity: 0.6; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } }
            }
            Component { id: menuC; KMenu {} }
            onClicked: {
                const m = menuC.createObject(pick, { items: ch.options.map(o => ({ text: o[0], checked: o[1] === Config.s[ch.key],
                                                                                   action: () => Config.set(ch.key, o[1]) })) })
                m.closed.connect(() => Qt.callLater(() => m.destroy()))
                m.popup(pick, 0, pick.height + 4)
            }
        }
    }
    component Slide: Line {
        id: sl
        property string key
        property real from: 0
        property real to: 100
        property real step: 0
        property string suffix
        Slider {
            id: slider
            width: 200; anchors.verticalCenter: parent.verticalCenter
            from: sl.from; to: sl.to; stepSize: sl.step
            value: Config.s[sl.key]
            onMoved: Config.set(sl.key, value)
            hoverEnabled: true
            background: Rectangle {
                x: slider.leftPadding; y: slider.topPadding + slider.availableHeight / 2 - 2
                width: slider.availableWidth; height: 4; radius: Theme.r(2); color: Theme.alpha(Theme.ink, 0.12)
                Rectangle { width: slider.visualPosition * parent.width; height: 4; radius: Theme.r(2); color: Theme.accent }
            }
            // White knob with a soft shadow; grows a little under the pointer and while dragged.
            handle: Item {
                property real d: slider.pressed ? 18 : slider.hovered ? 17 : 15
                x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - 18) + (18 - d) / 2
                y: slider.topPadding + slider.availableHeight / 2 - d / 2
                width: d; height: d
                Behavior on d { NumberAnimation { duration: 110 } }
                Rectangle { anchors.centerIn: parent; width: parent.width + 6; height: width; radius: Theme.r(width / 2); color: Qt.rgba(0, 0, 0, 0.25) }
                Rectangle {
                    anchors.fill: parent; radius: Theme.r(width / 2); color: "white"
                    border.width: slider.visualFocus ? 2 : 0; border.color: Theme.accent
                }
            }
        }
        KText { visible: sl.suffix !== "-"; width: 44; horizontalAlignment: Text.AlignRight; anchors.verticalCenter: parent.verticalCenter
                text: Math.round(Config.s[sl.key]) + (sl.suffix === "-" ? "" : sl.suffix); color: Theme.soft
                font.features: ({ "tnum": 1 }) }
    }
    component Field: TextField {
        id: f
        implicitWidth: 260; implicitHeight: 32
        color: Theme.text
        font.family: Theme.ui; font.pixelSize: 14
        placeholderTextColor: Theme.dim
        leftPadding: 10
        background: Rectangle { radius: Theme.r(8); color: Theme.alpha(Theme.ink, 0.07); border.color: f.activeFocus ? Theme.alpha(Theme.accent, 0.6) : "transparent" }
    }
    component TextLine: Line {
        id: tl
        property string key
        property string hint
        Field {
            placeholderText: tl.hint
            text: Config.s[tl.key]
            onEditingFinished: if (text !== Config.s[tl.key]) Config.set(tl.key, text)
        }
    }
    component Colour: Line {
        id: co
        property string key
        Rectangle {
            width: 44; height: 26; radius: Theme.r(6)
            color: Config.s[co.key]
            border.color: Theme.alpha(Theme.ink, 0.3)
            TapHandler { onTapped: { dialog.selectedColor = Config.s[co.key]; dialog.open() } }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            ColorDialog { id: dialog; onAccepted: Config.set(co.key, selectedColor.toString().toUpperCase()) }
        }
    }
    FileDialog { id: pluginFileDialog; title: "Install Plugin"; nameFilters: ["Plugins (*.lua *.js *.zip)"]
                 onAccepted: page.installPlugin(selectedFile.toString()) }
    FolderDialog { id: pluginFolderDialog; title: "Install Plugin Folder"; onAccepted: page.installPlugin(selectedFolder.toString()) }
    DoubleValidator { id: numberCheck; locale: "C" }
    FolderDialog { id: watchDialog; title: "Watch Folder"; onAccepted: Library.watch(selectedFolder.toString()) }
    FolderDialog {
        id: downloadFolderDialog
        property bool series: false
        title: series ? "Download Series To" : "Download Movies To"
        onAccepted: Share.setDownloadFolder(series, selectedFolder.toString())
    }
    Ask { id: ask }

    // Key catcher while recording a shortcut.
    Item {
        id: catcher
        focus: page.recording !== ""
        Keys.onPressed: e => {
            e.accepted = true
            if (e.key === Qt.Key_Escape) { page.recording = ""; return }
            const n = Theme.keyName(e)
            if (!n) return
            Prefs.bind(page.recording, n)
            page.recording = ""
        }
    }

    Column {
        id: column
        // Under a top navigation (no sidebar beside it) the column sits in the middle of the window.
        x: page.shell && page.shell.navTop ? Math.max(40, (page.width - width) / 2) : 40
        // A nav with its own tools (Theme.st.ownTools) moves barTop above the page for the other pages:
        // Settings starts 40 px under it, as far as the page edges.
        y: Theme.st.ownTools ? 40 : 32 + Theme.barShift
        width: Math.min(680, page.width - 80)
        spacing: 26

        Text {
            text: page.tab
            color: Theme.text
            font.family: Theme.display; font.pixelSize: 32; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -0.6 * Theme.st.headingTracking
            textFormat: Text.PlainText
        }

        // ---- General ----
        Section {
            visible: page.tab === "General"; title: "Style"
            footer: Theme.st.blurb
            Flow {
                width: parent.width
                topPadding: 12; bottomPadding: 12
                spacing: 12
                Repeater {
                    model: Theme.styleOrder
                    delegate: AbstractButton {
                        id: sty
                        required property string modelData
                        readonly property bool on: Theme.styleId === modelData
                        readonly property var look: Theme.styles[modelData]
                        readonly property var pal: look.palette || Theme.themes[Theme.current]
                        width: 108; height: 92
                        hoverEnabled: true
                        focusPolicy: Qt.TabFocus
                        Accessible.name: look.name + " style"
                        Keys.onReturnPressed: clicked()
                        onClicked: Config.set("style", modelData)
                        background: null
                        contentItem: Column {
                            spacing: 6
                            // A small picture of the style: its colours, corners and heading font.
                            Rectangle {
                                width: 108; height: 66; radius: 10 * Math.min(1, sty.look.round)
                                color: sty.pal.bg
                                border.width: sty.on || sty.visualFocus ? 2 : 1
                                border.color: sty.on || sty.visualFocus ? Theme.accent : sty.hovered ? Theme.alpha(Theme.accent, 0.5) : Theme.line
                                Text {
                                    x: 10; y: 8
                                    text: "Aa"; color: sty.pal.text
                                    font.family: sty.look.displayFont || Theme.displayLoader.name
                                    font.pixelSize: 20; font.weight: sty.look.headingWeight
                                }
                                Repeater {
                                    model: 3
                                    Rectangle {
                                        required property int index
                                        x: 10 + index * 31; y: 38; width: 27; height: 20
                                        radius: 4 * sty.look.round
                                        color: index === 0 ? sty.pal.accent : Theme.alpha(sty.pal.text, 0.18)
                                    }
                                }
                            }
                            KText {
                                width: 108; horizontalAlignment: Text.AlignHCenter
                                text: sty.look.name
                                font.pixelSize: 12; font.weight: sty.on ? Font.DemiBold : Font.Normal
                                color: sty.on ? Theme.text : Theme.muted
                            }
                        }
                    }
                }
            }
        }
        Section {
            // A style with its own colours (Theme.st.palette) does not use the colour themes.
            visible: page.tab === "General" && !Theme.st.palette; title: "Colours"
            Flow {
                width: parent.width
                topPadding: 12; bottomPadding: 12
                spacing: 12
                Repeater {
                    model: ["system"].concat(Theme.order)
                    delegate: AbstractButton {
                        id: sw
                        required property string modelData
                        readonly property bool on: Theme.chosen === modelData
                        readonly property var look: Theme.themes[modelData === "system" ? "ambient" : modelData]
                        readonly property string label: modelData === "system" ? "Follow system" : look.name
                        width: 108; height: 92
                        hoverEnabled: true
                        focusPolicy: Qt.TabFocus
                        Accessible.name: label + " theme"
                        Keys.onReturnPressed: clicked()
                        onClicked: Config.set("theme", modelData)
                        background: null
                        contentItem: Column {
                            spacing: 6
                            // A small picture of the theme: background, sidebar, two text lines, accent dot.
                            Rectangle {
                                width: 108; height: 66; radius: Theme.r(10)
                                color: sw.look.bg
                                border.width: sw.on || sw.visualFocus ? 2 : 1
                                border.color: sw.on || sw.visualFocus ? Theme.accent : sw.hovered ? Theme.alpha(Theme.accent, 0.5) : Theme.line
                                Rectangle { x: 3; y: 3; width: 24; height: parent.height - 6; radius: Theme.r(7); color: sw.look.side }
                                Rectangle { x: 36; y: 16; width: 50; height: 6; radius: Theme.r(3); color: sw.look.text }
                                Rectangle { x: 36; y: 28; width: 34; height: 6; radius: Theme.r(3); color: sw.look.muted }
                                Rectangle { x: 36; y: 42; width: 14; height: 14; radius: Theme.r(7); color: sw.look.accent }
                                // Follow system: the right half shows Daylight.
                                Rectangle {
                                    visible: sw.modelData === "system"
                                    x: parent.width / 2; y: 3; width: parent.width / 2 - 3; height: parent.height - 6; radius: Theme.r(7)
                                    color: Theme.themes.daylight.bg
                                    Rectangle { x: 14; y: 39; width: 14; height: 14; radius: Theme.r(7); color: Theme.themes.daylight.accent }
                                }
                            }
                            KText {
                                width: 108; horizontalAlignment: Text.AlignHCenter
                                text: sw.label
                                font.pixelSize: 12; font.weight: sw.on ? Font.DemiBold : Font.Normal
                                color: sw.on ? Theme.text : Theme.muted
                            }
                        }
                    }
                }
            }
        }
        // A style's own settings (Theme.st.generalSettings), e.g. Catppuccin's flavour.
        Loader {
            visible: page.tab === "General" && !!item
            width: parent.width
            sourceComponent: Theme.st.generalSettings
        }
        Section {
            visible: page.tab === "General"; title: "Updates"
            Line {
                label: "Kinora " + Prefs.version
                Btn { text: "Check Now"; enabled: Prefs.updateProgress < 0; onClicked: Prefs.checkUpdates(false) }
            }
            Toggle { label: "Check for new versions on launch"; key: "autoCheckUpdates" }
        }
        // No "Quit Kinora when the last window closes": without a dock or menu bar on Linux/Windows
        // closing the window always quits.
        Section {
            visible: page.tab === "General"; title: "Power"
            Toggle { label: "Keep the display awake while playing"; key: "keepAwake" }
        }

        // ---- Playback ----
        Section {
            visible: page.tab === "Playback"; title: "Continue playback"
            Choice { label: "When a title was already started"; key: "resumeMode"
                     options: [["Resume, with a Start Over button", "resume"], ["Always start from the beginning", "restart"]] }
            Toggle { label: "Play the next episode automatically"; key: "autoplayNext" }
        }
        Section {
            visible: page.tab === "Playback"; title: "Skipping"
            Choice { label: "Skip step (← →)"; key: "seekStep"; options: [5, 10, 15, 30].map(n => [n + " seconds", n]) }
            Choice { label: "Long skip step (Shift + ← →)"; key: "seekLongStep"; options: [30, 60].map(n => [n + " seconds", n]) }
        }
        Section {
            visible: page.tab === "Playback"; title: "Playback"
            Choice { label: "Default speed"; key: "defaultSpeed"; options: [0.5, 0.75, 1, 1.25, 1.5, 2].map(n => [n + "×", n]) }
            Choice { label: "Hide controls after"; key: "hideDelay"
                     options: [["1.5 seconds", 1.5], ["2.5 seconds", 2.5], ["4 seconds", 4], ["6 seconds", 6], ["Never", 3600]] }
        }

        // ---- Video ----
        Section {
            visible: page.tab === "Video"; title: "Decoding"
            Choice { label: "Hardware decoding"; key: "hwdec"
                     options: [["Automatic (recommended)", "auto-safe"], ["Automatic, copy to memory", "auto-copy"], ["Off (software)", "no"]] }
            Toggle { label: "Deinterlace"; key: "deinterlace" }
        }
        Section {
            visible: page.tab === "Video"; title: "Picture"
            Choice { label: "Scaling quality"; key: "scaleQuality"; options: [["Fast", "fast"], ["Standard", "standard"], ["High (uses more GPU)", "high"]] }
            Choice { label: "HDR to SDR tone mapping"; key: "toneMapping"
                     options: [["Automatic", "auto"], ["BT.2390", "bt.2390"], ["Hable", "hable"], ["Mobius", "mobius"], ["Reinhard", "reinhard"]] }
            Toggle { label: "Smooth motion (frame interpolation)"; key: "interpolation" }
        }
        Section {
            visible: page.tab === "Video"; title: "Screenshots"
            footer: "Saved to Pictures/Kinora."
            Choice { label: "Format"; key: "screenshotFormat"; options: [["PNG", "png"], ["JPEG", "jpg"]] }
        }

        // ---- Audio ----
        Section {
            visible: page.tab === "Audio"; title: "Volume"
            Toggle { label: "Remember the last volume"; key: "rememberVolume" }
            Slide { label: "Starting volume"; key: "defaultVolume"; to: 100; step: 5; suffix: "%"; visible: !Config.s.rememberVolume }
            Choice { label: "Volume key step"; key: "volumeStep"; options: [1, 2, 5, 10].map(n => [n + "%", n]) }
        }
        Section {
            visible: page.tab === "Audio"; title: "Sound"
            Toggle { label: "Loudness normalization"; sub: "Evens out loud and quiet scenes"; key: "normalizeAudio" }
            Toggle { label: "Night mode"; sub: "Quieter loud scenes, clearer dialogue. Replaces normalization"; key: "nightAudio" }
            Choice { label: "Speaker layout"; key: "audioChannels"
                     options: [["Automatic", "auto-safe"], ["Stereo", "stereo"], ["5.1 surround", "5.1"], ["7.1 surround", "7.1"]] }
        }
        Section {
            visible: page.tab === "Audio"; title: "Language"
            footer: "Codes separated by commas, in order of preference. Leave empty to use the file's default track."
            TextLine { label: "Preferred audio languages"; key: "alang"; hint: "eng, hin, mal" }
        }

        // ---- Subtitles ----
        Section {
            visible: page.tab === "Subtitles"; title: "OpenSubtitles (online search)"
            footer: "You need a free account and an API consumer at opensubtitles.com. The password is kept in your system keyring."
            Line { label: "API key"; Field { id: osKeyField; text: Config.s.osKey } }
            Line { label: "Username"; Field { id: osUserField; text: Config.s.osUser } }
            Line { label: "Password"; Field { id: osPassField; echoMode: TextInput.Password; text: page.osPass || "" } }
            CheckLine {
                service: "opensubtitles"
                linkText: "Get a free account"; linkUrl: "https://www.opensubtitles.com/consumers"
                onCheck: {
                    Config.set("osKey", osKeyField.text.trim())
                    Config.set("osUser", osUserField.text.trim())
                    if (osPassField.text !== (page.osPass || "")) { Prefs.setOsPassword(osPassField.text); page.osPass = osPassField.text }
                    Prefs.checkOpenSubtitles()
                }
            }
        }
        Section {
            visible: page.tab === "Subtitles"; title: "Preview"
            Item {
                width: parent.width; height: 114
                Rectangle {
                    y: 12; width: parent.width; height: 90; radius: Theme.r(10)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: "#4b3f9a" }
                        GradientStop { position: 1; color: "#a8643a" }
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: sample.implicitWidth + (Config.s.subBackground ? 16 : 0); height: sample.implicitHeight + 4
                        color: Config.s.subBackground ? Qt.rgba(0, 0, 0, 0.6) : "transparent"
                        Text {
                            id: sample
                            anchors.centerIn: parent
                            text: "The quick brown fox jumps over the lazy dog"
                            textFormat: Text.PlainText
                            color: Config.s.subColor
                            style: Config.s.subBorderSize > 0 ? Text.Outline : Text.Normal
                            styleColor: Config.s.subBorderColor
                            font.family: Config.s.subFont || Theme.ui
                            font.pixelSize: Math.max(8, Config.s.subSize * 0.4)
                            font.bold: Config.s.subBold
                        }
                    }
                }
            }
        }
        Section {
            visible: page.tab === "Subtitles"; title: "Language"
            TextLine { label: "Preferred subtitle languages"; key: "slang"; hint: "eng, hin" }
            Choice { label: "Load subtitle files from the folder"; key: "subAuto"
                     options: [["Off", "no"], ["Exact same name", "exact"], ["Similar name", "fuzzy"], ["All subtitle files", "all"]] }
        }
        Section {
            visible: page.tab === "Subtitles"; title: "Appearance"
            Choice { label: "Font"; key: "subFont"; options: page.tab === "Subtitles" ? [["Default", ""]].concat(Qt.fontFamilies().map(f => [f, f])) : [] }
            Slide { label: "Size"; key: "subSize"; from: 25; to: 100; suffix: "" }
            Colour { label: "Text color"; key: "subColor" }
            Colour { label: "Outline color"; key: "subBorderColor" }
            Slide { label: "Outline thickness"; key: "subBorderSize"; to: 8; suffix: "-" }
            Toggle { label: "Bold"; key: "subBold" }
            Toggle { label: "Dark box behind text"; key: "subBackground" }
            Toggle { label: "Use my style for styled subtitles"; sub: "ASS and SSA files bring their own look; this replaces it"; key: "subOverrideASS" }
        }

        // ---- Library ----
        Section {
            visible: page.tab === "Library"; title: "TMDB"
            footer: "Posters and details download once and are kept on this computer, so your library works offline."
            Line { label: "API key or read access token"; Field { id: tmdbField; echoMode: TextInput.Password; text: Config.s.tmdbKey } }
            CheckLine {
                service: "tmdb"
                linkText: "Get a free key"; linkUrl: "https://www.themoviedb.org/settings/api"
                onCheck: { Config.set("tmdbKey", tmdbField.text.trim()); Prefs.checkTmdb(tmdbField.text.trim()) }
            }
            Choice {
                label: "Metadata language"; key: "tmdbLanguage"
                options: [["English (US)", "en-US"], ["English (UK)", "en-GB"], ["Hindi", "hi-IN"], ["Malayalam", "ml-IN"], ["Tamil", "ta-IN"],
                          ["Telugu", "te-IN"], ["Arabic", "ar-SA"], ["Spanish", "es-ES"], ["French", "fr-FR"], ["German", "de-DE"],
                          ["Portuguese", "pt-BR"], ["Russian", "ru-RU"], ["Japanese", "ja-JP"], ["Korean", "ko-KR"], ["Chinese", "zh-CN"], ["Turkish", "tr-TR"]]
            }
        }
        Section {
            visible: page.tab === "Library"; title: "Watched folders"
            footer: "New videos in these folders are added by themselves. Auto files films and episodes by their names and everything else under Videos. Movies & series looks up every file. Videos never looks anything up. A folder that is offline (like an unplugged drive) is never cleaned."
            Note { visible: (Config.s.watchedFolders || []).length === 0; text: "No folders watched." }
            Repeater {
                model: Config.s.watchedFolders || []
                // A folder: its name and path, what it holds, and a button to stop watching it.
                Line {
                    id: folder
                    required property string modelData
                    readonly property string kind: (Config.s.folderKinds || {})[modelData] || "auto"
                    label: folder.modelData.split(/[\\/]/).filter(s => s).pop() || folder.modelData
                    sub: folder.modelData
                    // What this folder holds: decides whether its videos get posters (Movies & series) or frames (Videos).
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: segs.width + 6; height: 32; radius: Theme.r(9)
                        color: Theme.alpha(Theme.ink, 0.06)
                        Row {
                            id: segs
                            x: 3; anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Repeater {
                                model: [["Auto", "auto"], ["Movies & series", "media"], ["Videos", "videos"]]
                                delegate: AbstractButton {
                                    id: seg
                                    required property var modelData
                                    readonly property bool on: folder.kind === modelData[1]
                                    height: 26; implicitWidth: segText.implicitWidth + 24
                                    hoverEnabled: true
                                    background: Rectangle {
                                        radius: Theme.r(7)
                                        color: seg.on ? Theme.alpha(Theme.accent, 0.2) : seg.hovered ? Theme.alpha(Theme.ink, 0.08) : "transparent"
                                    }
                                    contentItem: KText { id: segText; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                                                         text: seg.modelData[0]; font.pixelSize: 13; font.weight: seg.on ? Font.DemiBold : Font.Normal
                                                         color: seg.on ? Theme.accent : Theme.muted }
                                    onClicked: Library.setFolderKind(folder.modelData, modelData[1])
                                }
                            }
                        }
                    }
                    IconButton { size: 32; iconName: "trash-2"; tip: "Stop watching this folder"; anchors.verticalCenter: parent.verticalCenter
                                 onClicked: Library.unwatch(folder.modelData) }
                }
            }
            Toggle { label: "Remove titles whose files were deleted"; key: "syncRemoveMissing" }
            Actions {
                side: KText {
                    visible: Library.lastSync > 0
                    text: Library.syncSummary + " · " + new Date(Library.lastSync).toLocaleTimeString(Qt.locale(), Locale.ShortFormat)
                    color: Theme.dim; font.pixelSize: 12
                }
                Btn { text: "Add Folder…"; onClicked: watchDialog.open() }
                Btn { text: "Scan Now"; enabled: (Config.s.watchedFolders || []).length > 0; onClicked: Library.scanNow() }
            }
        }
        Section {
            visible: page.tab === "Library"; title: "Downloads"
            footer: "Right-click a film or series from another device and choose Download to watch it when that device is off. Films go in a folder named after them, episodes in a folder per season."
            Repeater {
                model: [["Movies", false], ["Series", true]]
                Line {
                    id: dl
                    required property var modelData
                    // Read again when the setting changes.
                    readonly property string folder: (dl.modelData[1] ? Config.s.downloadSeries : Config.s.downloadMovies,
                                                      Share.downloadFolder(dl.modelData[1]))
                    label: dl.modelData[0]
                    sub: dl.folder
                    Btn { text: "Change…"; onClicked: { downloadFolderDialog.series = dl.modelData[1]; downloadFolderDialog.open() } }
                    Btn {
                        visible: (dl.modelData[1] ? Config.s.downloadSeries : Config.s.downloadMovies) !== ""
                        text: "Default"; onClicked: Share.setDownloadFolder(dl.modelData[1], "")
                    }
                }
            }
        }
        Section {
            visible: page.tab === "Library"; title: "Maintenance"
            Actions {
                Btn { text: "Refresh Metadata"; onClicked: { Library.refreshAll(); page.confirm = "Refreshing in the background…" } }
                Btn { text: "Clear Images"; onClicked: { Library.clearImages(); page.confirm = "Images cleared. They download again in the background." } }
                Btn {
                    text: "Clear Watch History…"
                    onClicked: ask.show("Clear your watch history?", "Kinora forgets what you watched and where you stopped, for every title.",
                                        [{ text: "Cancel" }, { text: "Clear Watch History", accent: true,
                                           action: () => { Library.resetProgress(); page.confirm = "Watch history cleared." } }])
                }
            }
            Note { visible: page.confirm !== ""; text: page.confirm }
        }
        Note { visible: page.tab === "Library"; text: "This product uses the TMDB API but is not endorsed or certified by TMDB." }

        // ---- Sharing ----
        Section {
            visible: page.tab === "Sharing"; title: "Share this library"
            footer: page.shareOpts.enabled ? "Visible on this network. A device can only watch after you allow it with a code."
                                           : "Off: other devices cannot see or play anything here."
            Toggle { label: "Let my devices watch this library"; key: "enabled"; share: true }
            Line {
                label: "Name on the network"
                Field {
                    text: page.shareOpts.name || ""
                    onEditingFinished: if (text.trim() !== page.shareOpts.name) Share.setOption("name", JSON.stringify(text.trim()))
                }
            }
            Toggle { label: "Start Kinora in the background when I log in"; key: "atLogin"; share: true }
        }
        Section {
            visible: page.tab === "Sharing"; title: "What to share"
            Toggle { label: "Movies"; key: "movies"; share: true }
            Toggle { label: "Series"; key: "series"; share: true }
            Toggle { label: "Videos"; key: "videos"; share: true }
        }
        Note { visible: page.tab === "Sharing" && Share.error !== "" && Share.pairing === ""; text: Share.error; color: Theme.danger }
        Section {
            visible: page.tab === "Sharing"; title: "Allowed devices"
            footer: "Remove a device to stop it at once. It must ask for a new code to come back."
            Note { visible: page.paired.length === 0; text: "None yet" }
            Repeater {
                model: page.paired
                Line {
                    required property var modelData
                    label: modelData.name
                    KText {
                        visible: modelData.watching !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "● Watching " + modelData.watching
                        color: Theme.good; font.pixelSize: 13
                        width: Math.min(implicitWidth, 260)
                    }
                    Btn { text: "Remove"; onClicked: Share.removePeer(modelData.id) }
                }
            }
        }
        Section {
            visible: page.tab === "Sharing"; title: "Devices nearby"
            Note {
                visible: page.nearby.length === 0
                text: page.lookedLong ? "No devices found. Both devices must be on the same network with sharing turned on. If a firewall is on, allow Kinora or TCP port 47821."
                                      : "Looking…"
            }
            Repeater {
                model: page.nearby
                Line {
                    required property var modelData
                    label: modelData.name
                    KText { visible: modelData.paired; anchors.verticalCenter: parent.verticalCenter; text: "Connected"; color: Theme.muted }
                    Btn { visible: !modelData.paired; text: "Connect"; onClicked: Share.connectTo(modelData.id) }
                }
            }
        }

        // ---- Shortcuts ----
        Section {
            visible: page.tab === "Shortcuts"; title: "Click a key to change it"
            footer: "Hold Shift with Skip for the long skip. Esc while recording cancels."
            Repeater {
                model: JSON.parse(Prefs.shortcuts)
                Line {
                    required property var modelData
                    label: modelData.title
                    Btn {
                        implicitWidth: 130
                        accent: page.recording === modelData.id
                        text: page.recording === modelData.id ? "Press a key…" : modelData.key
                        onClicked: { page.recording = modelData.id; catcher.forceActiveFocus() }
                    }
                }
            }
            Actions { Btn { text: "Reset to Defaults"; onClicked: Prefs.resetKeys() } }
        }
        Section {
            visible: page.tab === "Shortcuts"; title: "Mouse and menus (fixed)"
            Repeater {
                model: [["Double-click", "Fullscreen"], ["Scroll up / down", "Volume"], ["Scroll left / right", "Skip"],
                        ["Right-click", "Player menu"], ["Ctrl+O  Ctrl+L", "Add files, back to library"], ["Ctrl+Alt+M", "Mini player"]]
                Line {
                    required property var modelData
                    label: modelData[0]
                    KText { text: modelData[1]; color: Theme.muted }
                }
            }
        }

        // ---- Plugins ----
        Section {
            visible: page.tab === "Plugins"; title: "Installed"
            footer: page.pluginNote
            Note { visible: page.plugins.length === 0; text: "No plugins installed. Install a .lua or .js file, a plugin folder or a .zip." }
            Repeater {
                model: page.plugins
                // A plugin: its line (with a divider above), who made it, what it does, and its options.
                Item {
                    id: plug
                    required property var modelData
                    required property int index
                    // The store's listing when it has a different version: an update.
                    readonly property var update: (page.store || []).find(s => s.name === modelData.name && s.version !== modelData.version) || null
                    width: parent.width; height: plugCol.height
                    Divider {}
                    Column {
                    id: plugCol
                    width: parent.width
                    bottomPadding: 10
                    Line {
                        label: plug.modelData.title + (plug.modelData.version ? "  " + plug.modelData.version : "")
                        sub: plug.modelData.author ? "by " + plug.modelData.author : ""
                        Btn {
                            visible: !!plug.update
                            accent: true
                            enabled: !page.storeBusy[plug.modelData.name]
                            anchors.verticalCenter: parent.verticalCenter
                            text: page.storeBusy[plug.modelData.name] ? "Updating…" : plug.update ? "Update to " + plug.update.version : ""
                            onClicked: page.storeGet(plug.modelData.name)
                        }
                        Btn {
                            text: "Remove"
                            anchors.verticalCenter: parent.verticalCenter
                            onClicked: ask.show("Remove " + plug.modelData.title + "?",
                                                "Its files and anything it saved in its folder are deleted.",
                                                [{ text: "Cancel" }, { text: "Remove", accent: true, action: () => page.removePlugin(plug.modelData) }])
                        }
                        AbstractButton {
                            id: psw
                            anchors.verticalCenter: parent.verticalCenter
                            checked: plug.modelData.enabled
                            implicitWidth: 42; implicitHeight: 24
                            onClicked: {
                                Prefs.setPluginEnabled(plug.modelData.name, !plug.modelData.enabled)
                                page.reloadPlugins()
                            }
                            background: Rectangle {
                                radius: Theme.r(12)
                                color: psw.checked ? Theme.accent : Theme.alpha(Theme.ink, 0.2)
                                Rectangle { y: 3; x: psw.checked ? 21 : 3; width: 18; height: 18; radius: Theme.r(9); color: Theme.knob(psw.checked) }
                            }
                        }
                    }
                    KText { visible: text !== ""; width: parent.width; color: Theme.muted; font.pixelSize: 13; wrapMode: Text.Wrap
                            bottomPadding: 4; text: plug.modelData.description }
                    KText {
                        readonly property var result: page.storeResult[plug.modelData.name]
                        visible: !!result; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; bottomPadding: 6
                        text: result ? result.text : ""; color: result && result.error ? Theme.danger : Theme.soft
                    }
                    Repeater {
                        model: plug.modelData.enabled ? plug.modelData.options : []
                        Line {
                            id: opt
                            required property var modelData
                            label: modelData.label || modelData.key
                            AbstractButton {
                                id: osw
                                visible: opt.modelData.type === "bool"
                                checked: opt.modelData.value === "yes"
                                implicitWidth: 42; implicitHeight: 24
                                onClicked: {
                                    Prefs.setPluginOption(plug.modelData.name, opt.modelData.key, checked ? "no" : "yes")
                                    page.plugins = JSON.parse(Prefs.pluginList())
                                }
                                background: Rectangle {
                                    radius: Theme.r(12)
                                    color: osw.checked ? Theme.accent : Theme.alpha(Theme.ink, 0.2)
                                    Rectangle { y: 3; x: osw.checked ? 21 : 3; width: 18; height: 18; radius: Theme.r(9); color: Theme.knob(osw.checked) }
                                }
                            }
                            Field {
                                visible: opt.modelData.type !== "bool"
                                implicitWidth: opt.modelData.type === "number" ? 100 : 220
                                text: opt.modelData.value
                                validator: opt.modelData.type === "number" ? numberCheck : null
                                onEditingFinished: if (text !== opt.modelData.value) Prefs.setPluginOption(plug.modelData.name, opt.modelData.key, text)
                            }
                        }
                    }
                    }
                }
            }
        }
        Section {
            visible: page.tab === "Plugins"
            footer: "Plugins are mpv scripts (.lua or .js, a folder, or a .zip of either). They run with full access to the player and your files, so only install ones you trust."
            Actions {
                Btn {
                    id: installButton
                    text: "Install Plugin…"
                    onClicked: {
                        const m = pluginMenuC.createObject(installButton, { items: [
                            { text: "From a File (.lua, .js, .zip)…", action: () => pluginFileDialog.open() },
                            { text: "From a Folder…", action: () => pluginFolderDialog.open() }] })
                        m.closed.connect(() => Qt.callLater(() => m.destroy()))
                        m.popup(installButton, 0, installButton.height + 4)
                    }
                    Component { id: pluginMenuC; KMenu {} }
                }
                Btn { text: "Open Plugins Folder"; onClicked: Prefs.openPluginsFolder() }
                Btn { text: "Rescan"; onClicked: page.reloadPlugins() }
            }
        }
        Section {
            visible: page.tab === "Plugins"; title: "Plugin Store"
            footer: page.storeNote
            Note { visible: page.storeLoading; text: "Loading…" }
            Note { visible: !page.storeLoading && page.store !== null && page.store.length === 0; text: "No plugins in the store yet." }
            Line {
                visible: !page.storeLoading && page.store === null
                label: "The store did not load."
                Btn { text: "Try Again"; onClicked: { page.storeLoading = true; page.storeNote = ""; Prefs.storeLoad() } }
            }
            Repeater {
                model: page.store || []
                Item {
                    id: item
                    required property var modelData
                    required property int index
                    readonly property var mine: page.plugins.find(p => p.name === modelData.name)
                    width: parent.width; height: itemCol.height
                    Divider {}
                    Column {
                    id: itemCol
                    width: parent.width
                    bottomPadding: 10
                    Line {
                        label: item.modelData.title + "  " + item.modelData.version
                        sub: "by " + item.modelData.author
                        Btn {
                            visible: item.modelData.homepage !== ""
                            text: "Source"
                            onClicked: Qt.openUrlExternally(item.modelData.homepage)
                        }
                        Btn {
                            readonly property bool busy: !!page.storeBusy[item.modelData.name]
                            accent: !item.mine || item.mine.version !== item.modelData.version
                            enabled: !busy && accent
                            text: busy ? "Installing…" : !item.mine ? "Install" : accent ? "Update" : "Installed"
                            onClicked: page.storeGet(item.modelData.name)
                        }
                    }
                    KText { width: parent.width; color: Theme.muted; font.pixelSize: 13; wrapMode: Text.Wrap; bottomPadding: 4
                            text: item.modelData.description }
                    KText {
                        readonly property var result: page.storeResult[item.modelData.name]
                        visible: !!result; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13
                        text: result ? result.text : ""; color: result && result.error ? Theme.danger : Theme.soft
                    }
                    }
                }
            }
        }

        // ---- Advanced ----
        Section {
            visible: page.tab === "Advanced"; title: "Torrents"
            Toggle { label: "Keep downloaded torrent files"; key: "keepTorrents" }
            Actions { Btn { text: "Clear Torrent Cache"; onClicked: Prefs.clearTorrentCache() } }
        }
        Section {
            visible: page.tab === "Advanced"; title: "Buffering"
            Line {
                label: "Read-ahead buffer: " + Config.s.cacheMB + " MB"
                IconButton { iconName: "minus"; size: 32; enabled: Config.s.cacheMB > 50; onClicked: Config.set("cacheMB", Math.max(50, Config.s.cacheMB - 50)) }
                IconButton { iconName: "plus"; size: 32; enabled: Config.s.cacheMB < 2000; onClicked: Config.set("cacheMB", Math.min(2000, Config.s.cacheMB + 50)) }
            }
        }
        Section {
            visible: page.tab === "Advanced"; title: "Extra mpv options"
            footer: "One option per line as key=value, for example deband=yes. These are passed straight to mpv and can break playback."
            Item {
                width: parent.width; height: 134
                ScrollView {
                    y: 12; width: parent.width; height: 110
                    background: Rectangle { radius: Theme.r(8); color: Theme.alpha(Theme.ink, 0.07) }
                    TextArea {
                        text: Config.s.extraMPV
                        color: Theme.text
                        font.family: "monospace"; font.pixelSize: 13
                        wrapMode: TextEdit.NoWrap
                        onTextChanged: if (activeFocus && text !== Config.s.extraMPV) Config.set("extraMPV", text)
                    }
                }
            }
        }
        Section {
            visible: page.tab === "Advanced"
            Actions {
                Btn { text: "Show Data Folder"; onClicked: Prefs.showDataFolder() }
                Btn {
                    text: "Reset All Settings…"
                    onClicked: ask.show("Reset every setting to its default?", "",
                                        [{ text: "Cancel" }, { text: "Reset All Settings", accent: true, action: () => Prefs.reset() }])
                }
            }
        }
    }
}
