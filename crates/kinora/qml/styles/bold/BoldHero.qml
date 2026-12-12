import QtQuick
import app.kinora

// Bold's Home hero: the text on the cream page on the left, the picture on the right in an
// outlined box with a hard shadow. A black tag over the title, Bold buttons, an outlined progress bar.
Item {
    id: hero
    property var page: null
    width: page ? page.width : 0
    readonly property var t: page ? page.hero : null
    readonly property var it: page ? page.item : null
    readonly property int pad: 40
    readonly property int gap: 32
    visible: !!t
    height: !t ? (chips.visible ? chips.y + chips.height + pad : 0) : Math.max(copy.y + copy.height, frame.y + frame.height + 8) + 28   // as Home's shelves

    // Device chips; the text starts under them.
    Loader {
        id: chips
        active: !!hero.page && hero.page.shell.sharePeers.length > 0
        visible: active
        x: hero.pad; y: 102 + Theme.barShift   // 120 from the top with barTop 40, as the sidebar
        width: hero.width - 2 * hero.pad
        sourceComponent: DeviceChips { shell: hero.page.shell; width: chips.width }
    }
    readonly property int textTop: chips.visible ? chips.y + chips.height + 24 : 102 + Theme.barShift

    // The picture: the backdrop, else the poster.
    readonly property bool wide: !!t && !!t.backdropFile
    Item {
        id: frame
        visible: !!hero.t
        width: Math.min(hero.wide ? 520 : 300, Math.round((hero.width - 2 * hero.pad) * (hero.wide ? 0.5 : 0.34)))
        height: Math.round(width * (hero.wide ? 9 / 16 : 1.5))
        x: hero.width - hero.pad - width - 6; y: hero.textTop + 6
        Rectangle { x: 8; y: 8; width: parent.width; height: parent.height; color: Theme.text }
        Rectangle { anchors.fill: parent; color: Theme.card }
        Poster {
            anchors { fill: parent; margins: 3 }
            radius: 0
            source: !hero.t ? "" : hero.t.backdropFile ? Library.images + hero.t.backdropFile
                    : hero.t.posterFile ? Library.images + hero.t.posterFile : ""
            name: hero.t ? hero.t.name : ""
            decodeWidth: 1040
        }
        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 3; border.color: Theme.text }
    }

    Column {
        id: copy
        visible: !!hero.t
        x: hero.pad; y: hero.textTop
        width: frame.x - hero.gap - x
        spacing: 0
        Notice { bottomPadding: 14 }
        Rectangle {   // the kicker: black tag with yellow capitals
            width: kick.implicitWidth + 16; height: 26
            color: Theme.text
            KText {
                id: kick
                anchors.centerIn: parent
                text: !hero.t ? "" : !hero.t.continuing ? "Recently added"
                      : hero.it && hero.it.season != null ? "Continue · S" + hero.it.season + " E" + hero.it.episode
                      : "Continue watching"
                color: "#ffd23f"
                font.family: Theme.display; font.pixelSize: 12; font.letterSpacing: 0.6; font.capitalization: Font.AllUppercase
            }
        }
        Text {
            width: parent.width
            topPadding: 14; bottomPadding: 14
            text: hero.t ? hero.t.name : ""
            color: Theme.text
            font.family: Theme.display; font.capitalization: Font.AllUppercase; font.letterSpacing: -1.5
            font.pixelSize: Math.round(Math.min(72, Math.max(40, width / 6.5)))
            lineHeight: 0.95
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        KText {
            width: parent.width
            text: {
                const h = hero.t, i = hero.it
                if (!h) return ""
                const parts = []
                if (h.kind === "series") {
                    if (i && i.name) parts.push(i.name)
                } else {
                    if (h.year) parts.push(h.year)
                    if (h.rating) parts.push("★ " + h.rating.toFixed(1))
                    parts.push(...h.genres.slice(0, 3))
                }
                if (i && i.duration > 0) parts.push(hero.page.minutes(i.duration))
                return parts.join(" · ")
            }
            color: Theme.text
            font.pixelSize: 14; font.weight: Font.Bold
        }
        KText {
            width: parent.width
            topPadding: 12; bottomPadding: 24
            text: hero.t ? (hero.it && hero.it.overview) || hero.t.overview : ""
            visible: text !== ""
            color: Theme.soft
            font.pixelSize: 15
            lineHeight: 1.25
            wrapMode: Text.Wrap
            maximumLineCount: 3
        }
        Item { width: 1; height: 20; visible: !(hero.t && ((hero.it && hero.it.overview) || hero.t.overview)) }
        Row {
            spacing: 16
            KButton {
                accent: true
                implicitHeight: 44
                iconName: "play"
                text: hero.page && hero.page.started ? "Resume · " + hero.page.minutes(hero.it.duration - hero.it.position) + " left"
                                                     : "Play" + (hero.it && hero.it.code ? " " + hero.it.code : "")
                onClicked: Library.play(hero.t.id, hero.it ? hero.it.path : "", false)
            }
            KButton {
                visible: !!hero.page && hero.page.started
                implicitHeight: 44
                text: "Start over"
                onClicked: Library.play(hero.t.id, hero.it.path, true)
            }
        }
        Item { width: 1; height: 24; visible: !!hero.page && hero.page.started }
        Rectangle {   // how far: an outlined bar, filled black
            visible: !!hero.page && hero.page.started
            width: Math.min(parent.width, 320); height: 14
            color: Theme.card
            border.width: 3; border.color: Theme.text
            Rectangle {
                x: 3; y: 3; height: parent.height - 6
                width: (parent.width - 6) * (hero.it ? Math.max(0, Math.min(1, hero.it.fraction)) : 0)
                color: "#ff5c39"
            }
        }
    }
}
