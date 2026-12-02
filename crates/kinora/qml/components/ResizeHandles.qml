import QtQuick

// Edge and corner strips that start a system resize (the window has no frame).
Item {
    id: root
    anchors.fill: parent
    property int grip: 6
    readonly property var win: Window.window
    enabled: win && win.visibility !== Window.FullScreen
    component Handle: MouseArea {
        required property int edges
        acceptedButtons: Qt.LeftButton
        onPressed: root.win.startSystemResize(edges)
    }
    Handle { edges: Qt.LeftEdge; x: 0; y: grip; width: grip; height: parent.height - 2 * grip; cursorShape: Qt.SizeHorCursor }
    Handle { edges: Qt.RightEdge; x: parent.width - grip; y: grip; width: grip; height: parent.height - 2 * grip; cursorShape: Qt.SizeHorCursor }
    Handle { edges: Qt.TopEdge; x: grip; y: 0; width: parent.width - 2 * grip; height: grip; cursorShape: Qt.SizeVerCursor }
    Handle { edges: Qt.BottomEdge; x: grip; y: parent.height - grip; width: parent.width - 2 * grip; height: grip; cursorShape: Qt.SizeVerCursor }
    Handle { edges: Qt.LeftEdge | Qt.TopEdge; width: grip * 2; height: grip * 2; cursorShape: Qt.SizeFDiagCursor }
    Handle { edges: Qt.RightEdge | Qt.TopEdge; x: parent.width - grip * 2; width: grip * 2; height: grip * 2; cursorShape: Qt.SizeBDiagCursor }
    Handle { edges: Qt.LeftEdge | Qt.BottomEdge; y: parent.height - grip * 2; width: grip * 2; height: grip * 2; cursorShape: Qt.SizeBDiagCursor }
    Handle { edges: Qt.RightEdge | Qt.BottomEdge; x: parent.width - grip * 2; y: parent.height - grip * 2; width: grip * 2; height: grip * 2; cursorShape: Qt.SizeFDiagCursor }
}
