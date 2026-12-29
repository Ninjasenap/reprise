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

    /// The widest that a text around `middle` can be inside a sector. `middle` and `height` are local to the ring's
    /// centre with y down.
    public func room(in sector: Int, around middle: CGPoint, height: CGFloat) -> CGFloat {
        let spread = 2 * CGFloat.pi / CGFloat(max(1, count)), centre = CGFloat(sector) * spread - .pi / 2
        func isInside(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let radius = hypot(x, y)
            guard radius >= 0.217 * diameter + Self.inset, radius <= 0.486 * diameter - Self.inset else { return false }
            let angle = abs(remainder(atan2(y, x) - centre, 2 * .pi))
            // The distance to a straight side.
            return count == 1 || angle < spread / 2 && (angle + .pi / 2 < spread / 2
                || radius * sin(spread / 2 - angle) >= Self.inset)
        }
        var half: CGFloat = 0
        while half < diameter / 2, (-2...2).allSatisfy({ step in
            let y = middle.y + CGFloat(step) * height / 4
            return isInside(middle.x - half - 1, y) && isInside(middle.x + half + 1, y)
        }) { half += 1 }
        return 2 * half
    }

    /// Between a sector's outline and its text.
    private static let inset: CGFloat = 4
    /// The ring's diameter where there is room.
    public static let preferred: CGFloat = 440
    public static let smallest: CGFloat = 300
    static let margin: CGFloat = 12
    /// Around everything that is drawn, for shadows and outlines.
    static let padding: CGFloat = 8

    /// Between the highest fan and the row of apps. A pointer that strays out of the fan does not reach the row.
    static let rowGap: CGFloat = 16

    /// How large the row of apps can be before the ring would have to be smaller than the smallest.
    public static func rowRoom(in screen: CGRect, windows: [Int]) -> CGSize {
        let bounds = screen.insetBy(dx: margin, dy: margin)
        return CGSize(width: bounds.width,
                      height: bounds.height - extent(of: windows, diameter: smallest).height - rowGap)
    }

    /// Places the ring near the pointer, with room for the fan of every workspace, so that it never has to move
    /// while it is open. The ring shrinks before a fan is allowed outside the screen. The screen's visible frame and
    /// all results have y up. Nil if the screen has no room for a ring.
    ///
    /// `row` is the size of the row of apps, which lies above every fan. It is left out before the ring would have to
    /// become smaller than the smallest.
    public static func placement(near point: CGPoint, in screen: CGRect, diameter: CGFloat, windows: [Int],
                                 row: CGSize? = nil) -> (panel: CGRect, ring: CGRect, row: CGRect?)? {
        guard screen.width > 2 * margin, screen.height > 2 * margin, diameter.isFinite else { return nil }
        let bounds = screen.insetBy(dx: margin, dy: margin)
        let above = row.map { $0.height + rowGap } ?? 0
        let largest = min(diameter, bounds.width, bounds.height)
        guard largest >= smallest else { return nil }
        var size = largest, box = extent(of: windows, diameter: largest)
        while size > smallest, box.width > bounds.width || box.height + above > bounds.height {
            size = max(smallest, size - 4)
            box = extent(of: windows, diameter: size)
        }
        if row != nil, box.height + above > bounds.height {
            return placement(near: point, in: screen, diameter: diameter, windows: windows)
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
            y: origin(point.y - size / 2, bounds.minY, bounds.maxY, before: box.maxY - size, after: above - box.minY),
            width: size, height: size)
        let place = row.map { row in
            CGRect(x: min(max(ring.midX - row.width / 2, bounds.minX), bounds.maxX - row.width),
                   y: ring.maxY - box.minY + rowGap, width: row.width, height: row.height)
        }
        return (panel(around: ring, windows: windows, row: place), ring, place)
    }

    /// Covers the ring, every fan and the row, with room for shadows. All frames have y up.
    public static func panel(around ring: CGRect, windows: [Int], row: CGRect?) -> CGRect {
        let box = extent(of: windows, diameter: ring.width)
        let fans = CGRect(x: ring.minX + box.minX, y: ring.maxY - box.maxY, width: box.width, height: box.height)
        return fans.union(row ?? fans).insetBy(dx: -padding, dy: -padding)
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
