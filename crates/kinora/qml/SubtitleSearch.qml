import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// "Search Online…" in the subtitle menu (SubtitleSearch.swift's SubtitleSearchSheet).
Sheet {
    id: sheet
    signal settingsWanted()
    readonly property bool hasKey: (Config.s.osKey || "").trim() !== ""
    readonly property var hits: JSON.parse(Subtitles.hits)

    function show(text) {
        query.text = text
        lang.text = Config.s.subSearchLang || ""
        Subtitles.hits = "[]"
        Subtitles.status = ""
        open()
        if (hasKey && text) search()
    }
    function search() { Subtitles.search(query.text, lang.text) }

    Connections { target: Subtitles; function onAdded() { sheet.close() } }

    width: 540; height: 460
    contentItem: Item {
        KText { id: head; text: "Find subtitles"; font.pixelSize: 17; font.weight: Font.Bold }

        Column {
            visible: !sheet.hasKey
            y: head.height + 14
            width: parent.width
            spacing: 14
            KText { width: parent.width; text: "Add your free OpenSubtitles API key and login in Settings → Subtitles first."
                    color: Theme.muted; wrapMode: Text.Wrap }
            KButton { text: "Open Settings"; onClicked: { sheet.close(); sheet.settingsWanted() } }
        }

        Item {
            visible: sheet.hasKey
            y: head.height + 14
            width: parent.width; height: parent.height - y - 50
            Row {
                id: bar
                width: parent.width
                spacing: 8
                Field { id: query; width: parent.width - lang.width - go.width - 16; placeholderText: "Title"; onAccepted: sheet.search() }
                Field { id: lang; width: 60; placeholderText: "Lang"; onAccepted: sheet.search() }
                KButton { id: go; text: "Search"; enabled: !Subtitles.busy; onClicked: sheet.search() }
            }
            ListView {
                acceptedButtons: Qt.NoButton // desktop app: wheel, touchpad and scrollbar scroll; a mouse drag does not
                y: bar.height + 10
                width: parent.width; height: parent.height - y - (status.visible ? status.height + 8 : 0)
                clip: true
                model: sheet.hits
                ScrollBar.vertical: ScrollBar {}
                delegate: Rectangle {
                    id: hit
                    required property var modelData
                    width: ListView.view.width; height: 50
                    radius: Theme.r(8)
                    color: hitHover.hovered ? Theme.hover : "transparent"
                    Column {
                        x: 10; width: parent.width - 20
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        KText { width: parent.width; text: hit.modelData.title }
                        KText { width: parent.width; text: hit.modelData.info; color: Theme.muted; font.pixelSize: 12 }
                    }
                    HoverHandler { id: hitHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: if (!Subtitles.busy) Subtitles.download(hit.modelData.fileId, hit.modelData.fileName) }
                }
                Spinner { visible: Subtitles.busy; anchors.centerIn: parent; size: 28 }
            }
            KText {
                id: status
                visible: Subtitles.status !== ""
                anchors.bottom: parent.bottom
                width: parent.width
                text: Subtitles.status
                color: Theme.muted; wrapMode: Text.Wrap
            }
        }

        KButton { anchors { right: parent.right; bottom: parent.bottom } text: "Close"; onClicked: sheet.close() }
    }
}
