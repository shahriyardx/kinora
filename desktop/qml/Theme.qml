pragma Singleton
import QtQuick

// Colours, fonts and sizes of the dark "Ambient" look.
QtObject {
    readonly property color bg: "#0b141b"
    readonly property color text: "#f2f5f7"
    readonly property color muted: "#97a6b0"
    readonly property color accent: "#7fd3ea"
    readonly property color panel: Qt.rgba(0.06, 0.1, 0.13, 0.97)
    readonly property color line: Qt.rgba(1, 1, 1, 0.12)
    readonly property color hover: Qt.rgba(1, 1, 1, 0.14)
    readonly property color danger: "#ff6b6b"

    readonly property FontLoader displayLoader: FontLoader { source: "../fonts/BricolageGrotesque.ttf" }
    readonly property FontLoader uiLoader: FontLoader { source: "../fonts/Inter.ttf" }
    readonly property string display: displayLoader.name
    readonly property string ui: uiLoader.name

    readonly property int small: 12
    readonly property int body: 14
    readonly property int title: 30

    // 0:00 / 1:02:03, as formatTime in the Mac app.
    function time(t) {
        if (!isFinite(t) || t < 0) t = 0
        const s = Math.floor(t), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), sec = s % 60
        const pad = n => (n < 10 ? "0" : "") + n
        return h > 0 ? h + ":" + pad(m) + ":" + pad(sec) : m + ":" + pad(sec)
    }

    function icon(name) { return Qt.resolvedUrl("icons/" + name + ".svg") }
}
