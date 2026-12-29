import CoreGraphics
import Foundation

/// How the fan looks for a number of windows. Tune the dial here and nowhere else. The tests read this table.
public struct DialFanLevel: Equatable, Sendable {
    /// The most windows shown this way.
    public let maximum: Int
    public let icon: CGFloat
    /// Distance between icons in a row, and the least it can shrink to. Also the width of a target.
    let spacing: CGFloat
    let least: CGFloat
    /// Depth of a row, measured outwards.
    let depth: CGFloat
    /// The widest that the fan can be, in degrees.
    let arc: CGFloat
    let rows: Int
    /// Size of the app name below the icon, or nil without a name.
    public let name: CGSize?
    /// Distance between the icon and its name.
    public static let nameGap: CGFloat = 3

    public static let all = [
        Self(maximum: 6, icon: 56, spacing: 84, least: 84, depth: 92, arc: 120, rows: 1,
             name: CGSize(width: 72, height: 14)),
        Self(maximum: 14, icon: 44, spacing: 54, least: 48, depth: 56, arc: 100, rows: .max, name: nil),
        Self(maximum: .max, icon: 32, spacing: 40, least: 37, depth: 42, arc: 100, rows: .max, name: nil)
    ]

    public static func level(for count: Int) -> Self { all.first { count <= $0.maximum } ?? all[all.count - 1] }
}

/// The apps of one workspace, spread outside its sector. Coordinates are local to the ring with y down.
public struct DialFan: Sendable {
    public enum Hit: Equatable, Sendable {
        case icon(Int)
        /// Between the ring and the first row. Counts as the workspace itself.
        case edge
    }

    public struct Row: Equatable, Sendable {
        public let first: Int
        public let count: Int
        public let inner: CGFloat
        public let outer: CGFloat
        /// Where the icons are. Not always in the middle, since the first row's targets start at the ring.
        public let radius: CGFloat
        /// Angle between two icons.
        public let step: CGFloat
        public var half: CGFloat { step * CGFloat(count) / 2 }
    }

    /// Distance from the ring to the first row.
    static let gap: CGFloat = 8
    /// How far outside the fan the pointer may stray before the choice is dropped.
    public static let tolerance: CGFloat = 14

    public let level: DialFanLevel
    public let rows: [Row]
    public let count: Int
    /// Straight out from the sector, in radians. Zero is to the right.
    public let direction: CGFloat
    private let centre: CGPoint
    private let ring: CGFloat

    /// `sector` and `sectors` describe the page that is shown.
    public init(count: Int, diameter: CGFloat, sector: Int, sectors: Int) {
        level = .level(for: count)
        self.count = max(0, count)
        centre = CGPoint(x: diameter / 2, y: diameter / 2)
        ring = RingGeometry.outerRadius(diameter)
        direction = CGFloat(sector) * 2 * .pi / CGFloat(max(1, sectors)) - .pi / 2
        let arc = level.arc * .pi / 180
        var rows: [Row] = [], placed = 0, inner = ring + Self.gap
        while placed < count {
            let left = count - placed
            let row: Row
            if level.rows == 1 {
                row = Self.single(left, level: level, inner: inner, arc: arc, direction: direction)
            } else {
                let radius = inner + level.depth / 2
                let fits = min(left, max(1, Int(arc * radius / level.least)))
                row = Row(first: placed, count: fits, inner: inner, outer: inner + level.depth, radius: radius,
                          step: min(level.spacing / radius, arc / CGFloat(fits)))
            }
            rows.append(row)
            placed += row.count
            inner = row.outer
        }
        self.rows = rows
    }

    /// One row for all icons. It moves outwards rather than crowding them, and spreads them until no name touches a
    /// neighbour, which depends on where the fan points.
    private static func single(_ count: Int, level: DialFanLevel, inner: CGFloat, arc: CGFloat,
                               direction: CGFloat) -> Row {
        var spacing = level.spacing
        while true {
            let radius = max(inner + level.depth / 2, CGFloat(count) * spacing / arc)
            let row = Row(first: 0, count: count, inner: inner, outer: radius + level.depth / 2, radius: radius,
                          step: spacing / radius)
            if spacing >= 1.25 * level.spacing || isClear(row, level: level, direction: direction) { return row }
            spacing += 2
        }
    }

