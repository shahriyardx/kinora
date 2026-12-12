import QtQuick
import app.kinora

// Screenshot run for docs/themes-design.md ("Checks"), started by shots.sh with --shots.
// Shows each page in each theme and prints "shot <theme>-<page>"; shots.sh grabs the screen on
// each line. Quits when done.
Item {
    id: run
    required property var target         // the Shell
    required property string clip         // a test video for the player shot
    readonly property var pages: ["home", "movies", "series", "videos", "title", "streams", "downloads", "discover", "wishlist", "settings", "player"]
    // --shot-styles=cinema,glass: only those styles (all by default), each in its own colours or Ambient's.
    readonly property var looks: {
        const a = (Qt.application.arguments.find(a => a.startsWith("--shot-styles=")) || "").slice(14)
        return a ? a.split(",") : Theme.styleOrder
    }
    property int n: 0                     // shot number: theme n / pages.length, page n % pages.length
    property bool ready: false            // page shown, waiting one tick for images and fades

    function show(page) {
        target.settings = page === "settings"
        target.tab = "General"
        target.detail = page === "title" && target.titles.length ? target.titles[0].id : ""
        if (["home", "movies", "series", "videos", "streams", "downloads", "discover", "wishlist"].includes(page)) target.section = page
        if (page === "player") Library.open(["file://" + clip])
    }

    Timer {
        interval: 1500; running: true; repeat: true
        onTriggered: {
            if (run.n >= run.looks.length * run.pages.length) { Qt.quit(); return }
            const theme = run.looks[Math.floor(run.n / run.pages.length)], page = run.pages[run.n % run.pages.length]
            if (!run.ready) {
                Config.set("style", theme)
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
