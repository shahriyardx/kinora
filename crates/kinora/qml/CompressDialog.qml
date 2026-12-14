import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Compress…: pick how small, watch it run, then keep both or trash the original. The window can be
// hidden while it runs; it opens again by itself when the copy is done (Shell).
Popup {
    id: dlg
    property string path
    property string name
    property string titleId
    // An error to show in the app's message box (the Trash refused the original).
    signal problem(string heading, string message)
    property var info: ({})
    property string level: "balanced"
    property bool useHardware: true
    // Compress anyway: a file that is already compact was shown the warning and the user went on.
    property bool anyway: false
    readonly property var job: JSON.parse(Compress.jobs).find(j => j.path === dlg.path) || null
    readonly property bool hardware: Compress.hardware !== "" && useHardware
    readonly property var sizes: info.estimates ? (hardware ? info.hardwareEstimates : info.estimates) : null

    function show(p, n, id) {
        path = p; name = n; titleId = id
        level = "balanced"; anyway = false
        info = JSON.parse(Compress.info(p))
        open()
    }
    function size(bytes) {
        return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : Math.max(1, Math.round(bytes / 1e6)) + " MB"
    }
    function length(s) {
        const h = Math.floor(s / 3600), m = Math.round(s % 3600 / 60)
        return h > 0 ? h + " h " + String(m).padStart(2, "0") + " min" : m + " min"
    }
    function left(s) {
        return s < 60 ? "under a minute left" : s < 3600 ? Math.round(s / 60) + " min left"
             : Math.floor(s / 3600) + " h " + Math.round(s % 3600 / 60) + " min left"
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 560
    modal: true
    padding: 24
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.5) }
    background: Rectangle { color: Theme.side; radius: 16; border.color: Theme.line }

    contentItem: Column {
        spacing: 14

        // ── Choose ──────────────────────────────────────────────────────────────────────────
        Column {
            visible: !dlg.job
            width: parent.width
            spacing: 14
            Column {
                width: parent.width
                spacing: 4
                KText { width: parent.width; text: "Compress “" + dlg.name + "”"; font.pixelSize: 17; font.weight: Font.Bold; elide: Text.ElideRight }
                KText {
                    width: parent.width; color: Theme.muted; font.pixelSize: 13
                    text: dlg.info.error ? dlg.info.error
                        : [dlg.size(dlg.info.size || 0), (dlg.info.codec || "").toUpperCase(),
                           dlg.info.height ? dlg.info.height + "p" : "", dlg.info.duration ? dlg.length(dlg.info.duration) : ""]
                          .filter(s => s).join(" · ")
                }
            }
            // Already H.265, AV1 or VP9, or too little to gain: say so before an hour of work.
            Rectangle {
                visible: !dlg.info.error && dlg.info.worthIt === false && !dlg.anyway
                width: parent.width; height: warn.implicitHeight + 20; radius: 10
                color: Qt.rgba(1, 0.78, 0.47, 0.06); border.color: Qt.rgba(1, 0.78, 0.47, 0.3)
                KText {
                    id: warn
                    x: 12; y: 10; width: parent.width - 24; wrapMode: Text.Wrap; color: "#f3d6a4"; font.pixelSize: 13
                    text: "This file is already compact. A new copy would be only "
                          + Math.max(0, Math.round((1 - (dlg.info.estimates ? dlg.info.estimates.balanced : 0) / Math.max(1, dlg.info.size)) * 100))
                          + "% smaller."
                }
            }
            Row {
                visible: !dlg.info.error && (dlg.info.worthIt !== false || dlg.anyway)
                width: parent.width
                spacing: 10
                Repeater {
                    model: [["smallest", "Smallest", "For phones and laptops. A little soft on a big TV."],
                            ["balanced", "Balanced", "Looks the same as now on a normal screen."],
                            ["best", "Best quality", "No difference even on a big TV."]]
                    AbstractButton {
                        id: lv
                        required property var modelData
                        readonly property bool on: dlg.level === modelData[0]
                        width: (parent.width - 20) / 3; height: 118
                        hoverEnabled: true
                        onClicked: dlg.level = modelData[0]
                        background: Rectangle {
                            radius: 12
                            color: lv.on ? Theme.alpha(Theme.accent, 0.08) : lv.hovered ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(1, 1, 1, 0.03)
                            border.color: lv.on ? Theme.accent : Theme.line
                        }
                        contentItem: Column {
                            padding: 12
                            spacing: 4
                            KText { text: lv.modelData[1]; font.weight: Font.DemiBold }
                            KText {
                                text: dlg.sizes && dlg.sizes[lv.modelData[0]] ? "≈ " + dlg.size(dlg.sizes[lv.modelData[0]]) : "—"
                                color: lv.on ? Theme.accent : Theme.text
                                font.pixelSize: 21; font.weight: Font.ExtraBold
                            }
                            KText { width: lv.width - 24; text: lv.modelData[2]; color: Theme.dim; font.pixelSize: 12; wrapMode: Text.Wrap }
                        }
                    }
                }
            }
            Rectangle { visible: Compress.hardware !== "" && !dlg.info.error; width: parent.width; height: 1; color: Theme.line }
            Item {
                visible: Compress.hardware !== "" && !dlg.info.error && (dlg.info.worthIt !== false || dlg.anyway)
                width: parent.width; height: hw.implicitHeight
                Column {
                    id: hw
                    width: parent.width - 60
                    spacing: 2
                    KText { text: "Use the graphics card" }
                    KText { width: parent.width; text: "Much faster. Files are a little bigger."; color: Theme.dim; font.pixelSize: 12 }
                }
                AbstractButton {
                    id: sw
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    implicitWidth: 42; implicitHeight: 24
                    checked: dlg.useHardware
                    onClicked: dlg.useHardware = !dlg.useHardware
                    background: Rectangle {
                        radius: 12
                        color: sw.checked ? Theme.accent : Qt.rgba(1, 1, 1, 0.2)
                        Rectangle { y: 3; x: sw.checked ? 21 : 3; width: 18; height: 18; radius: 9; color: "white"
                                    Behavior on x { NumberAnimation { duration: 120 } } }
                    }
                }
            }
            KText {
                visible: !dlg.info.error
                width: parent.width; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 12
                text: "Saves a new .mkv file next to the original, with every audio track and subtitle. The original stays until you choose."
            }
            Row {
                anchors.right: parent.right
                spacing: 10
                KButton { text: "Cancel"; onClicked: dlg.close() }
                KButton {
                    visible: !dlg.info.error && dlg.info.worthIt === false && !dlg.anyway
                    text: "Compress Anyway"
                    onClicked: dlg.anyway = true
                }
                KButton {
                    visible: !dlg.info.error && (dlg.info.worthIt !== false || dlg.anyway)
                    text: "Compress"; accent: true
                    onClicked: Compress.start(dlg.path, dlg.name, dlg.level, dlg.hardware)
                }
            }
        }

        // ── Working ─────────────────────────────────────────────────────────────────────────
        Column {
            visible: !!dlg.job && (dlg.job.state === "queued" || dlg.job.state === "running")
            width: parent.width
            spacing: 10
            KText { width: parent.width; text: "Compressing “" + dlg.name + "”"; font.pixelSize: 17; font.weight: Font.Bold; elide: Text.ElideRight }
            Rectangle {
                width: parent.width; height: 6; radius: 3
                color: Qt.rgba(1, 1, 1, 0.08)
                Rectangle { width: parent.width * (dlg.job ? Math.min(1, dlg.job.progress) : 0); height: parent.height; radius: 3; color: Theme.accent }
            }
            KText {
                width: parent.width; color: Theme.dim; font.pixelSize: 13; elide: Text.ElideRight
                text: !dlg.job ? "" : dlg.job.state === "queued" ? "Waiting · starts after the one before"
                    : Math.floor(dlg.job.progress * 100) + "%"
                      + (dlg.job.eta > 0 ? " · " + dlg.left(dlg.job.eta) : "")
                      + (dlg.job.bytes > 0 ? " · new file so far " + dlg.size(dlg.job.bytes) : "")
            }
            Row {
                anchors.right: parent.right
                spacing: 10
                KButton { text: "Stop"; onClicked: { Compress.stop(dlg.path); dlg.close() } }
                KButton { text: "Hide"; onClicked: dlg.close() }
            }
        }

        // ── Done ────────────────────────────────────────────────────────────────────────────
        Column {
            visible: !!dlg.job && dlg.job.state === "done"
            width: parent.width
            spacing: 12
            readonly property real saved: dlg.job ? Math.max(0, dlg.job.size - dlg.job.bytes) : 0
            KText {
                width: parent.width; font.pixelSize: 17; font.weight: Font.Bold; wrapMode: Text.Wrap
                text: parent.saved > 0 ? "“" + dlg.name + "” is " + dlg.size(parent.saved) + " smaller" : "“" + dlg.name + "” is compressed"
            }
            Row {
                spacing: 28
                Repeater {
                    model: dlg.job ? [["Before", dlg.size(dlg.job.size), false], ["After", dlg.size(dlg.job.bytes), true],
                                      ["Saved", Math.max(0, Math.round((1 - dlg.job.bytes / Math.max(1, dlg.job.size)) * 100)) + "%", false]] : []
                    Column {
                        required property var modelData
                        KText { text: modelData[0]; color: Theme.muted; font.pixelSize: 12 }
                        KText { text: modelData[1]; color: modelData[2] ? Theme.accent : Theme.text; font.pixelSize: 18; font.weight: Font.Bold }
                    }
                }
            }
            KText {
                width: parent.width; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 12
                text: "The library plays the new file now. Play it to check it before you trash the original."
            }
            Row {
                anchors.right: parent.right
                spacing: 10
                KButton { text: "Keep Both"; onClicked: { Compress.dismiss(dlg.path); dlg.close() } }
                KButton { text: "Play New File"; onClicked: { const o = dlg.job.output; dlg.close(); Library.play(dlg.titleId, o, false) } }
                KButton {
                    text: "Move Original to Trash"; accent: true
                    onClicked: {
                        const error = Compress.trashOriginal(dlg.path)
                        dlg.close()
                        if (error) dlg.problem("The original is still there", error)
                    }
                }
            }
        }

        // ── Failed ──────────────────────────────────────────────────────────────────────────
        Column {
            visible: !!dlg.job && dlg.job.state === "failed"
            width: parent.width
            spacing: 12
            KText { width: parent.width; text: "“" + dlg.name + "” was not compressed"; font.pixelSize: 17; font.weight: Font.Bold; wrapMode: Text.Wrap }
            KText { width: parent.width; text: dlg.job ? dlg.job.error : ""; color: Theme.muted; wrapMode: Text.Wrap }
            Row {
                anchors.right: parent.right
                spacing: 10
                KButton { text: "Close"; onClicked: { Compress.dismiss(dlg.path); dlg.close() } }
                KButton { text: "Try Again"; accent: true; onClicked: Compress.dismiss(dlg.path) }
            }
        }
    }
}
