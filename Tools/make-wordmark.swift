// Generates the JICompanion wordmark:  swift Tools/make-wordmark.swift [outdir]
// Writes Wordmark-dark.png (dark text, for light backgrounds), Wordmark-light.png (light text) and Wordmark-preview.png.
import AppKit

let colors = [NSColor(srgbRed: 0.98, green: 0.66, blue: 0.10, alpha: 1), NSColor(srgbRed: 0.05, green: 0.68, blue: 0.62, alpha: 1),
              NSColor(srgbRed: 0.55, green: 0.42, blue: 0.93, alpha: 1)]

func hexagon(_ c: CGPoint, _ r: CGFloat, _ f: CGFloat) -> NSBezierPath {
    let v = (0..<6).map { k -> CGPoint in let a = (90 - CGFloat(k) * 60) * .pi / 180; return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r) }
    let p = NSBezierPath(), edges = min(max(f, 0), 1) * 6, whole = Int(edges)
    p.move(to: v[0])
    for k in 0..<whole { p.line(to: v[(k + 1) % 6]) }
    let part = edges - CGFloat(whole)
    if part > 0, whole < 6 { let a = v[whole], b = v[(whole + 1) % 6]; p.line(to: CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)) }
    if f >= 1 { p.close() }
    p.lineCapStyle = .round; p.lineJoinStyle = .round
    return p
}

func text(_ ink: NSColor) -> NSAttributedString {
    let s = NSMutableAttributedString(string: "JI", attributes: [.font: NSFont.systemFont(ofSize: 250, weight: .heavy), .foregroundColor: ink, .kern: 4])
    s.append(NSAttributedString(string: "Companion", attributes: [.font: NSFont.systemFont(ofSize: 250, weight: .light), .foregroundColor: ink]))
    return s
}
let H: CGFloat = 520, textX: CGFloat = 520
let size = CGSize(width: (textX + text(.black).size().width + 60).rounded(.up), height: H)

func draw(_ ink: NSColor) {
    let c = CGPoint(x: 250, y: H / 2)
    let radii: [CGFloat] = [200, 148, 96], progress: [CGFloat] = [0.86, 0.68, 0.78]
    for i in 0..<3 {
        let track = hexagon(c, radii[i], 1); track.lineWidth = 38; colors[i].withAlphaComponent(0.22).setStroke(); track.stroke()
        let p = hexagon(c, radii[i], progress[i]); p.lineWidth = 38; colors[i].setStroke(); p.stroke()
    }
    let t = text(ink)
    t.draw(at: CGPoint(x: textX, y: H / 2 - NSFont.systemFont(ofSize: 250).capHeight / 2 + NSFont.systemFont(ofSize: 250).descender))
}

func render(width: Int, height: Int, _ body: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = gc
    body(gc.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/Brand"
let dark = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1), light = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1)
func write(_ rep: NSBitmapImageRep, _ name: String) { try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name)")) }
let w = Int(size.width), h = Int(size.height)
write(render(width: w, height: h) { _ in draw(dark) }, "Wordmark-dark.png")
write(render(width: w, height: h) { _ in draw(light) }, "Wordmark-light.png")
write(render(width: w, height: h * 2) { ctx in
    NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1).setFill(); NSBezierPath(rect: CGRect(x: 0, y: H, width: size.width, height: H)).fill()
    NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: size.width, height: H)).fill()
    ctx.saveGState(); ctx.translateBy(x: 0, y: H); draw(dark); ctx.restoreGState()
    draw(light)
}, "Wordmark-preview.png")
