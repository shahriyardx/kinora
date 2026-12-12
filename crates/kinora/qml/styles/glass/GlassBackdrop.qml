import QtQuick
import QtQuick.Shapes
import app.kinora

// Glass backdrop: three soft glows in the colours of the newest posters over the dark base,
// drifting slowly. Radial gradients are already soft, so nothing needs a blur pass; the drift
// stops while the window is not focused.
Rectangle {
    id: back
    color: Theme.bg

    readonly property var titles: JSON.parse(Library.titles).filter(t => t.kind !== "video").slice(-3).reverse()
    readonly property var pals: JSON.parse(Library.palettes)
    onTitlesChanged: titles.forEach(t => Library.wantPalette(t.id))
    Component.onCompleted: titles.forEach(t => Library.wantPalette(t.id))
    // The posters' bright colours made vivid (posters are often brown), else the mockup's blue,
    // pink and teal. Posters of one hue (all warm, say) would give one muddy glow, so a hue close
    // to an earlier one is turned a third of the way round the colour wheel.
    readonly property var tones: {
        const fallback = ["#4f7fb8", "#c75a8a", "#3aa6a0"], hues = []
        return fallback.map((f, i) => {
            const p = titles[i] ? pals[titles[i].id] : null
            if (!p) return f
            const k = Qt.lighter(p.accent, 1)
            let h = Math.max(0, k.hslHue)
            if (hues.some(o => Math.min(Math.abs(o - h), 1 - Math.abs(o - h)) < 0.15)) h = (hues[0] + i / 3) % 1
            hues.push(h)
            return Qt.hsla(h, Math.max(0.55, k.hslSaturation), 0.5, 1)
        })
    }

    component Glow: Shape {
        id: glow
        property color tone
        property real strength: 0.5
        property real cx; property real cy   // centre, as a fraction of the window
        property real dx; property real dy   // drift, in px
        property int period: 40000
        property real t: 0
        width: Math.max(back.width, back.height) * 0.9; height: width
        x: back.width * cx - width / 2 + dx * Math.sin(t * 2 * Math.PI)
        y: back.height * cy - height / 2 + dy * Math.cos(t * 2 * Math.PI)
        NumberAnimation on t { from: 0; to: 1; duration: glow.period; loops: Animation.Infinite; running: back.Window.active }
        ShapePath {
            strokeColor: "transparent"
            fillGradient: RadialGradient {
                centerX: glow.width / 2; centerY: glow.height / 2; focalX: centerX; focalY: centerY
                centerRadius: glow.width / 2; focalRadius: 0
                GradientStop { position: 0; color: Theme.alpha(glow.tone, glow.strength) }
                GradientStop { position: 0.45; color: Theme.alpha(glow.tone, glow.strength * 0.4) }
                GradientStop { position: 1; color: "transparent" }
            }
            PathRectangle { width: glow.width; height: glow.height }
        }
    }

    Glow { tone: back.tones[0]; strength: 0.65; cx: 0.75; cy: 0.15; dx: 90; dy: 50; period: 47000 }
    Glow { tone: back.tones[1]; strength: 0.55; cx: 0.2; cy: 0.9; dx: -70; dy: 60; period: 59000 }
    Glow { tone: back.tones[2]; strength: 0.4; cx: 0.5; cy: 0.5; dx: 60; dy: -80; period: 71000 }
    // A light veil so white text stays readable over the brightest glow.
    Rectangle { anchors.fill: parent; color: Theme.alpha(Theme.bg, 0.25) }
}
