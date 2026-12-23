// swift tools/make-icon.swift <output folder>
// Draws the app icon at every size macOS asks for.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, a])!
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil) }

func draw(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    c.scaleBy(x: s, y: s)
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ col: CGColor) { c.setShadow(offset: CGSize(width: 0, height: dy * s), blur: blur * s, color: col) }
    func gradient(_ path: CGPath, _ top: UInt32, _ bottom: UInt32) {
        c.saveGState(); c.addPath(path); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
        let b = path.boundingBox
        c.drawLinearGradient(g, start: CGPoint(x: b.midX, y: b.maxY), end: CGPoint(x: b.midX, y: b.minY), options: [])
        c.restoreGState()
    }
    // Apple's icon grid: an 824 pt tile inside 1024.
    let tile = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    c.saveGState(); shadow(-10, 22, color(0, 0.35)); c.setFillColor(color(0x1B4FD8)); c.addPath(tile); c.fillPath(); c.restoreGState()
    gradient(tile, 0x36B6FF, 0x2B3FD6)

    // The floating keyboard. Small sizes get fewer, bigger keys so they stay readable.
    let small = px <= 32
    let board = small ? CGRect(x: 170, y: 270, width: 684, height: 484) : CGRect(x: 180, y: 312, width: 664, height: 420)
    let slab = rounded(board, 76)
    c.saveGState(); shadow(-34, 60, color(0x0A1550, 0.55)); c.setFillColor(color(0xFFFFFF)); c.addPath(slab); c.fillPath(); c.restoreGState()
    gradient(slab, 0xFFFFFF, 0xDFE8FB)

    let rows: [[CGFloat]] = small ? [[1, 1, 1], [1, 3, 1]] : [[1, 1, 1, 1, 1], [1, 1, 1, 1, 1], [1, 3.2, 1]]
    let accent = small ? (0, 1) : (1, 2)
    let gap: CGFloat = small ? 44 : 24, pad: CGFloat = small ? 62 : 46
    let h = (board.height - 2 * pad - gap * CGFloat(rows.count - 1)) / CGFloat(rows.count)
    for (r, row) in rows.enumerated() {
        let unit = (board.width - 2 * pad - gap * CGFloat(row.count - 1)) / row.reduce(0, +)
        var x = board.minX + pad
        for (i, w) in row.enumerated() {
            let key = CGRect(x: x, y: board.maxY - pad - h - CGFloat(r) * (h + gap), width: unit * w, height: h)
            x += unit * w + gap
            let lit = (r, i) == accent
            if lit {
                c.saveGState(); shadow(-6, 34, color(0xFF7A1A, 0.75)); c.setFillColor(color(0xFF8A2A)); c.addPath(rounded(key, 24)); c.fillPath(); c.restoreGState()
                gradient(rounded(key, 24), 0xFFB03B, 0xFF6A1F)
            } else {
                gradient(rounded(key, 24), 0x4A5C94, 0x2C3A6B)
            }
        }
    }
    return c.makeImage()!
}

for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    let png = NSBitmapImageRep(cgImage: draw(points * scale)).representation(using: .png, properties: [:])!
    try png.write(to: out.appending(path: name))
}
