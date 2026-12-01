import QtQuick
import app.kinora

// Our own minimize / maximize (or full screen) / close buttons. Hidden under tiling compositors.
Row {
    id: r
    property bool fullscreenButton: false   // the middle button toggles full screen instead of maximize
    signal fullscreenClicked()
    visible: !Prefs.tiling
    spacing: 2
    IconButton { iconName: "minus"; size: 36; tip: "Minimize"; onClicked: Window.window.showMinimized() }
    IconButton {
        size: 36
        iconName: r.fullscreenButton ? (Window.window.visibility === Window.FullScreen ? "minimize" : "maximize")
                                 : (Window.window.visibility === Window.Maximized ? "copy" : "square")
        iconScale: r.fullscreenButton ? 0.5 : 0.42
        tip: r.fullscreenButton ? "Full screen (F)" : "Maximize"
        onClicked: {
            if (r.fullscreenButton) r.fullscreenClicked()
            else if (Window.window.visibility === Window.Maximized) Window.window.showNormal()
            else Window.window.showMaximized()
        }
    }
    IconButton { iconName: "x"; size: 36; tip: "Close"; onClicked: Window.window.close() }
}
