import CoreGraphics
import Foundation

public struct RingGeometry: Sendable {
    private let count: Int
    private let diameter: CGFloat

    public init(count: Int, diameter: CGFloat) {
        self.count = count
        self.diameter = diameter
    }

    /// Local coordinates start at the top left. Sector zero is centred at noon.
    /// Both radial edges are included. Angular ties favour the clockwise sector.
    public func sector(at point: CGPoint) -> Int? {
        guard (1...8).contains(count), diameter.isFinite, diameter > 0 else { return nil }
        let dx = point.x - diameter / 2
        let dy = point.y - diameter / 2
        let radius = hypot(dx, dy)
        guard radius >= 0.214 * diameter, radius <= 0.49 * diameter else { return nil }

        let turns = atan2(dx, -dy) / (2 * CGFloat.pi)
        let index = Int(floor(turns * CGFloat(count) + 0.5))
        return (index + count) % count
    }

    /// Use the screen's global visible frame. Place the ring independently of
    /// the optional preview. Use the resulting ring width for local hit testing.
    public static func placement(
        near point: CGPoint, in screen: CGRect, diameter: CGFloat, previewWidth: CGFloat
    ) -> (ring: CGRect, preview: CGRect?) {
        let margin: CGFloat = 12
        let gap: CGFloat = 12
        let previewHeight: CGFloat = 236
        guard screen.size.width > 2 * margin, screen.size.height > 2 * margin,
              diameter.isFinite, diameter > 0 else {
            return (CGRect(x: screen.midX, y: screen.midY, width: 0, height: 0), nil)
        }
        let bounds = screen.insetBy(dx: margin, dy: margin)
        let size = min(diameter, bounds.width, bounds.height)
        let ring = CGRect(
            x: min(max(point.x - size / 2, bounds.minX), bounds.maxX - size),
            y: min(max(point.y - size / 2, bounds.minY), bounds.maxY - size),
            width: size, height: size
        )
        guard previewWidth > 0, previewWidth <= bounds.width,
              previewHeight <= bounds.height else { return (ring, nil) }

        let y = min(max(ring.midY - previewHeight / 2, bounds.minY), bounds.maxY - previewHeight)
        for x in [ring.maxX + gap, ring.minX - gap - previewWidth] {
            let rect = CGRect(x: x, y: y, width: previewWidth, height: previewHeight)
            if bounds.contains(rect) { return (ring, rect) }
        }
        return (ring, nil)
    }
}
