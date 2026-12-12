import QtQuick
import app.kinora

// Terminal: a poster or still as green ASCII art. A tiny hidden Canvas draws the image at one pixel
// per character cell, the cells' brightness picks a character from RAMP (dark = space), and three
// text layers draw the dim, middle and bright characters in three greens. Made once per picture
// and size (cached in the style); the green-tinted image shows until it is ready.
Item {
    id: a
    property var poster: null
    readonly property string src: poster ? poster.source : ""
    readonly property string ramp: " .:-=+*#%@"

    // About one column per 6 px (1–2 ms to make at 64 columns); lines twice as tall as a column is wide. The text block is then
    // stretched to fill the picture exactly (measured from `ref`, the width of one full line).
    readonly property int cols: Math.max(16, Math.min(80, Math.round(width / 6)))
    readonly property int px: Math.max(5, Math.floor(width / cols / 0.6))
    readonly property int cellH: Math.round(width / cols * 2)
    readonly property int rows: cellH > 0 ? Math.max(1, Math.floor(height / cellH)) : 0
    readonly property string key: src + "|" + cols + "x" + rows

    property var art: null   // { dim, mid, bright }: the text of each layer

    function start() {
        art = null
        if (!src || rows < 1) return
        const hit = Theme.st.asciiCache[key]
        if (hit) { art = hit; return }
        if (cv.isImageLoaded(src)) cv.requestPaint()
        else cv.loadImage(src)
    }
    onKeyChanged: start()
    Component.onCompleted: start()

    // Brightness per cell (stretched to the picture's own darkest..brightest) → three layers.
    function build(d) {
        const n = cols * rows, lum = new Array(n)
        let lo = 1, hi = 0
        for (let i = 0; i < n; i++) {
            const l = (0.299 * d[i * 4] + 0.587 * d[i * 4 + 1] + 0.114 * d[i * 4 + 2]) / 255
            lum[i] = l; lo = Math.min(lo, l); hi = Math.max(hi, l)
        }
        const span = Math.max(0.05, hi - lo), layers = ["", "", ""]
        for (let r = 0; r < rows; r++) {
            for (let c = 0; c < cols; c++) {
                const t = (lum[r * cols + c] - lo) / span
                const ch = ramp[Math.min(ramp.length - 1, Math.floor(t * ramp.length))]
                const band = t < 0.4 ? 0 : t < 0.7 ? 1 : 2
                for (let b = 0; b < 3; b++) layers[b] += b === band ? ch : " "
            }
            if (r < rows - 1) for (let b = 0; b < 3; b++) layers[b] += "\n"
        }
        const out = { dim: layers[0], mid: layers[1], bright: layers[2] }
        // ponytail: unbounded cache, one short string set per picture; trim it if libraries get huge.
        Theme.st.asciiCache[key] = out
        art = out
    }

    Canvas {
        id: cv
        width: a.cols; height: a.rows
        opacity: 0
        renderStrategy: Canvas.Immediate
        onImageLoaded: requestPaint()
        onPaint: {
            if (!a.src || !isImageLoaded(a.src) || a.art) return
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.drawImage(a.src, 0, 0, width, height)
            a.build(ctx.getImageData(0, 0, width, height).data)
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: a.art !== null
        color: Theme.bg
        Item {
            width: ref.implicitWidth; height: a.rows * a.cellH
            transform: Scale { xScale: a.width / Math.max(1, ref.implicitWidth); yScale: a.height / Math.max(1, a.rows * a.cellH) }
            Text { id: ref; visible: false; text: "@".repeat(a.cols); font.family: Theme.mono; font.pixelSize: a.px; font.weight: Font.Bold }
            Repeater {
                model: [["dim", Theme.dim, Font.Normal], ["mid", Theme.muted, Font.Normal], ["bright", Theme.text, Font.Bold]]
                Text {
                    required property var modelData
                    text: a.art ? a.art[modelData[0]] : ""
                    color: modelData[1]
                    font.family: Theme.mono; font.pixelSize: a.px; font.weight: modelData[2]
                    lineHeightMode: Text.FixedHeight; lineHeight: a.cellH
                    textFormat: Text.PlainText
                }
            }
        }
    }
}
