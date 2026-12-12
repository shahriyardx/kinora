import QtQuick
import app.kinora

// The "Terminal" style. Only what differs from KStyle's defaults (Ambient) is set here.
// A green CRT screen: JetBrains Mono everywhere, square corners, a box-drawn tab bar on top,
// Movies and Series as a table, scanlines behind. Parts in qml/styles/terminal.
KStyle {
    name: "Terminal"
    blurb: "A retro green computer screen with tables and keyboard keys."

    palette: ({ light: false, bg: "#071009", side: "#0a170d", panel: "#0c1d11", text: "#7dff9b", soft: "#6be488",
                muted: "#3fc865", dim: "#2f9a4d", accent: "#7dff9b", onAccent: "#071009" })

    readonly property FontLoader monoLoader: FontLoader { source: "../../fonts/JetBrainsMono.ttf" }
    uiFont: monoLoader.name
    displayFont: monoLoader.name
    monoFont: monoLoader.name
    headingWeight: Font.Bold
    headingTracking: 0
    round: 0
    tintIcons: true
    posterColors: false
    screenTint: "#8dffa8"
    lineButtons: true
    captionHeight: 48

    nav: Component { TerminalNav {} }
    library: Component { TerminalLibrary {} }
    card: Component { TerminalCard {} }
    backdrop: Component { TerminalBackdrop {} }
    home: Component { TerminalHome {} }
    picture: Component { TerminalPicture {} }
    // ASCII art made by TerminalPicture, by picture and size.
    readonly property var asciiCache: ({})
}
