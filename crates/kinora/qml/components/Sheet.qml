import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// A modal sheet in the middle of the window (the Mac app's .sheet).
Popup {
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    padding: 20
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.5) }
    background: Rectangle { color: Theme.side; radius: Theme.r(16); border.color: Theme.line }
}
