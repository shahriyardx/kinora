import QtQuick
import QtQuick.Effects
import app.kinora

// Terminal: the nav along the top. A box-drawn header line with the library's counts, then text
// tabs with their keyboard keys ("[M]ovies"); the open one inverted. In Settings: Back and the tabs.
Item {
    id: nav
    property var shell: null
    readonly property string placement: "top"
    width: shell ? shell.width : 0
    height: lines.y + lines.height

    // [key, text with the key in brackets, section]
    readonly property var sections: [
        ["H", "[H]ome", "home"], ["M", "[M]ovies", "movies"], ["S", "[S]eries", "series"], ["V", "[V]ideos", "videos"],
        ["T", "s[T]reams", "streams"], ["I", "d[I]scover", "discover"], ["W", "[W]ishlist", "wishlist"],
        ["D", "[D]ownloads", "downloads"]]
    readonly property var tabs: ["General", "Playback", "Video", "Audio", "Subtitles", "Library", "Sharing", "Shortcuts", "Plugins", "Advanced"]

    function go(s) { shell.settings = false; shell.section = s; shell.detail = ""; shell.playlist = "" }
    readonly property string counts: {
        if (!shell) return ""
        const n = (k) => shell.titles.filter(t => t.kind === k).length
        const peers = JSON.parse(Share.peers).length
        return [n("movie") + " movies", n("series") + " series", shell.videos.length + " videos"]
               .concat(peers ? [peers + (peers === 1 ? " device" : " devices")] : []).join(" · ")
    }

    // Handlers are not Items: the attached Window must come from their parent.
    DragHandler { target: null; onActiveChanged: if (active) nav.Window.window.startSystemMove() }
    TapHandler {
        onDoubleTapped: { const w = nav.Window.window; w.visibility === Window.Maximized ? w.showNormal() : w.showMaximized() }
    }

    // One tab: inverted when open, underlined on hover. `key` is a keyboard shortcut ("" none).
    component Tab: Rectangle {
        id: tab
        property string label
        property string key
        property bool on
        signal activated()
        width: Math.ceil(lbl.implicitWidth) + 12; height: 28
        color: on ? Theme.text : hov.hovered ? Theme.alpha(Theme.text, 0.14) : "transparent"
        KText {
            id: lbl
            anchors.centerIn: parent
            text: tab.label
            color: tab.on ? Theme.bg : Theme.text
            font.pixelSize: 14; font.weight: tab.on ? Font.Bold : Font.Normal
        }
        HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: tab.activated() }
        // Typing in a text field keeps its letters: text fields take printable keys first.
        Shortcut { sequence: tab.key; enabled: tab.key !== "" && tab.visible && !Theme.inPlayer; onActivated: tab.activated() }
    }

    Column {
        id: lines
        x: 40; y: 40
        width: nav.width - 80
        spacing: 12
        // Soft phosphor glow (the nav is small and still, so the blur is cheap).
        layer.enabled: true
        layer.effect: MultiEffect { shadowEnabled: true; shadowColor: "#3dff7a"; shadowBlur: 0.35; shadowOpacity: 0.55
                                    shadowHorizontalOffset: 0; shadowVerticalOffset: 0 }

        Row {
            x: 0
            width: parent.width
            KText { id: head; text: "┌─ KINORA v" + Prefs.version + " "; color: Theme.muted; font.pixelSize: 14 }
            KText {   // the rule: as many ─ as fit, cut at the edge
                width: parent.width - head.width - tail.width; clip: true
                text: "─".repeat(400); elide: Text.ElideNone
                color: Theme.muted; font.pixelSize: 14
            }
            KText { id: tail; text: " [ " + nav.counts + " ] ─┐"; color: Theme.muted; font.pixelSize: 14 }
        }
        Item {
            width: parent.width; height: row.height
            Flow {
                id: row
                x: -6   // tab text lines up with the header (tabs have 6 px inside)
                width: parent.width + 16 - (side.visible ? side.width + 8 : 0)
                spacing: 6
                Tab {
                    visible: !!nav.shell && nav.shell.settings
                    label: "[←] Back"
                    onActivated: nav.shell.settings = false
                }
                Repeater {
                    model: nav.shell && nav.shell.settings ? nav.tabs : []
                    Tab {
                        required property string modelData
                        label: modelData
                        on: nav.shell.tab === modelData
                        onActivated: nav.shell.tab = modelData
                    }
                }
                Repeater {
                    model: nav.shell && !nav.shell.settings ? nav.sections : []
                    Tab {
                        required property var modelData
                        label: modelData[1]
                        key: modelData[0]
                        on: nav.shell.section === modelData[2] && !nav.shell.search
                        onActivated: nav.go(modelData[2])
                    }
                }
            }
            Row {
                id: side
                anchors.right: parent.right; anchors.rightMargin: -6
                spacing: 8
                visible: !!nav.shell && !nav.shell.settings
                Tab { label: "[/]search"; key: "/"; on: !!nav.shell && nav.shell.search !== ""; onActivated: nav.shell.focusSearch() }
                Tab { label: "[,]settings"; key: ","; onActivated: nav.shell.openSettings() }
            }
        }
    }
}
