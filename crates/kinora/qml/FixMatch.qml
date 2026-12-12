import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// "Fix Match…": search TMDB and pick the right entry (LibraryView.FixMatchSheet).
Popup {
    id: fix
    property var title: null
    function show(t) {
        title = t
        Library.matches = "[]"
        query.text = t.name
        open()
        Library.search(t.id, t.name)
    }
    readonly property var results: JSON.parse(Library.matches)

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 520; height: 460
    modal: true
    padding: 20
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.5) }
    background: Rectangle { color: Theme.side; radius: Theme.r(16); border.color: Theme.line }

    contentItem: Item {
        KText {
            id: head
            width: parent.width
            text: fix.title ? "Fix match for “" + fix.title.name + "”" : ""
            font.pixelSize: 17; font.weight: Font.Bold
        }
        TextField {
            id: query
            y: head.height + 12
            width: parent.width; height: 38
            color: Theme.text
            font.family: Theme.ui; font.pixelSize: 14
            placeholderText: "Search TMDB"
            placeholderTextColor: Theme.dim
            leftPadding: 12
            background: Rectangle { radius: Theme.r(10); color: Theme.card; border.color: query.activeFocus ? Theme.alpha(Theme.accent, 0.6) : Theme.line }
            onAccepted: Library.search(fix.title.id, text)
        }
        KText {
            id: error
            y: query.y + query.height + 8
            width: parent.width
            visible: Library.matchError !== ""
            text: Library.matchError
            color: Theme.danger
            wrapMode: Text.Wrap
        }
        ListView {
            acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
            y: error.visible ? error.y + error.implicitHeight + 8 : error.y
            width: parent.width
            height: parent.height - y - 48
            clip: true
            model: fix.results
            spacing: 2
            delegate: Rectangle {
                id: row
                required property var modelData
                width: ListView.view.width
                height: Math.max(col.implicitHeight, 72) + 16
                radius: Theme.r(8)
                color: hov.hovered ? Theme.hover : "transparent"
                Rectangle {
                    id: thumb
                    x: 8; y: 8; width: 48; height: 72; radius: Theme.r(6)
                    color: Theme.card
                    clip: true
                    Image {
                        id: poster
                        anchors.fill: parent
                        source: row.modelData.poster || ""   // fixed https://image.tmdb.org prefix, built in Rust
                        sourceSize.width: 96
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                    Icon { visible: poster.status !== Image.Ready; anchors.centerIn: parent; name: "film"; size: 18; opacity: 0.4 }
                }
                Column {
                    id: col
                    x: thumb.x + thumb.width + 12; y: 8; width: parent.width - x - 10
                    spacing: 2
                    KText { width: parent.width; text: row.modelData.name + (row.modelData.year ? " (" + row.modelData.year + ")" : "") }
                    KText { width: parent.width; text: row.modelData.overview || ""; color: Theme.muted; font.pixelSize: 12
                            wrapMode: Text.Wrap; maximumLineCount: 2 }
                }
                HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
                // A MouseArea, not a TapHandler: it keeps the click, so closing the sheet does not hand it to the
                // poster underneath (which played that film).
                MouseArea { anchors.fill: parent; onClicked: { Library.rematch(fix.title.id, row.modelData.id); fix.close() } }
            }
        }
        KButton {
            anchors { right: parent.right; bottom: parent.bottom }
            text: "Cancel"
            onClicked: fix.close()
        }
    }
}
