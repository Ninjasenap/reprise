import Foundation
import Testing
@testable import RepriseCore

struct KransTests {
    private let ids = (0..<12).map { _ in UUID() }
    private let centre = CGPoint(x: 200, y: 200)
    private let top = CGPoint(x: 200, y: 58)

    private func ring(_ count: Int = 4, active: Int = 0, windows: Int = 5, opening: CGPoint? = nil,
                      choosesWindows: Bool = true) -> Krans {
        Krans(ids: Array(ids.prefix(count)), active: ids[active], diameter: 400, opening: opening ?? centre,
              windows: Array(repeating: windows, count: count), choosesWindows: choosesWindows)
    }

    /// Degrees clockwise from the top.
    private func at(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
        let angle = (degrees - 90) * .pi / 180
        return CGPoint(x: 200 + radius * cos(angle), y: 200 + radius * sin(angle))
    }

    private func icon(_ index: Int, of sector: Int, in ring: Krans) throws -> CGPoint {
        try #require(ring.fan(of: sector).position(of: index))
    }

    @Test func theFanOpensTogetherWithTheHighlight() throws {
        var state = ring()
        #expect(state.open == nil)
        state.point(top, at: .zero)
        #expect(state.candidate == 0 && state.open == 0 && state.window == nil)
        state.point(try icon(3, of: 0, in: state), at: .zero)
        #expect(state.candidate == 0 && state.window == 3)
        let chosen = state.confirm()
        #expect(chosen == .init(id: ids[0], window: 3))
        let again = state.confirm()
        #expect(again == nil)
    }

    @Test func noSelectionOnClampedOpenOrNeutralRelease() {
        var state = ring(opening: top)
        state.point(top, at: .zero)
        let untouched = state.confirm()
        #expect(untouched == nil)
        // The dial was moved inwards and the pointer rests where the fan would be.
        state = ring(opening: at(240, 0))
        state.point(at(243, 0), at: .zero)
        #expect(state.candidate == nil && state.open == nil)
        let neutral = state.confirm()
        #expect(neutral == nil)
        state = ring()
        state.point(top, at: .zero)
        state.point(centre, at: .zero)
        #expect(state.open == nil)
        let hub = state.confirm()
        #expect(hub == nil)
    }

    @Test func theFanStaysWithItsSectorOutsideTheRing() throws {
        // Eight sectors of 45 degrees. The fan of six icons is about 120 degrees wide.
        var state = ring(8, windows: 6)
        state.point(top, at: .zero)
        for index in 0..<6 {
            state.point(try icon(index, of: 0, in: state), at: .zero)
            #expect(state.candidate == 0 && state.window == index)
        }
        // Back in the ring the sector under the pointer counts.
        state.point(at(140, 45), at: .zero)
        #expect(state.candidate == 1 && state.open == 1 && state.window == nil)
    }

    @Test func theGapAtTheRingIsTheWorkspaceItself() {
        var state = ring()
        state.point(top, at: .zero)
        state.point(at(200, 0), at: .zero)
        #expect(state.candidate == 0 && state.window == nil)
        let workspace = state.confirm()
        #expect(workspace == .init(id: ids[0]))
    }

    @Test func strayingOutsideChoosesNothingButKeepsTheFanOpen() throws {
        var state = ring()
        state.point(top, at: .zero)
        state.point(at(240, 100), at: .zero)
        #expect(state.candidate == nil && state.window == nil && state.open == 0)
        state.point(try icon(1, of: 0, in: state), at: .zero)
        #expect(state.window == 1)
        state.point(at(400, 0), at: .zero)
        #expect(state.open == 0)
        let outside = state.confirm()
        #expect(outside == nil)
    }

    /// Every straight path from the middle of a sector to every icon, at two speeds.
    @Test(arguments: [2, 4, 6, 8]) func aStraightPathToAnIconNeverChangesWorkspace(sectors: Int) throws {
        for windows in [1, 3, 6, 9, 20] {
            for speed in [6.0, 25] {
                for sector in 0..<sectors {
                    for index in 0..<windows {
                        var state = ring(sectors, windows: windows)
                        let start = at(140, CGFloat(sector) * 360 / CGFloat(sectors))
                        let end = try icon(index, of: sector, in: state)
                        state.point(start, at: .zero)
                        let steps = max(1, Int(hypot(end.x - start.x, end.y - start.y) / speed))
                        for step in 1...steps {
                            let share = CGFloat(step) / CGFloat(steps), time = Duration.milliseconds(16 * step)
                            let p = CGPoint(x: start.x + (end.x - start.x) * share,
                                            y: start.y + (end.y - start.y) * share)
                            state.point(p, at: time)
                            _ = state.settle(at: time)
                            #expect(state.open == sector, "\(windows) windows, icon \(index), step \(step)")
                        }
                        let chosen = state.confirm()
                        #expect(chosen == .init(id: ids[sector], window: index))
                    }
                }
            }
        }
    }