    private static func isClear(_ row: Row, level: DialFanLevel, direction: CGFloat) -> Bool {
        guard let name = level.name else { return true }
        let middles = (0..<row.count).map { slot -> CGPoint in
            let angle = direction - row.half + (CGFloat(slot) + 0.5) * row.step
            return CGPoint(x: row.radius * cos(angle), y: row.radius * sin(angle))
        }
        return zip(middles, middles.dropFirst()).allSatisfy { a, b in
            let dx = abs(a.x - b.x), dy = abs(a.y - b.y)
            let icons = dx >= level.icon || dy >= level.icon
            let names = dx >= name.width || dy >= name.height
            // The upper name against the lower icon.
            let mixed = dx >= (level.icon + name.width) / 2 || dy >= level.icon + DialFanLevel.nameGap + name.height
            return icons && names && mixed
        }
    }

    public var isEmpty: Bool { rows.isEmpty }
    /// Half the widest row, in radians.
    public var half: CGFloat { rows.map(\.half).max() ?? 0 }
    var inner: CGFloat { rows.first?.inner ?? ring }
    var outer: CGFloat { rows.last?.outer ?? ring }

    /// Items read from left to right, and downwards where the fan points sideways.
    private var reversed: Bool { sin(direction) > 0.001 || (abs(sin(direction)) <= 0.001 && cos(direction) < 0) }

    private func item(_ slot: Int, in row: Row) -> Int { row.first + (reversed ? row.count - 1 - slot : slot) }

    public func row(of index: Int) -> Row? { rows.first { ($0.first..<$0.first + $0.count).contains(index) } }

    /// The angles that belong to an icon, clockwise.
    public func angles(of index: Int) -> ClosedRange<CGFloat>? {
        guard let row = row(of: index) else { return nil }
        let slot = item(index - row.first, in: row) - row.first
        let start = direction - row.half + CGFloat(slot) * row.step
        return start...(start + row.step)
    }

    public func position(of index: Int) -> CGPoint? {
        guard let row = row(of: index), let angles = angles(of: index) else { return nil }
        let angle = (angles.lowerBound + angles.upperBound) / 2
        return CGPoint(x: centre.x + row.radius * cos(angle), y: centre.y + row.radius * sin(angle))
    }

    /// The icon straight out from the sector.
    public var nearest: Int? { rows.first.map { item(($0.count - 1) / 2, in: $0) } }

    private func polar(_ point: CGPoint) -> (radius: CGFloat, angle: CGFloat) {
        let dx = point.x - centre.x, dy = point.y - centre.y
        return (hypot(dx, dy), remainder(atan2(dy, dx) - direction, 2 * .pi))
    }

    /// The nearest icon in the row that the pointer is in. Nil well outside the fan.
    public func hit(_ point: CGPoint) -> Hit? {
        let (radius, angle) = polar(point)
        guard !rows.isEmpty, radius > ring, radius <= outer + Self.tolerance,
              abs(angle) <= half + Self.tolerance / radius else { return nil }
        guard radius >= inner else { return .edge }
        let row = rows.first { radius < $0.outer } ?? rows[rows.count - 1]
        let slot = Int(((angle + row.half) / row.step).rounded(.down))
        return .icon(item(min(max(slot, 0), row.count - 1), in: row))
    }

    /// True if a pointer inside the ring is on its way out to the fan, perhaps across a neighbouring sector.
    func isAhead(of point: CGPoint, from previous: CGPoint) -> Bool {
        let v = CGVector(dx: point.x - previous.x, dy: point.y - previous.y), length = hypot(v.dx, v.dy)
        let x = point.x - centre.x, y = point.y - centre.y, radius = hypot(x, y)
        guard !rows.isEmpty, length > 0, radius > 0, radius <= inner else { return false }
        let along = (x * v.dx + y * v.dy) / length
        // Following the ring is a choice of another sector.
        guard along / radius >= 0.35 else { return false }
        let distance = -along + sqrt(along * along + inner * inner - radius * radius)
        let end = CGPoint(x: point.x + v.dx / length * distance, y: point.y + v.dy / length * distance)
        return abs(polar(end).angle) <= half
    }

    /// Everything that is drawn, local to the ring.
    public var bounds: CGRect {
        guard !rows.isEmpty else { return CGRect(origin: centre, size: .zero) }
        var box = CGRect.null
        for row in rows {
            var angles = [direction - row.half, direction, direction + row.half]
            for quarter in -4...4 {
                let angle = CGFloat(quarter) * .pi / 2
                if abs(remainder(angle - direction, 2 * .pi)) <= row.half { angles.append(angle) }
            }
            for angle in angles {
                for radius in [row.inner, row.outer] {
                    box = box.union(CGRect(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle),
                                           width: 0, height: 0))
                }
            }
        }
        return box
    }
}
