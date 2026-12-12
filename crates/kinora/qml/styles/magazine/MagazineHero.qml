import QtQuick
import app.kinora

// Home's top in Magazine: the lead story (what Home's hero would show) and a rule, then Home's rows.
Column {
    id: hero
    property var page
    x: 40
    width: page ? page.width - 80 : 0
    topPadding: 96 + Theme.barShift
    DeviceChips { shell: hero.page.shell; width: parent.width; bottomPadding: 24 }
    Notice { bottomPadding: 24 }
    MagazineLead { id: story; shell: hero.page.shell; lead: hero.page.hero; width: parent.width }
    MagazineRule { visible: story.visible; width: parent.width }
}
