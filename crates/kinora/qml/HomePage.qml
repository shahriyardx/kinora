import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Effects
import QtQuick.Shapes
import app.kinora

// Home (the Mac "Continue Watching" section): a hero for the newest title in progress, then rows.
Flickable {
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    id: page
    property var shell
    contentHeight: content.height + 40
    clip: true
    ScrollBar.vertical: ScrollBar {}

    readonly property var media: shell.shown.filter(t => t.kind !== "video")
    readonly property var continuing: media.filter(t => t.continuing).sort((a, b) => b.lastPlayedMs - a.lastPlayedMs)
    readonly property var recent: media.slice().reverse().slice(0, 24)
    readonly property var hero: continuing.length ? continuing[0] : recent[0]
    readonly property var item: hero && hero.resume >= 0 ? hero.items[hero.resume] : null
    readonly property bool started: !!item && item.inProgress
    readonly property var pal: JSON.parse(Library.palettes)[hero ? hero.id : ""] || null
    readonly property color accent: pal ? Theme.posterAccent(pal.accent) : Theme.accent
    onHeroChanged: if (hero) Library.wantPalette(hero.id)
    Component.onCompleted: if (hero) Library.wantPalette(hero.id)

    function minutes(s) { return Math.max(1, Math.round(s / 60)) + " min" }

    Column {
        id: content
        width: page.width

        // A style's own hero (Theme.st.hero) instead of the one below. It gets `page`.
        Loader {
            id: styledHero
            width: parent.width; height: item ? item.height : 0   // 0 again when a style drops its hero
            sourceComponent: Theme.st.hero
            onLoaded: item.page = page
        }
        // Hero
        Item {
            id: heroBox
            visible: !styledHero.item
            width: parent.width; height: Math.max(520, copy.height + 160) + Theme.barShift + (Theme.st.heroMask ? 80 : 0)
            // A style's mask fades the hero into its backdrop (Theme.st.heroMask).
            layer.enabled: !!Theme.st.heroMask
            layer.effect: MultiEffect { maskEnabled: true; maskSource: heroMask.item; maskThresholdMin: 0.5; maskSpreadAtMin: 1 }
            Loader {
                id: heroMask
                anchors.fill: parent
                sourceComponent: Theme.st.heroMask
                onLoaded: item.fadeFrom = Qt.binding(() => (copy.y + copy.height + 10) / heroBox.height)
            }
            Rectangle { anchors.fill: parent; color: page.pal ? Theme.posterTint(page.pal.tint) : Theme.bg }
            Image {
                id: art
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                width: parent.width * 0.72
                source: !page.hero ? "" : page.hero.backdropFile ? Library.images + page.hero.backdropFile
                        : page.hero.posterFile ? Library.images + page.hero.posterFile : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                sourceSize.width: 1280
                opacity: 0.9
                // A poster is only a blurred glow; a backdrop is shown as it is (grey in Theme.st.grayImages).
                layer.enabled: !!page.hero && !page.hero.backdropFile || Theme.st.grayImages
                layer.effect: MultiEffect { blurEnabled: !!page.hero && !page.hero.backdropFile; blur: 1; blurMax: 64
                                            saturation: Theme.st.grayImages ? -1 : 0 }
            }
            Rectangle {   // soften the picture's left edge
                anchors { left: art.left; top: art.top; bottom: art.bottom }
                width: art.width * 0.5
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: page.pal ? Theme.posterTint(page.pal.tint) : Theme.bg }
                    GradientStop { position: 1; color: "transparent" }
                }
            }
            Shape {   // ambient glow in the poster's colour
                visible: !!page.hero && !Theme.st.grayImages
                anchors.fill: parent
                opacity: art.status === Image.Ready ? 0.35 : 0.8
                ShapePath {
                    strokeColor: "transparent"
                    fillGradient: RadialGradient {
                        centerX: heroBox.width * 0.75; centerY: heroBox.height * 0.3
                        focalX: centerX; focalY: centerY
                        centerRadius: heroBox.width * 0.42; focalRadius: 0
                        GradientStop { position: 0; color: Theme.alpha(page.accent, 0.75) }
                        GradientStop { position: 0.45; color: Theme.alpha(page.accent, 0.22) }
                        GradientStop { position: 1; color: "transparent" }
                    }
                    PathRectangle { width: heroBox.width; height: heroBox.height }
                }
            }
            Rectangle {   // fade to the left, where the text is
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.alpha(Theme.bg, 0.95) }
                    GradientStop { position: 0.45; color: Theme.alpha(Theme.bg, 0.4) }
                    GradientStop { position: 0.7; color: "transparent" }
                }
            }
            Rectangle {   // and to the bottom
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.6; color: "transparent" }
                    GradientStop { position: 1; color: Theme.bg }
                }
            }

            DeviceChips { shell: page.shell; x: 40; y: 94 + Theme.barShift; width: parent.width - 80 }
            Column {
                id: copy
                visible: !!page.hero
                x: 40; y: 140 + Theme.barShift
                width: Math.min(600, parent.width - 80)
                spacing: 0
                Notice { bottomPadding: 14 }
                KText {
                    width: parent.width
                    text: !page.hero ? "" : !page.hero.continuing ? "Recently added"
                          : page.item && page.item.season != null ? "Continue · Season " + page.item.season + ", Episode " + page.item.episode
                          : "Continue watching"
                    color: page.accent
                    font.pixelSize: 13; font.weight: Font.DemiBold; font.letterSpacing: 0.8; font.capitalization: Font.AllUppercase
                }
                Text {
                    width: parent.width
                    topPadding: 14; bottomPadding: 16
                    text: page.hero ? page.hero.name : ""
                    color: Theme.text
                    font.family: Theme.display; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -2.5 * Theme.st.headingTracking
                    font.pixelSize: Math.min(84, Math.max(48, page.width / 13))
                    lineHeight: 0.95
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
                KText {
                    width: parent.width
                    text: {
                        const h = page.hero, i = page.item
                        if (!h) return ""
                        const parts = []
                        if (h.kind === "series") {
                            if (i && i.name) parts.push(i.name)
                        } else {
                            if (h.year) parts.push(h.year)
                            if (h.rating) parts.push("★ " + h.rating.toFixed(1))
                            parts.push(...h.genres.slice(0, 3))
                        }
                        if (i && i.duration > 0) parts.push(page.minutes(i.duration))
                        return parts.join(" · ")
                    }
                    color: Theme.muted
                    font.pixelSize: 15
                }
                KText {
                    width: Math.min(parent.width, 480)
                    topPadding: 14; bottomPadding: 26
                    text: page.hero ? (page.item && page.item.overview) || page.hero.overview : ""
                    visible: text !== ""
                    color: Theme.soft
                    font.pixelSize: 16
                    lineHeight: 1.25
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                }
                Item { width: 1; height: 20; visible: !(page.hero && ((page.item && page.item.overview) || page.hero.overview)) }
                Row {
                    spacing: 12
                    AbstractButton {
                        id: play
                        implicitHeight: 46; implicitWidth: playRow.implicitWidth + 44
                        hoverEnabled: true
                        // Theme.st.heroPlayAccent: the accent colour instead of the text colour.
                        readonly property color fill: Theme.st.heroPlayAccent ? Theme.accent : Theme.text
                        readonly property color ink: Theme.st.heroPlayAccent ? Theme.accentInk : Theme.bg
                        background: Rectangle { radius: Theme.r(10); color: play.hovered ? Theme.alpha(play.fill, 0.88) : play.fill }
                        contentItem: Item {
                            Row {
                                id: playRow
                                anchors.centerIn: parent
                                spacing: 10
                                Icon { name: "play"; size: 15; tint: play.ink; anchors.verticalCenter: parent.verticalCenter }
                                KText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: play.ink
                                    font.pixelSize: 15; font.weight: Font.DemiBold
                                    text: page.started ? "Resume · " + page.minutes(page.item.duration - page.item.position) + " left"
                                                       : "Play" + (page.item && page.item.code ? " " + page.item.code : "")
                                }
                            }
                        }
                        scale: pressed ? 0.96 : 1
                        onClicked: Library.play(page.hero.id, page.item ? page.item.path : "", false)
                    }
                    AbstractButton {
                        id: over
                        visible: page.started
                        implicitHeight: 46; implicitWidth: overText.implicitWidth + 44
                        hoverEnabled: true
                        // Theme.st.lineButtons (Swiss): a 1 px box in the text colour.
                        background: Rectangle { radius: Theme.r(10); border.width: Theme.st.lineButtons ? 1 : 0; border.color: Theme.text
                                                color: Theme.st.lineButtons ? (over.hovered ? Theme.hover : "transparent") : Theme.alpha(page.accent, over.hovered ? 0.2 : 0.12) }
                        contentItem: KText { id: overText; text: "Start over"; color: Theme.st.lineButtons ? Theme.text : page.accent; font.pixelSize: 15; font.weight: Font.DemiBold
                                             horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
                        scale: pressed ? 0.96 : 1
                        onClicked: Library.play(page.hero.id, page.item.path, true)
                    }
                }
                Item { width: 1; height: 22; visible: page.started }
                Bar {
                    visible: page.started
                    width: 360
                    value: page.item ? page.item.fraction : 0
                    fill: page.accent
                }
            }
        }

        Shelf { shell: page.shell; heading: "Continue watching"; list: page.continuing.slice(1) }
        Shelf { shell: page.shell; heading: "Recently added"; list: page.recent }
    }

    // Empty: nothing to watch here (for the chosen device), and what to do about it.
    Column {
        readonly property var peer: page.shell.sharePeers.find(p => p.id === page.shell.device) || null
        readonly property bool hasVideos: page.shell.shown.length > 0
        visible: !page.hero
        y: Math.max(170, (page.height - height) / 2)
        x: (page.width - width) / 2
        width: Math.min(page.width - 80, 440)
        spacing: 12
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: parent.peer ? "monitor" : "film"; size: 48; opacity: 0.45 }
        KText {
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            font.pixelSize: 20; font.weight: Font.DemiBold
            text: parent.peer ? "No films or series from " + parent.peer.name
                : page.shell.device === "local" ? "No films or series on this device"
                : "Nothing to watch yet"
        }
        KText {
            width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
            color: Theme.muted
            text: parent.hasVideos ? "Its videos are under Videos."
                : parent.peer ? parent.peer.name + " shares none yet. On that computer, add a folder or turn on Movies and Series in Settings → Sharing."
                : "Add a folder with your films and series. Kinora finds posters and details, and keeps the folder in sync."
        }
        Row {
            visible: !parent.peer && !parent.hasVideos
            anchors.horizontalCenter: parent.horizontalCenter
            topPadding: 6
            spacing: 10
            KButton { accent: true; implicitHeight: 42; iconName: "folder"; text: "Add Folder"; onClicked: page.shell.addFolder() }
            KButton { implicitHeight: 42; text: "Add Files"; onClicked: page.shell.addFiles() }
        }
        KButton {
            visible: parent.hasVideos
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Open Videos"; onClicked: page.shell.section = "videos"
        }
    }

    component Shelf: Column {
        id: row
        property var shell
        property string heading
        property var list: []
        visible: list.length > 0
        x: 40
        width: parent.width - 40
        spacing: 0
        bottomPadding: 28
        Text {
            text: row.heading
            color: Theme.text
            font.family: Theme.display; font.pixelSize: Theme.st.shelfSize; font.weight: Theme.st.shelfWeight; font.italic: Theme.st.shelfItalic
            textFormat: Text.PlainText
        }
        // As many cards as fit the width, then the next row (no sideways scrolling).
        Grid {
            id: g
            width: parent.width - 40
            topPadding: 14
            readonly property int gap: 18
            columns: Math.max(1, Math.floor((width + gap) / (156 + gap)))
            readonly property int cardWidth: Math.min(200, Math.floor((width + gap) / columns - gap))
            columnSpacing: gap
            rowSpacing: 26
            Repeater {
                model: row.list
                PosterCard {
                    required property var modelData
                    title: modelData
                    posterWidth: g.cardWidth
                    onClicked: row.shell.activate(title)
                    onMenu: row.shell.titleMenu(title)
                }
            }
        }
    }
}
