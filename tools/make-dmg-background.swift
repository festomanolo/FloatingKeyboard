// swift tools/make-dmg-background.swift <output .tiff>
// Draws the installer window's background, sharp on Retina screens too.
// Icon centres must match create-dmg.sh: the app at (180, 178), Applications at (480, 178).
import AppKit

// Taller than the content: with Finder's tab bar on, the window shows less of it.
let size = NSSize(width: 660, height: 500)

func text(_ s: String, _ font: NSFont, _ color: NSColor, centre x: CGFloat, top y: CGFloat, width: CGFloat = 600) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineSpacing = 3
    (s as NSString).draw(with: NSRect(x: x - width / 2, y: y, width: width, height: 200), options: .usesLineFragmentOrigin,
                         attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
}
func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw() {
    let ink = color(0x16235C), quiet = color(0x4A5785), blue = color(0x2F6BEB)
    NSGradient(starting: color(0xF6F9FF), ending: color(0xDCE8FF))!.draw(in: NSRect(origin: .zero, size: size), angle: 90)
    text("Drag the keyboard onto Applications", .systemFont(ofSize: 23, weight: .bold), ink, centre: 330, top: 34)

    // Finder writes the names in black or white, depending on the Mac's appearance.
    // This blue is dark enough for white and light enough for black.
    for x in [180.0, 480.0] {
        color(0x4F83E6).setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 72, y: 246, width: 144, height: 24), xRadius: 12, yRadius: 12).fill()
    }

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 274, y: 178)); arrow.line(to: NSPoint(x: 384, y: 178))
    arrow.move(to: NSPoint(x: 364, y: 158)); arrow.line(to: NSPoint(x: 385, y: 178)); arrow.line(to: NSPoint(x: 364, y: 198))
    arrow.lineWidth = 7; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    blue.setStroke(); arrow.stroke()

    NSColor.white.withAlphaComponent(0.75).setFill()
    NSBezierPath(roundedRect: NSRect(x: 40, y: 310, width: 580, height: 98), xRadius: 14, yRadius: 14).fill()
    text("The first time you open it, macOS will block it", .systemFont(ofSize: 14, weight: .semibold), ink, centre: 330, top: 325)
    text("Click Done. Then go to System Settings → Privacy & Security,\nscroll down and click Open Anyway. You do this once per version.",
         .systemFont(ofSize: 13), quiet, centre: 330, top: 349)
}

let image = NSImage(size: size)
for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    // Top-left origin, like Finder's icon positions.
    context.cgContext.translateBy(x: 0, y: size.height)
    context.cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    draw()
    image.addRepresentation(rep)
}
try! image.tiffRepresentation(using: .lzw, factor: 0)!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
