import QtQuick
import app.kinora

// The offline / TMDB error notice from the last metadata lookup.
Row {
    visible: Library.notice !== ""
    spacing: 8
    Icon { name: "wifi-off"; size: 16; opacity: 0.6; anchors.verticalCenter: parent.verticalCenter }
    KText { text: Library.notice; color: Theme.muted; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
}
