import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic geometry only: a 5120x1440 display split 26/37/37 below its menu bar, plus a laptop.
@MainActor
@Suite("Position plan")
struct PositionPlanTests {
    private let project = UUID(), visit = UUID()
    private let wide = UUID(), laptop = UUID()
    private let left = UUID(), middle = UUID(), right = UUID(), side = UUID()

    private var displays: [UUID: CGRect] {
        [wide: CGRect(x: 0, y: 0, width: 5120, height: 1415),
         laptop: CGRect(x: -1512, y: 0, width: 1512, height: 945)]
    }

    private var frames: [UUID: CGRect] {
        [left: CGRect(x: 0, y: 0, width: 1331, height: 1415),
         middle: CGRect(x: 1331, y: 0, width: 1895, height: 1415),
         right: CGRect(x: 3226, y: 0, width: 1894, height: 1415),
         side: CGRect(x: -1412, y: 100, width: 1200, height: 800)]
    }

    private func arrangement(of windows: [UUID: CGRect]? = nil) throws -> SessionArrangement {
        try #require(SessionArrangement(project: project, windows: windows ?? frames, displays: displays))
    }

    private func plan(saving: Bool = false, saved: SessionArrangement?, project other: UUID? = nil,
                      displays changedDisplays: [UUID: CGRect]? = nil,
                      frames changedFrames: [UUID: CGRect]? = nil) throws -> Desktop.PositionPlan {
        try Desktop.PositionPlan(saving: saving, saved: saved, project: other ?? project, visit: visit,
                                 revision: 7, generation: 3, displays: changedDisplays ?? displays,
                                 frames: changedFrames ?? frames)
    }

    @Test("Counts cover the whole layout and only the windows that differ")
    func counts() throws {
        let saved = try arrangement()
        let template = try ZoneTemplate(name: "Columns", widths: [26, 37, 37], rows: 1)
        let area = try #require(displays[wide])
        #expect(template.frames(in: area) == [left, middle, right].compactMap { frames[$0] })
        let unchanged = try plan(saved: saved)
        #expect(unchanged.count == 4)
        #expect(unchanged.displayCount == 2)
        #expect(unchanged.changedCount == 0)

        var moved = frames
        moved[side]?.origin.x -= 50
        moved[middle]?.size.width = 1800
        let changed = try plan(saved: saved, frames: moved)
        #expect(changed.count == 4)
        #expect(changed.displayCount == 2)
        #expect(changed.changedCount == 2)
    }

    @Test("Targets follow a display that moved without changing size")
    func movedDisplay() throws {
        var rearranged = displays, followed = frames
        rearranged[laptop]?.origin.x = 5120
        followed[side]?.origin.x += 6632
        let restored = try plan(saved: arrangement(), displays: rearranged, frames: followed)
        #expect(restored.changedCount == 0)
    }

    @Test("An absent display or a changed usable size rejects the whole restore")
    func changedDisplays() throws {
        let saved = try arrangement()
        var absent = displays, gathered = frames
        absent[laptop] = nil
        gathered[side] = CGRect(x: 100, y: 100, width: 1200, height: 800)
        #expect(throws: Desktop.Problem.positionScreen) {
            _ = try plan(saved: saved, displays: absent, frames: gathered)
        }

        // Every current frame still fits, so only the size difference can cause the rejection.
        var taller = displays
        taller[wide]?.size.height = 1440
        #expect(throws: Desktop.Problem.positionScreen) { _ = try plan(saved: saved, displays: taller) }
    }

    @Test("Missing, additional and replaced roles are rejected")
    func changedRoles() throws {
        let saved = try arrangement()
        var missing = frames, additional = frames
        let frame = missing.removeValue(forKey: side)
        additional[UUID()] = frame
        var replaced = missing
        replaced[UUID()] = frame
        for current in [missing, additional, replaced] {
            #expect(throws: Desktop.Problem.positionMembers) { _ = try plan(saved: saved, frames: current) }
        }
    }

    @Test("Positions from another workspace are rejected", arguments: [true, false])
    func wrongWorkspace(saving: Bool) throws {
        let saved = try arrangement()
        #expect(throws: Desktop.Problem.changed) { _ = try plan(saving: saving, saved: saved, project: UUID()) }
    }

    @Test("Replacing saved positions requires the same prior arrangement")
    func replacement() throws {
        var earlier = frames
        earlier[right]?.size.width = 1000
        let reviewed = try plan(saving: true, saved: arrangement(of: earlier))
        let same = try plan(saving: true, saved: arrangement(of: earlier))
        let different = try plan(saving: true, saved: arrangement())
        let forgotten = try plan(saving: true, saved: nil)
        #expect(reviewed.count == 4)
        #expect(reviewed.changedCount == 0)
        #expect(same == reviewed)
        #expect(different != reviewed)
        #expect(forgotten != reviewed)
    }
}
