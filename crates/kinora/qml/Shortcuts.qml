import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import app.kinora

// "?": the current key bindings (from the keymap) and the fixed keys and mouse gestures. Esc closes.
Sheet {
    id: sheet
    width: Math.min(760, parent.width - 48)
    height: Math.min(implicitHeight, parent.height - 48)
    padding: 28
    focus: true
    // Esc through a Shortcut so the key is used up here and does not also leave the player behind the sheet.
    closePolicy: Popup.CloseOnPressOutside
    Shortcut { sequence: "Esc"; enabled: sheet.opened; onActivated: sheet.close() }

    readonly property var fixed: [["Ctrl+O", "Add files"], ["Ctrl+U", "Open URL"], ["Ctrl+L", "Back to library"],
                                  ["Ctrl+← / →", "Skip 10 s"], ["Ctrl+[ / ]", "Slower / faster"], ["Ctrl+0", "Normal speed"],
                                  ["Ctrl+Alt+M", "Mini player"], ["Return", "Skip intro / credits (when shown)"], ["?", "This overview"]]
    readonly property var mouse: [["Double-click", "Fullscreen"], ["Click", "Play / pause"], ["Scroll up / down", "Volume"],
                                  ["Scroll left / right", "Skip"], ["Right-click", "Player menu"], ["Drag", "Move window"]]

    contentItem: Flickable {
        acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
        clip: true
        contentHeight: body.implicitHeight
        implicitHeight: body.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        ColumnLayout {
            id: body
            width: parent.width
            spacing: 18
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: "Keyboard shortcuts"
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.display; font.pixelSize: 22; font.weight: Font.Bold
                }
                IconButton { iconName: "x"; size: 32; tip: "Close (Esc)"; onClicked: sheet.close() }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 32
                Group { title: "Player"; rows: JSON.parse(Prefs.shortcuts).map(s => [s.key, s.title]) }
                ColumnLayout {
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    Layout.alignment: Qt.AlignTop
                    spacing: 18
                    Group { title: "Everywhere"; rows: sheet.fixed }
                    Group { title: "Mouse"; rows: sheet.mouse }
                }
            }
            KText { text: "Change keys in Settings → Shortcuts."; color: Theme.dim; font.pixelSize: Theme.small }
        }
    }

    component Group: ColumnLayout {
        property string title
        property var rows: []
        Layout.fillWidth: true; Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        spacing: 6
        KText {
            text: parent.title.toUpperCase()
            color: Theme.accent
            font.pixelSize: 11; font.weight: Font.Bold; font.letterSpacing: 1.4
            bottomPadding: 4
        }
        Repeater {
            model: parent.rows
            RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 12
                KText { Layout.fillWidth: true; text: modelData[1]; color: Theme.soft }
                Rectangle {
                    implicitWidth: Math.max(28, key.implicitWidth + 16); implicitHeight: 24
                    radius: Theme.r(6)
                    color: Theme.alpha(Theme.ink, 0.08); border.color: Theme.line
                    KText {
                        id: key
                        anchors.centerIn: parent
                        text: modelData[0]
                        color: modelData[0] === "None" ? Theme.dim : Theme.text
                        font.pixelSize: Theme.small; font.weight: Font.DemiBold
                    }
                }
            }
        }
    }
}
