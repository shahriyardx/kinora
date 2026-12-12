import QtQuick
import QtQuick.Effects
import app.kinora

// A Lucide icon from qml/icons, drawn white or in `tint`.
Image {
    property string name
    property int size: 20
    property color tint: "transparent"
    source: name ? Theme.icon(name) : ""
    width: size; height: size
    sourceSize: Qt.size(size * 2, size * 2)
    fillMode: Image.PreserveAspectFit
    smooth: true
    layer.enabled: tint.a > 0
    layer.effect: MultiEffect { colorization: 1; colorizationColor: tint }
}
