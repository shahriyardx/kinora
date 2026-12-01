import QtQuick
import app.kinora

// A Lucide icon from qml/icons, drawn white.
Image {
    property string name
    property int size: 20
    source: name ? Theme.icon(name) : ""
    width: size; height: size
    sourceSize: Qt.size(size * 2, size * 2)
    fillMode: Image.PreserveAspectFit
    smooth: true
}
