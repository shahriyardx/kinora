// Draws the disk image window background (660x400 points) at 1x and 2x and joins them into background.tiff.
// Run: swift desktop/packaging/macos/dmg/make-background.swift   (only when the design changes; the TIFF is committed)
import AppKit

let size = NSSize(width: 660, height: 400)

func draw(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size   // 144 dpi for the 2x picture, so Finder shows it at 660x400 points
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(origin: .zero, size: size)

    // Light on purpose: Finder draws the icon labels in black on a picture background, in light and dark mode alike.
    let ink = NSColor(red: 0.10, green: 0.13, blue: 0.20, alpha: 1)
    NSGradient(colors: [NSColor(red: 0.86, green: 0.89, blue: 0.95, alpha: 1), NSColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1)])!
        .draw(in: rect, angle: 90)
    NSGradient(colors: [NSColor(red: 0.55, green: 0.50, blue: 0.95, alpha: 0.28), .clear])!
        .draw(fromCenter: NSPoint(x: 330, y: 400), radius: 0, toCenter: NSPoint(x: 330, y: 400), radius: 380, options: [])

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, y: CGFloat) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                    .foregroundColor: ink.withAlphaComponent(alpha), .paragraphStyle: style]
        (s as NSString).draw(in: NSRect(x: 0, y: y, width: size == 0 ? 0 : 660, height: size * 1.4), withAttributes: attrs)
    }
    text("Drag Kinora to Applications", size: 26, weight: .semibold, alpha: 0.92, y: 320)
    text("Then open it from your Applications folder", size: 13, weight: .regular, alpha: 0.60, y: 292)
    text("First launch: right-click Kinora and choose Open.", size: 11, weight: .regular, alpha: 0.50, y: 24)

    // Arrow between the two icons (their centers sit at y = 210 from the top, so 190 from the bottom).
    let arrow = NSBezierPath()
    arrow.lineWidth = 3; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    arrow.setLineDash([2, 9], count: 2, phase: 0)
    arrow.move(to: NSPoint(x: 258, y: 200)); arrow.line(to: NSPoint(x: 392, y: 200))
    ink.withAlphaComponent(0.40).setStroke(); arrow.stroke()
    let head = NSBezierPath()
    head.lineWidth = 3; head.lineCapStyle = .round; head.lineJoinStyle = .round
    head.move(to: NSPoint(x: 380, y: 212)); head.line(to: NSPoint(x: 398, y: 200)); head.line(to: NSPoint(x: 380, y: 188))
    ink.withAlphaComponent(0.55).setStroke(); head.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let tmp = FileManager.default.temporaryDirectory
for (scale, name) in [(1.0, "bg1.png"), (2.0, "bg2.png")] {
    try! draw(scale: scale).representation(using: .png, properties: [:])!.write(to: tmp.appendingPathComponent(name))
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
p.arguments = ["-cathidpicheck", tmp.appendingPathComponent("bg1.png").path, tmp.appendingPathComponent("bg2.png").path,
               "-out", dir.appendingPathComponent("background.tiff").path]
try! p.run(); p.waitUntilExit()
print("wrote", dir.appendingPathComponent("background.tiff").path, p.terminationStatus)
