import QtQuick
import app.kinora

// A text link with a thin underline: ink (or muted when `quiet`), red on hover.
Text {
    id: link
    property bool quiet: false
    signal activated()
    color: hov.hovered ? Theme.accent : quiet ? Theme.muted : Theme.text
    font.family: Theme.ui; font.pixelSize: 14; font.weight: Font.DemiBold
    textFormat: Text.PlainText
    bottomPadding: 3
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: link.color }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: link.activated() }
}
