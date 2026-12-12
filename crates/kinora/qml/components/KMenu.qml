import QtQuick
import QtQuick.Controls.Basic
import app.kinora

// A menu built from plain objects each time it opens (like the Mac app's context menu):
//   {text, action, checked?, enabled?} | {separator: true} | {text, items: [...]}
Menu {
    id: menu
    property var items: []
    padding: 6
    width: 240
    delegate: KMenuItem {}
    background: Rectangle {
        implicitWidth: 240
        color: Theme.panel
        radius: Theme.r(12)
        border.color: Theme.line
    }

    Component { id: itemC; KMenuItem {} }
    Component { id: sepC; MenuSeparator { contentItem: Rectangle { implicitHeight: 1; color: Theme.line } } }

    Component.onCompleted: {
        let w = 200
        for (const it of items) {
            if (it.separator) {
                addItem(sepC.createObject(menu.contentItem))
            } else if (it.items) {
                addMenu(Qt.createComponent("KMenu.qml").createObject(menu.contentItem, { title: it.text, items: it.items }))
                w = Math.max(w, it.text.length * 8 + 70)
            } else {
                const mi = itemC.createObject(menu.contentItem, { text: it.text, checkable: it.checked !== undefined,
                                                      checked: !!it.checked, enabled: it.enabled !== false })
                if (it.action) mi.triggered.connect(it.action)
                addItem(mi)
                w = Math.max(w, mi.implicitWidth)
            }
        }
        width = Math.min(w + padding * 2, 420)
    }
}
