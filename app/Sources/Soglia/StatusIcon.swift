import AppKit
import SogliaKit

/// The menu bar battery: filled to the current level, with a notch where the
/// limit sits and a bolt while charging. A template image, so macOS tints it.
enum StatusIcon {
    static func image(percent: Int?, limit: Int, state: ChargeState?) -> NSImage {
        let size = NSSize(width: 25, height: 13)
        let image = NSImage(size: size, flipped: false) { _ in
            draw(percent: percent, limit: limit, state: state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = percent.map { "Batteria \(Wording.percent($0, after: "al"))" } ?? "Soglia"
        return image
    }

    private static func draw(percent: Int?, limit: Int, state: ChargeState?) {
        let body = NSRect(x: 0.75, y: 0.75, width: 21, height: 11.5)
        let outline = NSBezierPath(roundedRect: body, xRadius: 3.2, yRadius: 3.2)
        outline.lineWidth = 1.2
        NSColor.black.withAlphaComponent(percent == nil ? 0.45 : 0.6).setStroke()
        outline.stroke()

        let nub = NSBezierPath(roundedRect: NSRect(x: 22.6, y: 4.3, width: 1.8, height: 4.4), xRadius: 0.9, yRadius: 0.9)
        NSColor.black.withAlphaComponent(0.6).setFill()
        nub.fill()

        let inner = body.insetBy(dx: 1.9, dy: 1.9)
        if let percent {
            let width = max(1.5, inner.width * CGFloat(min(max(percent, 0), 100)) / 100)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: width, height: inner.height), xRadius: 1.4, yRadius: 1.4).fill()
        }

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if limit < 100 {
            let x = inner.minX + inner.width * CGFloat(limit) / 100
            context.saveGState()
            context.setBlendMode(.xor)
            NSColor.black.setFill()
            NSBezierPath(rect: NSRect(x: x - 0.6, y: body.minY + 0.6, width: 1.2, height: body.height - 1.2)).fill()
            context.restoreGState()
        }

        if state == .charging || state == .toppingUp {
            context.saveGState()
            context.setBlendMode(.destinationOut)
            bolt(center: NSPoint(x: body.midX, y: body.midY), scale: 1.25).fill()
            context.restoreGState()
            NSColor.black.setFill()
            bolt(center: NSPoint(x: body.midX, y: body.midY), scale: 0.8).fill()
        }
    }

    private static func bolt(center: NSPoint, scale: CGFloat) -> NSBezierPath {
        let points: [(CGFloat, CGFloat)] = [(0.8, 5), (-3, -0.6), (-0.2, -0.6), (-0.8, -5), (3, 0.6), (0.2, 0.6)]
        let path = NSBezierPath()
        for (index, point) in points.enumerated() {
            let location = NSPoint(x: center.x + point.0 * scale, y: center.y + point.1 * scale)
            if index == 0 { path.move(to: location) } else { path.line(to: location) }
        }
        path.close()
        return path
    }
}
