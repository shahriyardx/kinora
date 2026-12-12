import QtQuick
import app.kinora

// A thin rule between stories, with 32 px above and below.
Item {
    height: 65
    Rectangle { y: 32; width: parent.width; height: 1; color: Theme.alpha(Theme.text, 0.16) }
}
