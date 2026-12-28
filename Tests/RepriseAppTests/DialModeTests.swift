import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct DialModeTests {
    private let diameter: CGFloat = 392

    private func makeIDs(_ count: Int) -> [UUID] { (0..<count).map { _ in UUID() } }

    private func dial(_ ids: [UUID], active: Int) -> Krans {
        Krans(ids: ids, active: ids[active], diameter: diameter,
              opening: CGPoint(x: diameter / 2, y: diameter / 2))
    }

    /// Centre of a sector, with the first sector at the top.
    private func point(_ index: Int, of count: Int) -> CGPoint {
        let angle = Double(index) * 2 * Double.pi / Double(count) - Double.pi / 2
        return CGPoint(x: diameter * (0.5 + 0.35 * cos(angle)),
                       y: diameter * (0.5 + 0.35 * sin(angle)))
    }

    @Test func onlyMoveBlocksTheActiveItem() {
        let ids = makeIDs(3)
        #expect(DialMode.moveWindow.blockedIndex(in: ids, active: ids[1]) == 1)
        #expect(DialMode.switchProject.blockedIndex(in: ids, active: ids[1]) == nil)
        #expect(!DialMode.moveWindow.hasTarget(in: [ids[0]], active: ids[0]))
        #expect(DialMode.switchProject.hasTarget(in: [ids[0]], active: ids[0]))
    }

    @Test func labelsNameTheAction() {
        let move = DialMode.moveWindow
        #expect(move.hubLabel(isActive: false) == "FLYTTA TILL")
        #expect(move.hubLabel(isActive: true) == "FLYTTA FÖNSTER")
        #expect(move.sectorLabel(name: "Alfa", isActive: false) == "Flytta fönstret till Alfa")
        #expect(move.sectorValue(isActive: true, isHot: false, countLabel: "2 fönster")
            == "Aktivt projekt, kan inte väljas")
        #expect(move.announcement(name: "Alfa", isActive: false, countLabel: "2 fönster") == "Flytta fönstret till Alfa, 2 fönster")
        #expect(DialMode.switchProject.hubLabel(isActive: false) == "BYT TILL")
        #expect(DialMode.switchProject.announcement(name: "Alfa", isActive: false, countLabel: "2 fönster") == "Byt till Alfa, 2 fönster")
    }

    @Test(arguments: [(false, [0, 2, 3, 0]), (true, [3, 2, 0, 3])])
    func arrowsSkipBlocked(backwards: Bool, expected: [Int]) {
        var state = dial(makeIDs(4), active: 1)
        var visited: [Int?] = []
        for _ in expected {
            state.step(backwards: backwards, at: .zero, blocked: 1)
            visited.append(state.candidate)
        }
        #expect(visited == expected.map(Optional.some))
    }

    @Test func arrowsReachActiveWhenSwitching() {
        var state = dial(makeIDs(4), active: 0)
        state.step(backwards: false, at: .zero, blocked: nil)
        #expect(state.candidate == 0)
    }

    @Test func arrowsSkipBlockedAcrossPages() {
        let ids = makeIDs(12)
        var state = dial(ids, active: 6)
        #expect(state.page == 1)
        state.step(backwards: false, at: .zero, blocked: 6)
        #expect(state.candidate == 7)
        state.step(backwards: true, at: .zero, blocked: 6)
        #expect(state.candidate == 5)
        #expect(state.page == 0)
        state.nextPage()
        #expect(state.page == 1)
        #expect(state.candidate == nil)
        let chosen = state.click(8, blocked: 6)
        #expect(chosen == ids[8])
    }

    @Test func blockedClickKeepsDialOpen() {
        let ids = makeIDs(4)
        var state = dial(ids, active: 0)
        let ignored = state.click(0, blocked: 0)
        #expect(ignored == nil)
        #expect(!state.finished)
        let chosen = state.click(2, blocked: 0)
        #expect(chosen == ids[2])
        #expect(state.finished)
    }

    @Test func holdReleaseOnlySelectsAllowedItem() {
        let ids = makeIDs(4)
        var onActive = dial(ids, active: 0)
        onActive.point(point(0, of: 4), at: .zero)
        #expect(onActive.candidate == 0)
        let none = onActive.confirm(blocked: 0)
        #expect(none == nil)
        #expect(onActive.finished)

        var onTarget = dial(ids, active: 0)
        onTarget.point(point(1, of: 4), at: .zero)
        let chosen = onTarget.confirm(blocked: 0)
        #expect(chosen == ids[1])
    }

    @Test func escapeWhileHeldPreventsSelectionOnRelease() {
        var state = dial(makeIDs(4), active: 0)
        state.point(point(1, of: 4), at: .zero)
        state.cancel()
        let released = state.confirm(blocked: 0)
        #expect(released == nil)
        #expect(state.finished)
    }

    @Test(arguments: [DialMode.moveWindow, DialMode.switchProject])
    func cancellingWithAKeyboardSelectionNeverDispatches(_ mode: DialMode) {
        let ids = makeIDs(3)
        let blocked = mode.blockedIndex(in: ids, active: ids[0])
        var state = dial(ids, active: 0)
        state.step(backwards: false, at: .zero, blocked: blocked)
        state.cancel()
        let confirmed = state.confirm(blocked: blocked)
        let clicked = state.click(1, blocked: blocked)
        #expect(confirmed == nil)
        #expect(clicked == nil)
    }

    @Test func previewSkipsOnlyBlockedItem() {
        var state = dial(makeIDs(4), active: 0)
        state.point(point(0, of: 4), at: .zero)
        #expect(state.preview(at: .seconds(1), blocked: 0) == nil)
        #expect(state.preview(at: .seconds(1), blocked: nil) == 0)
        state.point(point(1, of: 4), at: .seconds(1))
        #expect(state.preview(at: .seconds(2), blocked: 0) == 1)
    }
}
