import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Glass poster card: a landscape backdrop (else the poster) on a see-through plate, the name and
// year under it on the same plate. Badges as in Ambient's card: progress, watched, device, download.
Item {
    id: g
    property var card
    readonly property bool hov: !!card && card.hovered
    readonly property var title: card ? card.title : null

    Rectangle {
        id: plate
        anchors.fill: parent
        radius: 22
        color: Theme.alpha("#ffffff", g.hov ? 0.13 : 0.07)
        border.color: Theme.alpha("#ffffff", g.hov ? 0.26 : 0.12)
        scale: g.hov ? 1.03 : 1
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 160 } }

        Poster {
            id: art
            x: 10; y: 10
            width: parent.width - 20; height: parent.height - 10 - Theme.st.captionHeight
            radius: 14
            source: !g.title ? "" : g.title.backdropFile ? Library.images + g.title.backdropFile
                    : g.title.posterFile ? Library.images + g.title.posterFile : ""
            name: g.title ? g.title.name : ""
            decodeWidth: 560
        }
        Bar {
            anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 10 }
            visible: !!g.card && g.card.movie && g.card.resume !== null && g.card.resume.fraction > 0
            value: g.card && g.card.resume ? g.card.resume.fraction : 0
            fill: Theme.imageInk
        }
        // All of its files are on another device: that device's name.
        Rectangle {
            visible: !!g.title && g.title.remote
            anchors { top: art.top; left: art.left; margins: 8 }
            width: Math.min(art.width - 16, device.implicitWidth + 18); height: 24; radius: 12
            color: Qt.rgba(0, 0, 0, 0.5)
            Row {
                id: device
                x: 9; anchors.verticalCenter: parent.verticalCenter
                spacing: 5
                Icon { name: "monitor"; size: 12; tint: Theme.imageInk; anchors.verticalCenter: parent.verticalCenter }
                KText { text: g.title ? g.title.deviceName : ""; color: Theme.imageInk; font.pixelSize: 11; font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, art.width - 50) }
            }
        }
        // Downloading from another device: how far, or why it stopped.
        Rectangle {
            readonly property var job: !g.title ? null : JSON.parse(Share.downloads).find(d => d.title === g.title.id
                                           || g.title.items.some(i => d.paths.includes(i.path))) || null
            visible: job !== null
            anchors { left: art.left; right: art.right; bottom: art.bottom; margins: 8 }
            height: 26; radius: 13
            color: Qt.rgba(0, 0, 0, 0.65)
            Rectangle {
                visible: parent.job !== null && parent.job.state === "downloading"
                x: 13; anchors.bottom: parent.bottom; anchors.bottomMargin: 3
                width: parent.width - 26; height: 2; radius: 1
                color: Theme.alpha(Theme.imageInk, 0.15)
                Rectangle {
                    width: parent.parent.job ? parent.width * Math.min(1, parent.parent.job.progress) : 0
                    height: parent.height; radius: 1
                    color: Theme.accent
                }
            }
            KText {
                anchors.centerIn: parent
                width: parent.width - 16; elide: Text.ElideRight; horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 11; font.weight: Font.DemiBold
                color: Theme.imageInk
                text: !parent.job ? "" : parent.job.state === "queued" ? "Waiting to download"
                    : parent.job.state === "failed" ? "Download stopped"
                    : parent.job.state === "paused" ? "Paused at " + Math.floor(parent.job.progress * 100) + "%"
                    : "Downloading " + Math.floor(parent.job.progress * 100) + "%"
            }
            ToolTip.visible: job !== null && job.state === "failed" && tipHover.hovered
            ToolTip.text: job ? job.error : ""
            HoverHandler { id: tipHover }
        }
        Rectangle {
            visible: !!g.title && g.title.allWatched
            anchors { top: art.top; right: art.right; margins: 8 }
            width: 24; height: 24; radius: 12
            color: Qt.rgba(0, 0, 0, 0.5)
            Icon { anchors.centerIn: parent; name: "check"; size: 14; tint: Theme.imageInk }
        }
        KText {
            id: label
            x: 14; y: art.y + art.height + 10
            width: parent.width - 28
            text: g.title ? g.title.name : ""
            font.pixelSize: 14; font.weight: Font.DemiBold
        }
        KText {
            x: 14; y: label.y + label.height + 1
            width: parent.width - 28
            text: g.card ? g.card.subtitle() : ""
            color: Theme.muted
            font.pixelSize: 12
        }
    }
}
