import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// The pairing dialogs over everything (Share.pairing): Connect (this device wants to watch another)
// and Allow (another device wants to watch this one). Both sides compare the same 6-digit code.
Popup {
    id: dlg
    readonly property var d: Share.pairing ? JSON.parse(Share.pairing) : null
    readonly property bool connecting: !!d && d.kind === "connect"
    readonly property string name: d ? d.name : ""
    readonly property string code: d && d.code ? d.code.slice(0, 3) + " " + d.code.slice(3) : ""

    visible: !!d
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 440
    modal: true
    closePolicy: Popup.NoAutoClose
    padding: 24
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.5) }
    background: Rectangle { color: Theme.side; radius: 16; border.color: Theme.line }
    contentItem: Column {
        spacing: 12
        KText {
            width: parent.width; wrapMode: Text.Wrap
            text: dlg.connecting ? "Connect to " + dlg.name : dlg.name + " wants to watch your library"
            font.pixelSize: 17; font.weight: Font.Bold
        }
        KText {
            width: parent.width; wrapMode: Text.Wrap; color: Theme.muted
            // A code from far away: the device is looked up first (its id is "" until then).
            text: dlg.connecting && dlg.d.id === "" ? "Looking for the device with your code…"
                : dlg.connecting ? "Does " + dlg.name + " show this code?" : "Allow it only if " + dlg.name + " shows this code too."
        }
        Item {
            width: parent.width; height: 64
            KText {
                anchors.centerIn: parent
                visible: dlg.code !== ""
                text: dlg.code
                font.pixelSize: 40; font.weight: Font.Bold; font.letterSpacing: 2; font.features: ({ "tnum": 1 })
            }
            Spinner { anchors.centerIn: parent; visible: dlg.code === "" && Share.error === "" }
        }
        KText {
            width: parent.width; wrapMode: Text.Wrap
            visible: Share.error !== "" || (dlg.connecting && !!dlg.d.waiting)
            text: Share.error || "Waiting for " + dlg.name + " to allow…"
            color: Share.error ? Theme.danger : Theme.muted
        }
        Item { width: 1; height: 4 }
        Row {
            anchors.right: parent.right
            spacing: 10
            KButton {
                text: dlg.connecting ? "Cancel" : "Deny"
                onClicked: dlg.connecting ? Share.cancelPairing() : Share.answerPairing(false)
            }
            KButton {
                visible: dlg.code !== "" && Share.error === "" && !(dlg.connecting && dlg.d.waiting)
                accent: true
                text: dlg.connecting ? "Codes match" : "Allow"
                onClicked: Share.answerPairing(true)
            }
        }
    }
}
