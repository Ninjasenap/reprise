import CoreGraphics
import Foundation

/// A one-row, full-height column layout read from live window frames.
public struct ColumnObservation: Equatable, Sendable {
    /// Column identifiers, ordered left to right.
    public let roles: [UUID]
    /// Whole percentages matching `roles`, always summing to 100.
    public let widths: [Int]

    /// Returns nil unless `frames` tile `area` as 2 to 6 contiguous columns.
    public init?(frames: [UUID: CGRect], in area: CGRect) {
        guard ZoneTemplate.columnRange.contains(frames.count),
              Self.isUsable(area),
              frames.values.allSatisfy(Self.isUsable)
        else { return nil }

        let tolerance = min(1, area.width / 100, area.height / 100)
        func isClose(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool { abs(lhs - rhs) <= tolerance }
        let columns = frames.sorted { $0.value.origin.x < $1.value.origin.x }
        let minimum = area.width * CGFloat(ZoneTemplate.minimumWidth) / 100
        var previousRight = area.minX
        var previousEdge = 0
        var measured: [Int] = []

        for (index, column) in columns.enumerated() {
            let frame = column.value
            guard frame.width + tolerance >= minimum,
                  isClose(frame.minX, previousRight),
                  isClose(frame.minY, area.minY),
                  isClose(frame.maxY, area.maxY)
            else { return nil }

            // Cumulative cuts preserve exact thirds and a total of 100.
            let percent = (frame.maxX - area.minX) / area.width * 100
            guard let edge = Int(exactly: index == columns.count - 1 ? 100 : percent.rounded()),
                  (1...100).contains(edge) else { return nil }
            guard edge - previousEdge >= ZoneTemplate.minimumWidth else { return nil }
            measured.append(edge - previousEdge)
            previousEdge = edge
            previousRight = frame.maxX
        }
        guard isClose(previousRight, area.maxX) else { return nil }

        roles = columns.map(\.key)
        widths = measured
    }

    /// CGRect accessors normalise negative sizes. Reject coordinates too large
    /// to distinguish a one-point gap before sorting or converting percentages.
    private static func isUsable(_ rect: CGRect) -> Bool {
        rect.size.width >= 1 && rect.size.height >= 1 &&
            [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy { $0.isFinite && $0.ulp <= 1 }
    }
}
