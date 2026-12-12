import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// A single-line text field in the app style.
TextField {
    id: f
    implicitHeight: 38
    color: Theme.text
    font.family: Theme.ui; font.pixelSize: 14
    placeholderTextColor: Theme.dim
    leftPadding: 12; rightPadding: 12
    selectByMouse: true
    background: Rectangle { radius: Theme.r(10); color: Theme.card; border.color: f.activeFocus ? Theme.alpha(Theme.accent, 0.6) : Theme.line }
}
