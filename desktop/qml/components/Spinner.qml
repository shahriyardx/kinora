import QtQuick
import app.kinora

// A turning progress circle.
Icon {
    name: "loader-circle"
    size: 20
    RotationAnimation on rotation { running: visible; from: 0; to: 360; duration: 900; loops: Animation.Infinite }
}