    @Test func followingTheRingChangesWorkspaceAtOnce() {
        var state = ring(8, windows: 6)
        for degrees in stride(from: 0, through: 180, by: 5) {
            state.point(at(140, CGFloat(degrees)), at: .milliseconds(degrees))
            #expect(state.candidate == Int((Double(degrees) / 45 + 0.5).rounded(.down)))
        }
        // Inwards across another sector.
        state = ring(8, windows: 6)
        state.point(at(180, 20), at: .zero)
        state.point(at(140, 30), at: .zero)
        #expect(state.candidate == 1)
        // Outwards, but beside a narrow fan.
        state = ring(8, windows: 1)
        state.point(at(140, 0), at: .zero)
        state.point(at(185, 40), at: .zero)
        #expect(state.candidate == 1)
    }

    @Test func aPointerThatStopsOnTheWayChoosesTheSectorUnderIt() {
        var state = ring(8, windows: 6)
        state.point(at(140, 0), at: .zero)
        state.point(at(160, 26), at: .milliseconds(16))
        #expect(state.candidate == 0)
        let early = state.settle(at: .milliseconds(60))
        #expect(!early)
        let settled = state.settle(at: .milliseconds(100))
        #expect(settled)
        #expect(state.candidate == 1 && state.open == 1)
        let later = state.settle(at: .seconds(1))
        #expect(!later)
    }

    @Test func aSlowCrossingEnds() {
        var state = ring(8, windows: 6)
        state.point(at(140, 0), at: .zero)
        for step in 0..<30 {
            state.point(at(155 + CGFloat(step), 24 + CGFloat(step) * 0.3), at: .milliseconds(50 * step))
        }
        #expect(state.candidate == 1)
    }

    @Test func informationOnlyKeepsTheWorkspace() throws {
        var state = ring(choosesWindows: false)
        state.point(top, at: .zero)
        state.point(try icon(2, of: 0, in: state), at: .zero)
        #expect(state.open == 0 && state.candidate == 0 && state.window == nil)
        state.enterFan()
        #expect(state.window == nil)
        let refused = state.click(0, window: 1)
        #expect(refused == nil && !state.finished)
        let workspace = state.confirm()
        #expect(workspace == .init(id: ids[0]))
    }

    @Test func emptyWorkspacesHaveNoFan() {
        var state = ring(windows: 0)
        state.point(top, at: .zero)
        state.point(at(240, 0), at: .zero)
        #expect(state.candidate == nil)
        state.step(backwards: false)
        state.enterFan()
        #expect(state.candidate == 0 && state.window == nil)
        let refused = state.click(0, window: 0)
        #expect(refused == nil)
    }

    @Test(arguments: 1...12) func keyboardAndOverflow(count: Int) {
        var state = ring(count)
        for i in 0..<count {
            state.step(backwards: false)
            #expect(state.indices.contains(i))
            #expect(state.candidate == i && state.open == i)
            #expect(!state.fan(of: i).isEmpty)
        }
        state.step(backwards: false)
        #expect(state.candidate == 0)
        state.step(backwards: true)
        let last = state.confirm()
        #expect(last?.id == ids[count - 1])
    }

    @Test func arrowsMoveWithinTheFanAndBack() {
        var state = ring(12, active: 7, windows: 3)
        let moved = state.stepWindow(backwards: false)
        #expect(!moved)
        // Nothing is highlighted, so the active workspace opens.
        state.enterFan()
        #expect(state.candidate == 7 && state.page == 1 && state.window == 1)
        for expected in [2, 0, 1] {
            let moved = state.stepWindow(backwards: false)
            #expect(moved)
            #expect(state.window == expected && state.candidate == 7)
        }
        let back = state.stepWindow(backwards: true)
        #expect(back)
        let further = state.stepWindow(backwards: true)
        #expect(further)
        #expect(state.window == 2)
        state.enterFan()
        #expect(state.window == 2)
        state.leaveFan()
        #expect(state.window == nil && state.candidate == 7 && state.open == 7)
        state.enterFan()
        state.step(backwards: false)
        #expect(state.candidate == 8 && state.window == nil)
    }

    @Test func keyboardIgnoresJitterUntilDeliberatePointerMovement() {
        var state = ring(12, opening: top)
        state.point(CGPoint(x: top.x + 1, y: top.y), at: .zero)
        #expect(state.candidate == nil)
        state.step(backwards: false)
        state.step(backwards: false)
        state.enterFan()
        state.point(CGPoint(x: top.x - 1, y: top.y), at: .zero)
        #expect(state.candidate == 1 && state.window != nil)
        state.point(CGPoint(x: top.x + 15, y: top.y), at: .zero)
        #expect(state.candidate == 0 && state.window == nil)
    }

    @Test func overflowAndCancel() {
        var state = ring(12, active: 7)
        #expect(state.page == 1)
        state.step(backwards: false)
        state.nextPage()
        #expect(state.candidate == nil && state.open == nil)
        #expect(state.fan(of: 8).isEmpty)
        let sector = state.click(8)
        let app = state.click(8, window: 0)
        #expect(sector == nil && app == nil)
        let missing = state.click(0, window: 5)
        #expect(missing == nil)
        state.cancel()
        let late = state.click(0)
        #expect(late == nil && state.open == nil)
    }
}
