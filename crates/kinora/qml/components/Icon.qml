import QtQuick
import QtQuick.Effects
import app.kinora

// A Lucide icon from qml/icons, drawn in `tint`; without one, white on dark themes and in the
// text colour on light ones (the SVGs are white).
Image {
    property string name
    property int size: 20
    property color tint: "transparent"
    readonly property color drawn: tint.a > 0 ? tint : Theme.light || Theme.st.tintIcons ? Theme.text : "transparent"
    source: name ? Theme.icon(name) : ""
    width: size; height: size
    sourceSize: Qt.size(size * 2, size * 2)
    fillMode: Image.PreserveAspectFit
    smooth: true
    layer.enabled: drawn.a > 0
    layer.effect: MultiEffect { colorization: 1; colorizationColor: drawn }
}
