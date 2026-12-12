import QtQuick
import QtQuick.Effects
import app.kinora

// Mask for Home's and a title's hero (KStyle.heroMask): shown in full, fading out below
// `fadeFrom` and over the first 40 px at the left, so the hero melts into the Glass backdrop.
// The two fades are multiplied by masking one with the other; the layer is what the page reads.
Item {
    id: m
    property real fadeFrom: 0.5
    visible: false
    layer.enabled: true

    Rectangle {
        id: down
        anchors.fill: parent
        visible: false
        layer.enabled: true
        gradient: Gradient {
            GradientStop { position: Math.min(1, m.fadeFrom); color: "white" }
            GradientStop { position: 1; color: "transparent" }
        }
    }
    Rectangle {
        id: side
        anchors.fill: parent
        visible: false
        layer.enabled: true
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: m.width > 0 ? 40 / m.width : 0; color: "white" }
        }
    }
    MultiEffect {
        anchors.fill: parent
        source: down
        maskEnabled: true; maskSource: side
        maskThresholdMin: 0.5; maskSpreadAtMin: 1
    }
}
