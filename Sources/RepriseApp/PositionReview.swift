import Foundation
import RepriseCore

/// Rebuild from current state and compare with the reviewed snapshot before moving any window.
struct PositionReview: Equatable {
    let project: UUID
    let visit: UUID
    let revision: Int64
    let generation: UInt64
    let displays: [UUID: CGRect]
    let current: [UUID: CGRect]
    let targets: [UUID: CGRect]

    /// Role IDs whose frame differs from its target, ordered by UUID string.
    var changed: [UUID] {
        targets.keys
            .filter { current[$0] != targets[$0] }
            .sorted { $0.uuidString < $1.uuidString }
    }

    /// Fails unless both arrangements cover the same roles and are valid on the given displays.
    init?(
        project: UUID,
        visit: UUID,
        revision: Int64,
        generation: UInt64,
        displays: [UUID: CGRect],
        current: [UUID: CGRect],
        targets: [UUID: CGRect]
    ) {
        // Both the move and its undo need safe geometry.
        guard !current.isEmpty,
              current.keys == targets.keys,
              SessionArrangement(project: project, windows: current, displays: displays) != nil,
              SessionArrangement(project: project, windows: targets, displays: displays) != nil
        else { return nil }

        self.project = project
        self.visit = visit
        self.revision = revision
        self.generation = generation
        self.displays = displays
        self.current = current
        self.targets = targets
    }
}
