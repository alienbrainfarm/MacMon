// Draws the MacMon app icon at 1024px into the path given as argv[1].
import AppKit

let s: CGFloat = 1024
let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
    let ctx = NSGraphicsContext.current!.cgContext
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let path = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.12, blue: 0.17, alpha: 1),
                        NSColor(srgbRed: 0.04, green: 0.05, blue: 0.07, alpha: 1)])!.draw(in: path, angle: -90)
    path.addClip()

    // grid lines
    NSColor(white: 1, alpha: 0.07).setStroke()
    for i in 1...3 {
        let y = tile.minY + 170 + CGFloat(i) * 130
        let g = NSBezierPath(); g.move(to: NSPoint(x: tile.minX + 90, y: y)); g.line(to: NSPoint(x: tile.maxX - 90, y: y))
        g.lineWidth = 6; g.stroke()
    }

    // CPU-style line chart with filled area
    let xs: [CGFloat] = [0, 0.12, 0.24, 0.36, 0.48, 0.6, 0.72, 0.84, 1]
    let ys: [CGFloat] = [0.18, 0.42, 0.30, 0.66, 0.48, 0.82, 0.55, 0.70, 0.40]
    let left = tile.minX + 90, w = tile.width - 180, bottom = tile.minY + 170, h: CGFloat = 470
    let line = NSBezierPath()
    for (i, x) in xs.enumerated() {
        let p = NSPoint(x: left + x * w, y: bottom + ys[i] * h)
        i == 0 ? line.move(to: p) : line.line(to: p)
    }
    let area = line.copy() as! NSBezierPath
    area.line(to: NSPoint(x: left + w, y: bottom)); area.line(to: NSPoint(x: left, y: bottom)); area.close()
    ctx.saveGState()
    area.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.22, green: 0.85, blue: 0.75, alpha: 0.55),
                        NSColor(srgbRed: 0.65, green: 0.55, blue: 0.98, alpha: 0.05)])!
        .draw(in: NSRect(x: left, y: bottom, width: w, height: h), angle: -90)
    ctx.restoreGState()
    NSColor(srgbRed: 0.22, green: 0.85, blue: 0.75, alpha: 1).setStroke()
    line.lineWidth = 30; line.lineJoinStyle = .round; line.lineCapStyle = .round; line.stroke()

    // core bars along the bottom
    let colors: [NSColor] = [.systemTeal, .systemPurple, .systemYellow, .systemPink, .systemTeal, .systemPurple]
    for i in 0..<6 {
        let bw: CGFloat = 70, gap = (w - bw * 6) / 5
        let r = NSRect(x: left + CGFloat(i) * (bw + gap), y: tile.minY + 70, width: bw, height: 60)
        colors[i].withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).fill()
    }
    return true
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
