import QtQuick
import QtQuick.Effects
import app.kinora

// Cinema's banner (Home, Movies, Series): a title's backdrop edge to edge, fading from the page
// colour on the left, with an amber kicker, the serif name, facts, two lines of story, square
// Resume / Start over / Details buttons and an amber progress line.
Item {
    id: h
    property var shell: null
    property var title: null
    // The kicker when the title is not being watched ("Recently added", "Featured film").
    property string fallback
    readonly property var item: title && title.resume >= 0 ? title.items[title.resume] : null
    readonly property bool started: !!item && item.inProgress
    height: title ? copy.y + copy.height + 56 : 0
    visible: !!title
    clip: true

    function length(s) {
        const m = Math.max(1, Math.round(s / 60))
        return m >= 60 ? Math.floor(m / 60) + "h " + (m % 60) + "m" : m + " min"
    }

    Image {
        id: art
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
        width: parent.width * 0.75
        source: !h.title ? "" : h.title.backdropFile ? Library.images + h.title.backdropFile
                : h.title.posterFile ? Library.images + h.title.posterFile : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: 1600
        // A poster is only a blurred glow behind the words; a backdrop is shown as it is.
        layer.enabled: !!h.title && !h.title.backdropFile
        layer.effect: MultiEffect { blurEnabled: true; blur: 1; blurMax: 48; brightness: -0.1 }
    }
    Rectangle {   // from the page colour on the left, where the words are
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.bg }
            GradientStop { position: 0.3; color: Theme.bg }
            GradientStop { position: 0.62; color: Theme.alpha(Theme.bg, 0.35) }
            GradientStop { position: 1; color: Theme.alpha(Theme.bg, 0.05) }
        }
    }
    Rectangle {   // and into the page at the bottom
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.7; color: "transparent" }
            GradientStop { position: 1; color: Theme.bg }
        }
    }

    Column {
        id: copy
        x: 40; y: 56
        width: Math.min(580, h.width - 80)
        KText {
            width: parent.width
            text: {
                const t = h.title, i = h.item
                if (!t) return ""
                if (!t.continuing) return h.fallback
                if (!h.started) return "Continue watching"
                const ep = i.season != null ? "S" + i.season + " · E" + i.episode + "  ·  " : ""
                return "Continue  ·  " + ep + h.length(i.duration - i.position) + " left"
            }
            color: Theme.accent
            font.pixelSize: 11; font.weight: Font.DemiBold; font.letterSpacing: 2.5; font.capitalization: Font.AllUppercase
        }
        Text {
            width: parent.width
            topPadding: 12; bottomPadding: 12
            text: h.title ? h.title.name : ""
            color: Theme.text
            font.family: Theme.display; font.weight: Font.Medium; font.letterSpacing: -1
            font.pixelSize: Math.round(Math.min(64, Math.max(40, h.width / 19)))
            lineHeight: 1.0
            wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        KText {
            width: parent.width
            text: {
                const t = h.title
                if (!t) return ""
                const parts = []
                if (t.year) parts.push(t.year)
                if (t.rating) parts.push("★ " + t.rating.toFixed(1))
                if (t.kind === "series") parts.push(t.items.length + (t.items.length === 1 ? " episode" : " episodes"))
                else if (h.item && h.item.duration > 0) parts.push(h.length(h.item.duration))
                parts.push(...(t.genres || []).slice(0, 3))
                return parts.join("   ·   ")
            }
            visible: text !== ""
            color: Theme.muted
            font.pixelSize: 13; font.letterSpacing: 0.3
        }
        KText {
            width: Math.min(parent.width, 520)
            topPadding: 12
            text: h.title ? (h.item && h.item.overview) || h.title.overview || "" : ""
            visible: text !== ""
            color: Theme.soft
            font.pixelSize: 14
            lineHeight: 1.3
            wrapMode: Text.Wrap; maximumLineCount: 2
        }
        Item { width: 1; height: 24 }
        Row {
            spacing: 8
            CinemaButton {
                filled: true; iconName: "play"
                enabled: !!h.title && !h.title.offline
                text: h.started ? "Resume" : h.item && h.item.code ? "Play " + h.item.code : "Play"
                onClicked: Library.play(h.title.id, h.item ? h.item.path : "", false)
            }
            CinemaButton {
                visible: h.started
                text: "Start over"
                onClicked: Library.play(h.title.id, h.item.path, true)
            }
            CinemaButton {
                text: "Details"
                onClicked: h.shell.detail = h.title.id
            }
        }
        Item { width: 1; height: 16; visible: h.started }
        Rectangle {
            visible: h.started
            width: 320; height: 2
            color: Theme.alpha(Theme.text, 0.18)
            Rectangle { width: parent.width * (h.item ? Math.min(1, h.item.fraction) : 0); height: parent.height; color: Theme.accent }
        }
    }
    // The title's menu (Details, Fix Match, Mark as Watched …) on a right click.
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: if (h.shell && h.title) h.shell.titleMenu(h.title) }
}
