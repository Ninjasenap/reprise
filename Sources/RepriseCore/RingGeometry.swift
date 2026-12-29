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
        guard radius >= 0.214 * diameter, radius <= Self.outerRadius(diameter) else { return nil }

        let turns = atan2(dx, -dy) / (2 * CGFloat.pi)
        let index = Int(floor(turns * CGFloat(count) + 0.5))
        return (index + count) % count
    }

    public static func outerRadius(_ diameter: CGFloat) -> CGFloat { 0.49 * diameter }

    public static let smallest: CGFloat = 300
    static let margin: CGFloat = 12
    /// Around everything that is drawn, for shadows and outlines.
    static let padding: CGFloat = 8

    /// Places the ring near the pointer, with room for the fan of every workspace, so that it never has to move
    /// while it is open. The ring shrinks before a fan is allowed outside the screen. The screen's visible frame and
    /// both results have y up. Nil if the screen has no room for a ring.
    public static func placement(near point: CGPoint, in screen: CGRect, diameter: CGFloat,
                                 windows: [Int]) -> (panel: CGRect, ring: CGRect)? {
        guard screen.width > 2 * margin, screen.height > 2 * margin, diameter.isFinite else { return nil }
        let bounds = screen.insetBy(dx: margin, dy: margin)
        let largest = min(diameter, bounds.width, bounds.height)
        guard largest >= smallest else { return nil }
        var size = largest, box = extent(of: windows, diameter: largest)
        while size > smallest, box.width > bounds.width || box.height > bounds.height {
            size = max(smallest, size - 4)
            box = extent(of: windows, diameter: size)
        }
        func origin(_ wanted: CGFloat, _ low: CGFloat, _ high: CGFloat, before: CGFloat, after: CGFloat) -> CGFloat {
            // Without room for everything, the ring itself still has to be on the screen.
            let fits = high - low >= before + size + after
            let first = fits ? low + before : low, last = fits ? high - size - after : high - size
            return min(max(wanted, first), last)
        }
        // The extent has y down.
        let ring = CGRect(
            x: origin(point.x - size / 2, bounds.minX, bounds.maxX, before: -box.minX, after: box.maxX - size),
            y: origin(point.y - size / 2, bounds.minY, bounds.maxY, before: box.maxY - size, after: -box.minY),
            width: size, height: size)
        let panel = CGRect(x: ring.minX + box.minX, y: ring.maxY - box.maxY, width: box.width, height: box.height)
        return (panel.insetBy(dx: -padding, dy: -padding), ring)
    }

    /// The ring and all fans, local to the ring.
    static func extent(of windows: [Int], diameter: CGFloat) -> CGRect {
        let size = Krans.pageSize(for: windows.count)
        var box = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        for (index, count) in windows.enumerated() where count > 0 {
            let page = index / size
            box = box.union(DialFan(count: count, diameter: diameter, sector: index % size,
                                    sectors: min(size, windows.count - page * size)).bounds)
        }
        return box
    }
}
