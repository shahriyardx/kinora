import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Effects
import app.kinora

// Title details (TitleDetail.swift) with the backdrop as the hero.
Flickable {
    acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
    id: page
    property var shell
    property var title
    contentHeight: content.y + content.height + 40   // content starts 150 px down
    clip: true
    ScrollBar.vertical: ScrollBar {}

    readonly property var resume: title.resume >= 0 ? title.items[title.resume] : null
    readonly property var seasons: [...new Set(title.items.filter(i => i.season != null).map(i => i.season))].sort((a, b) => a - b)
    property int season: resume && resume.season != null ? resume.season : seasons.length ? seasons[0] : 1
    readonly property int current: seasons.includes(season) ? season : seasons.length ? seasons[0] : 1
    readonly property var episodes: title.items.filter(i => (i.season != null ? i.season : seasons.length ? seasons[0] : 1) === current)
    readonly property var pal: JSON.parse(Library.palettes)[title.id] || null
    readonly property color accent: pal ? Theme.posterAccent(pal.accent) : Theme.accent
    Component.onCompleted: Library.wantPalette(title.id)

    function meta() {
        const t = title, parts = []
        if (t.year) parts.push(t.year)
        if (t.rating) parts.push("★ " + t.rating.toFixed(1))
        parts.push(...t.genres.slice(0, 3))
        if (t.status === "notFound" && !t.remote) parts.push("No match found. Right-click the poster → Fix Match.")
        if (t.status === "pending") parts.push("Waiting for metadata")
        return parts.join(" · ")
    }

    // Backdrop (not in a style without one: KStyle.titleBackdrop)
    Item {
        visible: Theme.st.titleBackdrop
        width: page.width; height: 480
        // A style's mask fades the picture into its backdrop (Theme.st.heroMask).
        layer.enabled: !!Theme.st.heroMask
        layer.effect: MultiEffect { maskEnabled: true; maskSource: backMask.item; maskThresholdMin: 0.5; maskSpreadAtMin: 1 }
        Loader { id: backMask; anchors.fill: parent; sourceComponent: Theme.st.heroMask; onLoaded: item.fadeFrom = 0.45 }
        Rectangle { anchors.fill: parent; color: page.pal ? Theme.posterTint(page.pal.tint) : Theme.bg }
        Image {
            anchors.fill: parent
            source: page.title.backdropFile ? Library.images + page.title.backdropFile : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1280
            opacity: 0.55
            layer.enabled: Theme.st.grayImages
            layer.effect: MultiEffect { saturation: -1 }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.alpha(Theme.bg, 0.2) }
                GradientStop { position: 1; color: Theme.bg }
            }
        }
    }

    Column {
        id: content
        x: 40; y: (Theme.st.titleBackdrop ? 150 : 96) + Theme.barShift
        width: page.width - 80
        spacing: 26

        Row {
            spacing: 28
            Item {
                width: 210; height: 315
                Rectangle { visible: Theme.st.softShadows && Theme.st.hardShadow === 0; anchors.fill: parent; anchors.topMargin: 8; radius: Theme.r(18); color: Qt.rgba(0, 0, 0, 0.35) }
                // A style's hard shadow and outline (KStyle.hardShadow, outline).
                Rectangle { visible: Theme.st.hardShadow > 0; x: 2 * Theme.st.hardShadow; y: x; width: parent.width; height: parent.height; color: Theme.text }
                Poster {
                    anchors.fill: parent
                    radius: Theme.r(18)
                    source: page.title.posterFile ? Library.images + page.title.posterFile : ""
                    name: page.title.name
                }
                Rectangle { visible: Theme.st.outline > 0; anchors.fill: parent; color: "transparent"; border.width: Theme.st.outline; border.color: Theme.text }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.titleMenu(page.title) }
            }
            Column {
                width: content.width - 238
                spacing: 12
                Item { width: 1; height: 40 }
                Text {
                    width: parent.width
                    text: page.title.name
                    color: Theme.text
                    font.family: Theme.display; font.pixelSize: 46; font.weight: Theme.st.headingWeight; font.capitalization: Theme.st.headingCaps; font.letterSpacing: -1.2 * Theme.st.headingTracking
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
                KText { width: parent.width; text: page.meta(); color: Theme.muted; wrapMode: Text.Wrap }
                KText {
                    width: Math.min(parent.width, 640)
                    visible: text !== ""
                    text: page.title.overview
                    color: Theme.soft
                    font.family: Theme.st.proseFont || Theme.ui
                    font.pixelSize: 15
                    lineHeight: 1.25
                    wrapMode: Text.Wrap
                }
                KText {
                    width: parent.width
                    visible: page.title.cast.length > 0
                    text: "Starring " + page.title.cast.slice(0, 5).join(", ")
                    color: Theme.muted
                    font.pixelSize: 13
                    wrapMode: Text.Wrap
                }
                Item { width: 1; height: 2 }
                KButton {
                    visible: !!page.resume
                    enabled: !!page.resume && !page.resume.offline
                    accent: true
                    implicitHeight: 44
                    iconName: "play"
                    // Mac: "Resume", or "Play" with the episode code.
                    text: page.resume ? (page.resume.inProgress ? "Resume" : "Play" + (page.resume.code ? " " + page.resume.code : "")) : ""
                    onClicked: Library.play(page.title.id, page.resume.path, false)
                }
            }
        }

        Flow {
            visible: page.title.kind === "series" && page.seasons.length > 1
            width: parent.width
            spacing: 8
            Repeater {
                model: page.seasons
                AbstractButton {
                    id: pill
                    required property int modelData
                    readonly property bool on: page.current === modelData
                    implicitHeight: 34; implicitWidth: label.implicitWidth + 30
                    hoverEnabled: true
                    // Theme.st.lineButtons (Swiss): 1 px boxes in the text colour, the picked one filled with it.
                    background: Rectangle {
                        radius: Theme.r(17)
                        // Theme.st.outline (Bold): an outlined box, the picked one filled with the text colour.
                        border.width: Theme.st.lineButtons ? 1 : Theme.st.outline; border.color: Theme.text
                        color: Theme.st.lineButtons ? (pill.on ? Theme.text : pill.hovered ? Theme.hover : "transparent")
                             : Theme.st.outline > 0 ? (pill.on ? Theme.text : pill.hovered ? Theme.hover : Theme.card)
                             : pill.on ? Theme.alpha(page.accent, 0.18) : pill.hovered ? Theme.alpha(Theme.ink, 0.1) : Theme.card
                    }
                    contentItem: KText { id: label; text: "Season " + pill.modelData
                                         color: pill.on ? (Theme.st.lineButtons ? Theme.bg : Theme.st.outline > 0 ? Theme.card : page.accent) : Theme.text
                                         font.weight: Font.DemiBold; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
                    onClicked: page.season = modelData
                }
            }
        }

        Column {
            visible: page.title.kind === "series"
            width: parent.width
            spacing: 10
            Repeater {
                model: page.title.kind === "series" ? page.episodes : []
                Rectangle {
                    id: ep
                    required property var modelData
                    width: parent.width; height: 110
                    opacity: modelData.offline ? 0.35 : 1
                    radius: Theme.r(18)
                    color: hov.hovered ? (Theme.st.highlight.a > 0 ? Theme.hover : Theme.alpha(Theme.ink, 0.08)) : Theme.card
                    border.width: Theme.st.outline; border.color: Theme.line
                    Poster {
                        id: still
                        x: 10; y: 10; width: 160; height: 90
                        radius: Theme.r(12)
                        decodeWidth: 320
                        source: ep.modelData.stillFile ? Library.images + ep.modelData.stillFile : ""
                        name: ""
                    }
                    Icon { anchors.centerIn: still; name: "play"; size: 20; opacity: 0.6; visible: !still.ready }
                    Bar {
                        visible: ep.modelData.inProgress
                        anchors { left: still.left; right: still.right; bottom: still.bottom; margins: 6 }
                        value: ep.modelData.fraction
                        fill: Theme.text
                    }
                    Column {
                        x: 186; anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - 56
                        spacing: 4
                        KText {
                            width: parent.width
                            // "3. Title" from TMDB; "Episode 3" without one; the file name only when even the number is unknown.
                            text: ep.modelData.name ? (ep.modelData.episode != null ? ep.modelData.episode + ". " : "") + ep.modelData.name
                                : ep.modelData.episode != null ? "Episode " + ep.modelData.episode : ep.modelData.file
                            font.pixelSize: 15; font.weight: Font.DemiBold
                        }
                        KText {
                            width: parent.width
                            visible: !!ep.modelData.overview
                            text: ep.modelData.overview || ""
                            color: Theme.muted
                            font.pixelSize: 13
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                        }
                    }
                    Icon {
                        visible: ep.modelData.watched
                        anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                        name: "circle-check"; size: 20; opacity: 0.6
                    }
                    // An episode on another device: its name (and "is off" while it cannot play).
                    Row {
                        visible: ep.modelData.device !== ""
                        anchors { right: parent.right; rightMargin: 52; top: parent.top; topMargin: 12 }
                        spacing: 5
                        Icon { name: "monitor"; size: 13; opacity: 0.7; anchors.verticalCenter: parent.verticalCenter }
                        KText { text: ep.modelData.deviceName + (ep.modelData.offline ? " is off" : ""); color: Theme.muted; font.pixelSize: 12
                                anchors.verticalCenter: parent.verticalCenter }
                    }
                    HoverHandler { id: hov; cursorShape: ep.modelData.offline ? Qt.ArrowCursor : Qt.PointingHandCursor }
                    TapHandler { id: tap; enabled: !ep.modelData.offline; onTapped: Library.play(page.title.id, ep.modelData.path, false) }
                    TapHandler { acceptedButtons: Qt.RightButton; onTapped: page.shell.episodeMenu(page.title, ep.modelData) }
                    scale: tap.pressed ? 0.98 : 1
                    Behavior on scale { NumberAnimation { duration: 120 } }
                }
            }
        }
    }
}
