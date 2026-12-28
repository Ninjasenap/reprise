import CoreGraphics
import Foundation

/// A session-only checkpoint. Roles remain on the same display at the same local offset.
package struct SessionArrangement: Equatable, Sendable {
    private struct Placement: Equatable, Sendable {
        let displayID: UUID
        let localFrame: CGRect
    }

    package let project: UUID
    private let placements: [UUID: Placement]
    private let usedDisplays: [UUID: CGSize]

    package var count: Int { placements.count }
    package var displayCount: Int { usedDisplays.count }

    package init?(project: UUID, windows: [UUID: CGRect], displays: [UUID: CGRect]) {
        guard !windows.isEmpty, Self.validLayout(displays) else { return nil }

        var placements: [UUID: Placement] = [:]
        var usedDisplays: [UUID: CGSize] = [:]
        for (roleID, frame) in windows {
            // Disjoint displays and positive window area guarantee a unique host.
            guard Self.valid(frame), let (id, host) = displays.first(where: { $0.value.contains(frame) })
            else { return nil }
            let local = frame.offsetBy(dx: -host.origin.x, dy: -host.origin.y)
            guard Self.valid(local), local.offsetBy(dx: host.origin.x, dy: host.origin.y) == frame
            else { return nil }
            placements[roleID] = Placement(displayID: id, localFrame: local)
            usedDisplays[id] = host.size
        }
        self.project = project
        self.placements = placements
        self.usedDisplays = usedDisplays
    }

    /// Returns every target or none. Unused displays may change independently.
    package func targets(for project: UUID, displays: [UUID: CGRect]) -> [UUID: CGRect]? {
        guard project == self.project, Self.validLayout(displays) else { return nil }

        var result: [UUID: CGRect] = [:]
        for (roleID, placement) in placements {
            guard let host = displays[placement.displayID], host.size == usedDisplays[placement.displayID]
            else { return nil }
            let target = placement.localFrame.offsetBy(dx: host.origin.x, dy: host.origin.y)
            guard Self.valid(target), host.contains(target),
                  target.offsetBy(dx: -host.origin.x, dy: -host.origin.y) == placement.localFrame
            else { return nil }
            result[roleID] = target
        }
        return result
    }

    private static func validLayout(_ displays: [UUID: CGRect]) -> Bool {
        var checked: [CGRect] = []
        for display in displays.values {
            guard valid(display), !checked.contains(where: { $0.intersects(display) }) else { return false }
            checked.append(display)
        }
        return !checked.isEmpty
    }

    /// CGRect accessors normalise negative sizes. Reject raw invalid dimensions,
    /// collapsed extents and coordinates too coarse to resolve a single point.
    private static func valid(_ frame: CGRect) -> Bool {
        func validAxis(_ origin: CGFloat, _ length: CGFloat) -> Bool {
            let end = origin + length
            return length > 0 && length.isNormal && origin.isFinite && end.isFinite
                && origin.ulp <= 1 && end.ulp <= 1 && end - origin == length
        }
        return validAxis(frame.origin.x, frame.size.width) && validAxis(frame.origin.y, frame.size.height)
    }
}
