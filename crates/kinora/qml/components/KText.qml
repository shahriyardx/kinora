import QtQuick
import app.kinora

// Text in the UI font. Plain text only: titles, tags and track names come from untrusted files.
Text {
    color: Theme.text
    font.family: Theme.ui
    font.pixelSize: Theme.body
    textFormat: Text.PlainText
    elide: Text.ElideRight
}
