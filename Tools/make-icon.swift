// Generates the app icon:  swift Tools/make-icon.swift [outdir.iconset]
//   then: iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
// Original artwork: the three fitness hexagons around a pulse line.
import AppKit

let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.98, 0.66, 0.10), (0.05, 0.72, 0.66), (0.60, 0.47, 0.97)]   // as HexagonStyle

func corners(_ c: CGPoint, _ r: CGFloat) -> [CGPoint] {                    // pointy top, clockwise (y up)
    (0..<6).map { k in let a = (90 - CGFloat(k) * 60) * .pi / 180; return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r) }
}
func trace(_ c: CGPoint, _ r: CGFloat, _ f: CGFloat) -> CGPath {
    let v = corners(c, r), p = CGMutablePath(), edges = min(max(f, 0), 1) * 6, whole = Int(edges)
    p.move(to: v[0])
    for k in 0..<whole { p.addLine(to: v[(k + 1) % 6]) }
    let part = edges - CGFloat(whole)
    if part > 0, whole < 6 { let a = v[whole], b = v[(whole + 1) % 6]; p.addLine(to: CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)) }
    if f >= 1 { p.closeSubpath() }
    return p
}

func draw(_ ctx: CGContext, _ S: CGFloat) {
    let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = gc
    defer { NSGraphicsContext.restoreGraphicsState() }
    let u = S / 1024
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    let tile = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * u, yRadius: 185 * u)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 24 * u, color: rgb(0, 0, 0, 0.35))
    NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).setFill(); tilePath.fill()
    ctx.restoreGState()
    ctx.saveGState(); tilePath.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.18, green: 0.20, blue: 0.27, alpha: 1), NSColor(srgbRed: 0.05, green: 0.06, blue: 0.09, alpha: 1)])!.draw(in: tile, angle: -75)

    let c = CGPoint(x: 512 * u, y: 512 * u)
    let radii: [CGFloat] = [336, 250, 164], progress: [CGFloat] = [0.86, 0.68, 0.78]
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(64 * u)
    for i in 0..<3 {
        let (r, g, b) = colors[i]
        ctx.addPath(trace(c, radii[i] * u, 1)); ctx.setStrokeColor(rgb(r, g, b, 0.20)); ctx.strokePath()
        ctx.addPath(trace(c, radii[i] * u, progress[i])); ctx.setStrokeColor(rgb(r, g, b)); ctx.strokePath()
    }
    // pulse line in the middle
    let pts: [(CGFloat, CGFloat)] = [(-78, -4), (-36, -4), (-16, 36), (12, -46), (36, 14), (50, -4), (78, -4)]
    ctx.setLineWidth(22 * u); ctx.setStrokeColor(rgb(1, 1, 1))
    ctx.move(to: CGPoint(x: c.x + pts[0].0 * u, y: c.y + pts[0].1 * u))
    for p in pts.dropFirst() { ctx.addLine(to: CGPoint(x: c.x + p.0 * u, y: c.y + p.1 * u)) }
    ctx.strokePath()
    ctx.restoreGState()
}

func png(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    draw(ctx, CGFloat(size))
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: out)
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! png(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! png(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
