import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Catppuccin's poster card: a thin surface0 ring, a soft mauve ring and glow on hover, a peach
// resume bar and a green watched check. Device badge and download pill as in PosterCard.
Item {
    id: root
    property var card
    readonly property var c: Theme.sCatppuccin.cp
    readonly property bool hot: !!card && card.hovered
    readonly property int rad: Theme.r(12)

    Item {
        visible: !!root.card
        width: root.width; height: root.height
        y: root.hot ? -3 : 0
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        // Glow under the poster while hovered.
        Rectangle {
            anchors.fill: art
            anchors.margins: -6
            anchors.topMargin: 2; anchors.bottomMargin: -8
            radius: root.rad + 6
            color: Theme.alpha(root.c.mauve, root.c.light ? 0.16 : 0.13)
            opacity: root.hot ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 200 } }
        }
        Poster {
            id: art
            width: root.card ? root.card.posterWidth : 0; height: Math.round(width * Theme.st.posterAspect)
            radius: root.rad
            source: root.card && root.card.title.posterFile ? Library.images + root.card.title.posterFile : ""
            name: root.card ? root.card.title.name : ""
            decodeWidth: 320
        }
        // Ring: 1 px surface0, 2 px mauve on hover.
        Rectangle {
            anchors.fill: art
            anchors.margins: root.hot ? -2 : -1
            radius: root.rad - anchors.margins
            color: "transparent"
            border.width: root.hot ? 2 : 1
            border.color: root.hot ? root.c.mauve : root.c.surface0
        }
        Bar {
            anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 10 }
            visible: !!root.card && root.card.movie && root.card.resume !== null && root.card.resume.fraction > 0
            value: root.card && root.card.resume ? root.card.resume.fraction : 0
            color: Qt.rgba(0, 0, 0, 0.4)
            fill: root.c.peach
        }
        // All of its files are on another device: that device's name.
        Rectangle {
            visible: !!root.card && root.card.title.remote
            anchors { top: art.top; left: art.left; margins: 8 }
            width: Math.min(art.width - 16, device.implicitWidth + 16); height: 24; radius: Theme.r(12)
            color: Theme.alpha(root.c.crust, 0.8)
            Row {
                id: device
                x: 8; anchors.verticalCenter: parent.verticalCenter
                spacing: 5
                Icon { name: "monitor"; size: 12; tint: root.c.blue; anchors.verticalCenter: parent.verticalCenter }
                KText { text: root.card ? root.card.title.deviceName : ""; color: root.c.text; font.pixelSize: 11; font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, art.width - 50) }
            }
        }
        // Downloading from another device: how far, or why it stopped.
        Rectangle {
            readonly property var job: !root.card ? null : JSON.parse(Share.downloads).find(d => d.title === root.card.title.id
                                           || root.card.title.items.some(i => d.paths.includes(i.path))) || null
            visible: job !== null
            anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 8 }
            height: 26; radius: Theme.r(13)
            color: Theme.alpha(root.c.crust, 0.85)
            Rectangle {
                visible: parent.job !== null && parent.job.state === "downloading"
                x: 13; anchors.bottom: parent.bottom; anchors.bottomMargin: 3
                width: parent.width - 26; height: 2; radius: 1
                color: Theme.alpha(root.c.text, 0.15)
                Rectangle {
                    width: parent.parent.job ? parent.width * Math.min(1, parent.parent.job.progress) : 0
                    height: parent.height; radius: 1
                    color: root.c.teal
                }
            }
            KText {
                anchors.centerIn: parent
                width: parent.width - 16; elide: Text.ElideRight; horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 11; font.weight: Font.DemiBold
                color: root.c.text
                text: !parent.job ? "" : parent.job.state === "queued" ? "Waiting to download"
                    : parent.job.state === "failed" ? "Download stopped"
                    : parent.job.state === "paused" ? "Paused at " + Math.floor(parent.job.progress * 100) + "%"
                    : "Downloading " + Math.floor(parent.job.progress * 100) + "%"
            }
            ToolTip.visible: job !== null && job.state === "failed" && tipHover.hovered
            ToolTip.text: job ? job.error : ""
            HoverHandler { id: tipHover }
        }
        // Watched: a green check.
        Rectangle {
            visible: !!root.card && root.card.title.allWatched
            anchors { top: art.top; right: art.right; margins: 8 }
            width: 22; height: 22; radius: 11
            color: root.c.green
            Icon { anchors.centerIn: parent; name: "check"; size: 13; tint: root.c.crust }
        }
        KText {
            id: name
            y: art.height + 9
            width: root.width
            text: root.card ? root.card.title.name : ""
            color: root.hot ? root.c.mauve : Theme.text
            font.pixelSize: 14; font.weight: Font.DemiBold
        }
        KText {
            y: name.y + name.height + 1
            width: root.width
            text: root.card ? root.card.subtitle() : ""
            color: Theme.muted
            font.pixelSize: 12
        }
    }
}
