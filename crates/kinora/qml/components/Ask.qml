import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// A small modal question: show(title, text, [{text, action?, accent?}]). Any button closes it.
Popup {
    id: ask
    property string heading
    property string message
    property var buttons: []
    function show(h, m, b) { heading = h; message = m; buttons = b || [{ text: "OK", accent: true }]; open() }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 440
    modal: true
    padding: 24
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.5) }
    background: Rectangle { color: Theme.side; radius: Theme.r(16); border.color: Theme.line }
    contentItem: Column {
        spacing: 12
        KText { width: parent.width; text: ask.heading; font.pixelSize: 17; font.weight: Font.Bold; wrapMode: Text.Wrap }
        KText { width: parent.width; text: ask.message; color: Theme.muted; wrapMode: Text.Wrap; visible: text !== "" }
        Item { width: 1; height: 4 }
        Row {
            anchors.right: parent.right
            spacing: 10
            Repeater {
                model: ask.buttons
                KButton {
                    required property var modelData
                    text: modelData.text
                    accent: !!modelData.accent
                    onClicked: { ask.close(); if (modelData.action) modelData.action() }
                }
            }
        }
    }
}
