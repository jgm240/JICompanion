import AppKit
import CompanionKit

enum PreviewRenderer {
    static func draw(_ p: FilePreview, in cg: CGContext, size: CGSize) {
        let gc = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        defer { NSGraphicsContext.restoreGraphicsState() }

        // Background
        NSColor(calibratedWhite: 0.97, alpha: 1).setFill()
        NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()

        // Text block at the top
        let margin: CGFloat = 28
        var y = size.height - margin
        func text(_ s: String, font: NSFont, color: NSColor) {
            let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
            let h = a.size().height
            y -= h
            a.draw(in: CGRect(x: margin, y: y, width: size.width - 2 * margin, height: h + 2))
            y -= 4
        }
        text(p.kind.uppercased(), font: .systemFont(ofSize: 13, weight: .semibold), color: .secondaryLabelColor)
        text(p.title, font: .systemFont(ofSize: 30, weight: .bold), color: .black)
        for l in p.lines { text(l, font: .systemFont(ofSize: 16), color: NSColor(calibratedWhite: 0.25, alpha: 1)) }

        // Map area
        let area = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: max(40, y - margin - 8))
        NSColor.white.setFill()
        let panel = NSBezierPath(roundedRect: area, xRadius: 12, yRadius: 12)
        panel.fill()
        NSColor(calibratedWhite: 0.85, alpha: 1).setStroke(); panel.lineWidth = 1; panel.stroke()

        let all = p.route + p.markers
        guard all.count >= 1 else { return }
        let lats = all.map(\.lat), lons = all.map(\.lon)
        let minLat = lats.min()!, maxLat = lats.max()!, minLon = lons.min()!, maxLon = lons.max()!
        let midLat = (minLat + maxLat) / 2
        let kx = cos(midLat * .pi / 180)                       // shrink longitude so the shape isn't stretched
        let w = max((maxLon - minLon) * kx, 1e-6), h = max(maxLat - minLat, 1e-6)
        let inner = area.insetBy(dx: 24, dy: 24)
        let scale = min(inner.width / w, inner.height / h)
        let ox = inner.midX - w * scale / 2, oy = inner.midY - h * scale / 2
        func pt(_ c: FilePreview.Coordinate) -> CGPoint {
            CGPoint(x: ox + (c.lon - minLon) * kx * scale, y: oy + (c.lat - minLat) * scale)
        }

        if p.route.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = 4; path.lineCapStyle = .round; path.lineJoinStyle = .round
            path.move(to: pt(p.route[0]))
            for c in p.route.dropFirst() { path.line(to: pt(c)) }
            NSColor.systemBlue.setStroke(); path.stroke()
            func dot(_ c: FilePreview.Coordinate, _ color: NSColor) {
                let q = pt(c); color.setFill()
                NSBezierPath(ovalIn: CGRect(x: q.x - 7, y: q.y - 7, width: 14, height: 14)).fill()
                NSColor.white.setStroke(); let o = NSBezierPath(ovalIn: CGRect(x: q.x - 7, y: q.y - 7, width: 14, height: 14)); o.lineWidth = 2; o.stroke()
            }
            dot(p.route.first!, .systemGreen); dot(p.route.last!, .systemRed)
        }
        for m in p.markers {
            let q = pt(m); NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: CGRect(x: q.x - 6, y: q.y - 6, width: 12, height: 12)).fill()
        }
    }
}
