pragma Singleton
import QtQuick
import app.kinora

// The settings as a JS object (`s`), and `set` to change one.
QtObject {
    readonly property var s: JSON.parse(Prefs.values)
    function set(key, value) { Prefs.set(key, JSON.stringify(value)) }
}
