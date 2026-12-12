import QtQuick
import app.kinora

// Magazine's lead story: a 16:9 picture (backdrop, else poster) on the left, on the right a red
// kicker, a big serif headline, the overview as serif body text and links to resume, start over
// and open the details. Stacked when narrow. Used on Home and above the Movies and Series grids.
Item {
    id: story
    property var shell
    property var lead: null
    readonly property var item: lead && lead.resume >= 0 ? lead.items[lead.resume] : null
    readonly property bool started: !!item && item.inProgress
    visible: !!lead
    readonly property bool wide: width >= 760
    readonly property int picWidth: wide ? Math.round((width - 34) * 1.3 / 2.3) : width
    height: !visible ? 0 : wide ? Math.max(pic.height, copy.height) : pic.height + 24 + copy.height

    Item {
        id: pic
        width: story.picWidth; height: Math.round(width * 9 / 16)
        clip: true
        Rectangle { anchors.fill: parent; color: Theme.side }
        Image {
            anchors.fill: parent
            source: !story.lead ? "" : story.lead.backdropFile ? Library.images + story.lead.backdropFile
                  : story.lead.posterFile ? Library.images + story.lead.posterFile : ""
            fillMode: Image.PreserveAspectCrop
            verticalAlignment: Image.AlignTop
            asynchronous: true
            sourceSize.width: 1280
            opacity: picHover.hovered ? 0.9 : 1
        }
        // How far in: a red line along the picture's foot, as on the cards.
        Rectangle {
            visible: story.started && story.item.fraction > 0
            anchors.bottom: parent.bottom
            width: story.item ? parent.width * story.item.fraction : 0; height: 4
            color: Theme.accent
        }
        HoverHandler { id: picHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: story.shell.activate(story.lead) }
    }

    Column {
        id: copy
        x: story.wide ? pic.width + 34 : 0
        y: story.wide ? 0 : pic.height + 24
        width: story.width - x
        spacing: 0
        KText {
            width: parent.width
            text: !story.lead ? "" : !story.lead.continuing ? "Recently added"
                  : story.item && story.item.season != null ? "Continue · Season " + story.item.season + ", Episode " + story.item.episode
                  : "Continue watching"
            color: Theme.accent
            font.pixelSize: 11; font.weight: Font.DemiBold; font.letterSpacing: 2; font.capitalization: Font.AllUppercase
        }
        Text {
            width: parent.width
            topPadding: 10; bottomPadding: 12
            text: story.lead ? story.lead.name : ""
            color: Theme.text
            font.family: Theme.display; font.weight: Font.Medium
            font.pixelSize: Math.round(Math.min(56, Math.max(34, story.width / 24)))
            lineHeight: 1.05
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        Text {
            width: parent.width
            text: {
                const l = story.lead, i = story.item
                if (!l) return ""
                const parts = l.kind === "series" ? [i && i.name ? i.name : ""] : [l.year ? String(l.year) : "", ...l.genres.slice(0, 3)]
                if (i && i.duration > 0) parts.push(Math.max(1, Math.round(i.duration / 60)) + " min")
                return parts.filter(s => s).join(" · ")
            }
            visible: text !== ""
            bottomPadding: 12
            color: Theme.muted
            font.family: Theme.display; font.italic: true; font.pixelSize: 14
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        Text {
            width: parent.width
            text: story.lead ? (story.item && story.item.overview) || story.lead.overview || "" : ""
            visible: text !== ""
            bottomPadding: 16
            color: Theme.soft
            font.family: Theme.display; font.pixelSize: 16
            lineHeight: 1.4
            wrapMode: Text.Wrap
            maximumLineCount: 6
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        Row {
            spacing: 24
            MagazineLink {
                text: story.started ? "Resume at " + Theme.time(story.item.position) + " →"
                                   : "Play" + (story.item && story.item.code ? " " + story.item.code : "") + " →"
                onActivated: Library.play(story.lead.id, story.item ? story.item.path : "", false)
            }
            MagazineLink {
                visible: story.started
                text: "Start over"
                quiet: true
                onActivated: Library.play(story.lead.id, story.item.path, true)
            }
            MagazineLink {
                text: "Details"
                quiet: true
                onActivated: story.shell.activate(story.lead)
            }
        }
    }
}
