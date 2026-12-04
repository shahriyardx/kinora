import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// Picture (brightness, contrast, ...) and sound (equalizer, loudness) adjustments.
Popup {
    id: panel
    property bool hasVideo: true
    property var values: ({})
    readonly property var props: [["brightness", "Brightness", "sun"], ["contrast", "Contrast", "contrast"],
                                  ["saturation", "Saturation", "droplet"], ["gamma", "Gamma", "sun-dim"],
                                  ["hue", "Hue", "palette"]]
    readonly property var presets: [["flat", "Flat"], ["bass", "Bass boost"], ["treble", "Treble boost"],
                                    ["vocal", "Vocal"], ["loudness", "Loudness"]]
    width: 360
    padding: 18
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    background: Rectangle { color: Theme.panel; radius: 20; border.color: Theme.line }
    onAboutToShow: {
        const v = {}
        for (const p of props) v[p[0]] = parseFloat(Player.get(p[0])) || 0
        values = v
    }
    function setValue(key, v) {
        v = Math.round(v)
        Player.set(key, String(v))
        const copy = Object.assign({}, values)
        copy[key] = v
        values = copy
    }

    component ToggleRow: AbstractButton {
        id: sw
        property string label
        property bool on
        width: parent.width; height: 32
        focusPolicy: Qt.NoFocus
        contentItem: Item {
            KText { text: sw.label; anchors.verticalCenter: parent.verticalCenter }
            Rectangle {   // switch
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 40; height: 22; radius: 11
                color: sw.on ? Theme.accent : Qt.rgba(1, 1, 1, 0.2)
                Rectangle {
                    width: 18; height: 18; radius: 9
                    y: 2; x: sw.on ? 20 : 2
                    color: Theme.text
                    Behavior on x { NumberAnimation { duration: 140 } }
                }
            }
        }
    }

    contentItem: Column {
        spacing: 12
        Column {
            visible: panel.hasVideo
            width: parent.width
            spacing: 10
            KText { text: "Picture"; font.family: Theme.display; font.pixelSize: 17; font.weight: Font.ExtraBold }
            Repeater {
                model: panel.props
                Row {
                    required property var modelData
                    spacing: 10
                    width: parent.width
                    Icon { name: modelData[2]; size: 16; anchors.verticalCenter: parent.verticalCenter }
                    KText { text: modelData[1]; width: 82; anchors.verticalCenter: parent.verticalCenter }
                    ScrubBar {
                        width: parent.width - 16 - 82 - 40 - 30
                        anchors.verticalCenter: parent.verticalCenter
                        from: -100; to: 100
                        value: panel.values[modelData[0]] || 0
                        onMoved: v => panel.setValue(modelData[0], v)
                    }
                    KText {
                        width: 40
                        horizontalAlignment: Text.AlignRight
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(panel.values[modelData[0]] || 0)
                        color: Theme.muted
                        font.features: { "tnum": 1 }
                    }
                }
            }
            KButton {
                text: "Reset Picture"
                implicitHeight: 32
                onClicked: panel.props.forEach(p => panel.setValue(p[0], 0))
            }
            Rectangle { width: parent.width; height: 1; color: Theme.line }
        }
        KText { text: "Sound"; font.family: Theme.display; font.pixelSize: 17; font.weight: Font.ExtraBold }
        KText { text: "Equalizer"; color: Theme.muted; font.pixelSize: Theme.small }
        Flow {
            width: parent.width
            spacing: 6
            Repeater {
                model: panel.presets
                AbstractButton {
                    id: chip
                    required property var modelData
                    readonly property bool on: Player.eqPreset === modelData[0]
                    implicitWidth: chipText.implicitWidth + 24; implicitHeight: 30
                    hoverEnabled: true
                    focusPolicy: Qt.NoFocus
                    background: Rectangle {
                        radius: 15
                        color: chip.on ? Theme.accent : chip.hovered ? Qt.rgba(1, 1, 1, 0.2) : Qt.rgba(1, 1, 1, 0.1)
                    }
                    contentItem: KText {
                        id: chipText
                        text: chip.modelData[1]
                        color: chip.on ? Theme.bg : Theme.text
                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                        font.pixelSize: 13; font.weight: Font.DemiBold
                    }
                    onClicked: Player.setAudioFx(modelData[0], Player.normalize, Player.night)
                }
            }
        }
        ToggleRow { label: "Even out loudness"; on: Player.normalize; onClicked: Player.setAudioFx(Player.eqPreset, !on, false) }
        ToggleRow { label: "Night mode (quieter loud scenes)"; on: Player.night; onClicked: Player.setAudioFx(Player.eqPreset, false, !on) }
    }
}
