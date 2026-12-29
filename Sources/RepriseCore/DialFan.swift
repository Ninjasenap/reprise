import CoreGraphics
import Foundation

/// How the fan looks for a number of windows. Tune the dial here and nowhere else. The tests read this table.
public struct DialFanLevel: Equatable, Sendable {
    /// The most windows shown this way.
    public let maximum: Int
    public let icon: CGFloat
    /// The wanted distance between icons in a row, and the least it can shrink to. Also the width of a target.
    let spacing: CGFloat
    let least: CGFloat
    let rows: Int
    /// Room for the app name below the icon, or nil without a name.
    public let name: CGSize?

    /// From the ring to the fan, and from the fan's inner edge to its outer. The same for every number of windows.
    static let gap: CGFloat = 8
    public static let depth: CGFloat = 134
    /// The widest that the fan can be, in radians.
    static let arc: CGFloat = 165 * .pi / 180
    /// Distance between the icon and its name.
    public static let nameGap: CGFloat = 2
    /// An app icon leaves this much of its square empty on every side.
    public static let iconMargin: CGFloat = 4

    public static let all = [
        Self(maximum: 6, icon: 60, spacing: 100, least: 100, rows: 1, name: CGSize(width: 92, height: 34)),
        Self(maximum: 14, icon: 52, spacing: 68, least: 50, rows: 2, name: nil),
        Self(maximum: .max, icon: 36, spacing: 48, least: 38, rows: 3, name: nil)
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
        /// Extra room at both ends.
        let margin: CGFloat
        var targets: CGFloat { step * CGFloat(count) / 2 }
        public var half: CGFloat { targets + margin }
    }

    /// How far outside the fan the pointer may stray before the choice is dropped.
    public static let tolerance: CGFloat = 14

    /// The size of an icon, and the room for a name below it or nil without names.
    public let icon: CGFloat
    public let name: CGSize?
    public let rows: [Row]
    public let count: Int
    /// Straight out from the sector, in radians. Zero is to the right.
    public let direction: CGFloat
    private let centre: CGPoint
    private let ring: CGFloat

    /// `sector` and `sectors` describe the page that is shown.
    public init(count: Int, diameter: CGFloat, sector: Int, sectors: Int) {
        self.count = max(0, count)
        centre = CGPoint(x: diameter / 2, y: diameter / 2)
        ring = RingGeometry.outerRadius(diameter)
        direction = CGFloat(sector) * 2 * .pi / CGFloat(max(1, sectors)) - .pi / 2
        var level = DialFanLevel.level(for: count)
        let inner = ring + DialFanLevel.gap
        if level.name != nil, count > 0 {
            if let row = Self.named(count, level: level, inner: inner, direction: direction) {
                (icon, name, rows) = (level.icon, level.name, [row])
                return
            }
            // A small ring has no room for names.
            level = DialFanLevel.all[1]
        }
        name = nil
        let result = Self.even(self.count, level: level, inner: inner)
        (icon, rows) = (result.icon, result.rows)
    }

    /// Rows that share the depth and are equally wide. More rows and smaller icons only when the arc is full.
    private static func even(_ count: Int, level: DialFanLevel, inner: CGFloat) -> (icon: CGFloat, rows: [Row]) {
        guard count > 0 else { return (level.icon, []) }
        var lines = min(level.rows, count)
        while true {
            let depth = DialFanLevel.depth / CGFloat(lines)
            let radii = (0..<lines).map { inner + (CGFloat($0) + 0.5) * depth }
            let least = min(level.least, depth)
            var counts = radii.map { Int(CGFloat(count) * $0 / radii.reduce(0, +)) }
            // The remaining icons go where they are least crowded.
            while counts.reduce(0, +) < count {
                let next = counts.indices.min {
                    CGFloat(counts[$0] + 1) / radii[$0] < CGFloat(counts[$1] + 1) / radii[$1]
                }
                counts[next ?? 0] += 1
            }
            let crowd = zip(counts, radii).map { CGFloat($0) / $1 }.max() ?? 0
            let margin = 4 / inner
            guard crowd * least + 2 * margin <= DialFanLevel.arc || depth < 12 else {
                lines += 1
                continue
            }
            let arc = min(crowd * level.spacing, DialFanLevel.arc - 2 * margin)
            var placed = 0
            let rows = zip(counts, radii).compactMap { number, radius -> Row? in
                guard number > 0 else { return nil }
                defer { placed += number }
                return Row(first: placed, count: number, inner: radius - depth / 2, outer: radius + depth / 2,
                           radius: radius, step: arc / CGFloat(number), margin: margin)
            }
            return (min(level.icon, depth - 6), rows)
        }
    }

    /// One row, spread until no name touches a neighbour, which depends on where the fan points.
    private static func named(_ count: Int, level: DialFanLevel, inner: CGFloat, direction: CGFloat) -> Row? {
        let radius = inner + DialFanLevel.depth / 2
        var spacing = level.spacing
        while true {
            // The outermost icon and name are as far from the end as from the outer edge.
            let margin = max(0, (DialFanLevel.depth - spacing) / 2) / radius
            let row = Row(first: 0, count: count, inner: inner, outer: inner + DialFanLevel.depth, radius: radius,
                          step: spacing / radius, margin: margin)
            guard 2 * row.half <= DialFanLevel.arc else { return nil }
            if isClear(row, level: level, direction: direction) { return row }
            spacing += 1
        }
    }

    private static func isClear(_ row: Row, level: DialFanLevel, direction: CGFloat) -> Bool {
        guard let name = level.name else { return true }
        let middles = (0..<row.count).map { slot -> CGPoint in
            let angle = direction - row.targets + (CGFloat(slot) + 0.5) * row.step
            return CGPoint(x: row.radius * cos(angle), y: row.radius * sin(angle))
        }
        let icon = level.icon
        return zip(middles, middles.dropFirst()).allSatisfy { a, b in
            let dx = abs(a.x - b.x), dy = abs(a.y - b.y)
            let icons = dx >= icon || dy >= icon
            let names = dx >= name.width || dy >= name.height
            // The upper name against the lower icon.
            let mixed = dx >= (icon + name.width) / 2 + 6
                || dy >= icon + DialFanLevel.nameGap + name.height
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
        let start = direction - row.targets + CGFloat(slot) * row.step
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
        let slot = Int(((angle + row.targets) / row.step).rounded(.down))
        return .icon(item(min(max(slot, 0), row.count - 1), in: row))
    }

    /// True if a pointer inside the ring is on its way out to the fan, perhaps across a neighbouring sector.
    func isAhead(of point: CGPoint, from previous: CGPoint) -> Bool {
        let v = CGVector(dx: point.x - previous.x, dy: point.y - previous.y), length = hypot(v.dx, v.dy)
        let x = point.x - centre.x, y = point.y - centre.y, radius = hypot(x, y)
        guard !rows.isEmpty, length > 0, radius > 0, radius <= inner else { return false }
        let along = (x * v.dx + y * v.dy) / length
        // Following the ring is a choice of another sector.
        guard along / radius >= 0.28 else { return false }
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
