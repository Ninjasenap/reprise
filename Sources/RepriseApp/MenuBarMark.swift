import AppKit

/// The Reprise app icon simplified for template rendering at menu bar sizes.
@MainActor
enum MenuBarMark {
    static func make() -> NSImage {
        // AppKit may draw on a background thread. Keep the handler stateless.
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { @Sendable rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: rect.midX, y: rect.midY)
            let scale = min(rect.width, rect.height) / 18
            context.scaleBy(x: scale, y: scale)
            context.setShouldAntialias(true)
            let ink = CGColor(gray: 0, alpha: 1)

            // Six separate sectors, with a clear point on each outer edge.
            context.setStrokeColor(ink)
            context.setLineWidth(2.6)
            context.setLineCap(.butt)
            let halfAngle = CGFloat(23) * .pi / 180
            for index in 0..<6 {
                let angle = CGFloat.pi / 2 - CGFloat(index) * .pi / 3
                context.beginPath()
                context.addArc(center: .zero, radius: 6.7, startAngle: angle - halfAngle,
                               endAngle: angle + halfAngle, clockwise: false)
                context.strokePath()
            }

            // As in Scripts/make-icon.swift, the compass points to two o'clock.
            context.rotate(by: .pi / 6)
            context.setFillColor(ink)
            context.addLines(between: [
                CGPoint(x: 4.2, y: 0), CGPoint(x: -2.9, y: 3),
                CGPoint(x: -1.3, y: 0), CGPoint(x: -2.9, y: -3)
            ])
            context.closePath()
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Reprise"
        return image
    }
}
