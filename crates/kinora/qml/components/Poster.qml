import QtQuick
import QtQuick.Effects
import app.kinora

// A rounded picture (poster, still) with a coloured placeholder showing `name` when there is none.
Item {
    id: p
    property string source
    property string name
    property real radius: Theme.r(10)
    property int decodeWidth: 400
    readonly property bool ready: img.status === Image.Ready

    // Placeholder hue from the name, so every title gets its own colour.
    readonly property real hue: {
        let h = 0
        for (let i = 0; i < name.length; i++) h = (h * 31 + name.charCodeAt(i)) % 360
        return h / 360
    }
    Rectangle {
        anchors.fill: parent
        radius: p.radius
        visible: !p.ready
        gradient: Gradient {
            GradientStop { position: 0; color: p.name ? Qt.hsla(p.hue, 0.45, 0.36, 1) : Theme.alpha(Theme.ink, 0.08) }
            GradientStop { position: 1; color: p.name ? Qt.hsla((p.hue + 0.08) % 1, 0.5, 0.13, 1) : Theme.alpha(Theme.ink, 0.04) }
        }
        KText {
            visible: p.width >= 100 // a small placeholder cannot fit a word: its colour is enough
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
            text: p.name.toUpperCase()
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 3
            font.pixelSize: 12; font.weight: Font.Bold; font.letterSpacing: 1.6
        }
    }
    Image {
        id: img
        anchors.fill: parent
        source: p.source
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: p.decodeWidth
        visible: false
    }
    MultiEffect {
        anchors.fill: parent
        source: img
        visible: p.ready
        maskEnabled: true
        maskSource: mask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1
    }
    Item {
        id: mask
        anchors.fill: parent
        layer.enabled: true
        visible: false
        Rectangle { anchors.fill: parent; radius: p.radius; antialiasing: true }
    }
    // A style's own drawing of the picture (Theme.st.picture, e.g. Terminal's ASCII art) over it.
    // It gets `poster` (this item); the image shows until it has drawn.
    Loader {
        anchors.fill: parent
        active: !!Theme.st.picture && p.width >= 100 && p.source !== ""
        sourceComponent: Theme.st.picture
        onLoaded: item.poster = p
    }
}
