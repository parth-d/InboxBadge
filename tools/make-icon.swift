import AppKit

// Draws the app icon at every size macOS wants into <dir>/AppIcon.iconset (run by tools/make-icon.sh).
func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
}

func draw(_ ctx: CGContext, side s: CGFloat) {
    let unit = s / 1024
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * unit, y: y * unit, width: w * unit, height: h * unit) }
    let space = CGColorSpaceCreateDeviceRGB()

    // Tile: 824 pt rounded square on the 1024 canvas (Apple's macOS icon grid), blue gradient, soft shadow.
    let tile = r(100, 100, 824, 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 184 * unit, cornerHeight: 184 * unit, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * unit), blur: 24 * unit, color: rgb(0, 0, 0, 0.35))
    ctx.setFillColor(rgb(30, 100, 232))
    ctx.addPath(tilePath); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let blue = CGGradient(colorsSpace: space, colors: [rgb(96, 182, 255), rgb(24, 92, 226)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(blue, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
    let gloss = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255, 0.22), rgb(255, 255, 255, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.midY), options: [])
    ctx.restoreGState()

    // Envelope body.
    let body = r(252, 330, 520, 372)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 56 * unit, cornerHeight: 56 * unit, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 22 * unit, color: rgb(8, 40, 120, 0.45))
    ctx.setFillColor(rgb(255, 255, 255))
    ctx.addPath(bodyPath); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    let paper = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255), rgb(222, 235, 255)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(paper, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    // Flap: a V from the top corners to the middle.
    ctx.setStrokeColor(rgb(40, 104, 228, 0.9))
    ctx.setLineWidth(28 * unit)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: body.minX + 44 * unit, y: body.maxY - 44 * unit))
    ctx.addLine(to: CGPoint(x: body.midX, y: body.midY - 22 * unit))
    ctx.addLine(to: CGPoint(x: body.maxX - 44 * unit, y: body.maxY - 44 * unit))
    ctx.strokePath()
    ctx.restoreGState()

    // Unread badge, top right of the envelope, with a white ring.
    let center = CGPoint(x: 756 * unit, y: 724 * unit)
    let radius = 112 * unit
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8 * unit), blur: 16 * unit, color: rgb(90, 0, 0, 0.45))
    ctx.setFillColor(rgb(255, 255, 255))
    ctx.fillEllipse(in: CGRect(x: center.x - radius - 18 * unit, y: center.y - radius - 18 * unit, width: 2 * (radius + 18 * unit), height: 2 * (radius + 18 * unit)))
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)); ctx.clip()
    let red = CGGradient(colorsSpace: space, colors: [rgb(255, 98, 84), rgb(214, 28, 28)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(red, start: CGPoint(x: 0, y: center.y + radius), end: CGPoint(x: 0, y: center.y - radius), options: [])
    ctx.restoreGState()
}

func png(side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    draw(ctx.cgContext, side: CGFloat(side))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count > 1 else { print("usage: make-icon.swift <iconset dir>"); exit(2) }
let dir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(side: base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try png(side: base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
