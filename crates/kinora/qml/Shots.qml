import QtQuick
import app.kinora

// Screenshot run for docs/themes-design.md ("Checks"), started by shots.sh with --shots.
// Shows each page in each theme and prints "shot <theme>-<page>"; shots.sh grabs the screen on
// each line. Quits when done.
Item {
    id: run
    required property var target         // the Shell
    required property string clip         // a test video for the player shot
    readonly property var pages: ["home", "movies", "title", "streams", "downloads", "settings", "player"]
    property int n: 0                     // shot number: theme n / pages.length, page n % pages.length
    property bool ready: false            // page shown, waiting one tick for images and fades

    function show(page) {
        target.settings = page === "settings"
        target.tab = "General"
        target.detail = page === "title" && target.titles.length ? target.titles[0].id : ""
        if (["home", "movies", "streams", "downloads"].includes(page)) target.section = page
        if (page === "player") Library.open(["file://" + clip])
    }

    Timer {
        interval: 1500; running: true; repeat: true
        onTriggered: {
            if (run.n >= Theme.order.length * run.pages.length) { Qt.quit(); return }
            const theme = Theme.order[Math.floor(run.n / run.pages.length)], page = run.pages[run.n % run.pages.length]
            if (!run.ready) {
                Config.set("theme", theme)
                run.show(page)
                run.ready = true
                return
            }
            console.log("shot " + theme + "-" + page)
            if (page === "player") Player.stop()
            run.ready = false
            run.n++
        }
    }
}
