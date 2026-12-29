import CoreGraphics
import Foundation
import Testing
@testable import RepriseCore

struct AppRowTests {
    @Test func everyAppIsShownAndIconsShrinkBeforeAThirdRow() throws {
        for count in 1...150 {
            let row = try #require(AppRow(count: count, available: 1400))
            #expect(row.rows <= 2 || row.icon == 24)
            #expect(row.columns * row.rows >= count && row.size.width <= 1400)
            let frames = (0..<count).map(row.frame)
            let box = CGRect(origin: .zero, size: row.size)
            #expect(frames.allSatisfy { box.contains($0) && $0.maxY <= row.size.height - AppRow.caption })
            for index in 0..<count {
                #expect(row.hit(CGPoint(x: frames[index].midX, y: frames[index].midY)) == index)
            }
            #expect(row.hit(CGPoint(x: row.size.width / 2, y: row.size.height - 4)) == nil)
        }
        let shapes = try [11, 14, 15, 22, 23, 34, 36].map { count in
            let row = try #require(AppRow(count: count, available: 1400))
            return [row.rows, Int(row.icon)]
        }
        #expect(shapes == [[1, 44], [1, 32], [2, 44], [2, 44], [2, 36], [2, 24], [2, 24]])
        // Low screens get one row first, and none only when every app cannot be shown.
        let low = try #require(AppRow(count: 30, available: 1256, height: 88))
        #expect(low.rows == 1 && low.size.height <= 88 && AppRow(count: 60, available: 1256, height: 88) == nil)
        #expect(AppRow(count: 0, available: 1400) == nil && AppRow(count: 3, available: 100) == nil)
        // An incomplete last row is centred.
        let odd = try #require(AppRow(count: 17, available: 1400))
        #expect(odd.columns == 9 && odd.frame(of: 9).minX - odd.frame(of: 0).minX == 28)
        // The smallest icons first get wider rows.
        let wide = try #require(AppRow(count: 60, available: 1400)), narrow = try #require(AppRow(count: 60, available: 700))
        #expect(wide.rows == 2 && wide.size.width == 1100 && narrow.rows == 4)
    }

    /// 13 inches with the menu bar and the Dock, and larger. The pointer is anywhere.
    @Test func theRowIsAboveEveryFanAndOnTheScreen() throws {
        let screens = [CGRect(x: 0, y: 70, width: 1440, height: 800), CGRect(x: 0, y: 70, width: 1280, height: 706),
                       CGRect(x: -2560, y: 0, width: 2560, height: 1415)]
        for screen in screens {
            for apps in [1, 12, 30] {
                for windows in [[1, 1, 1, 1], [6, 6, 6, 6, 6, 6], Array(repeating: 40, count: 8), Array(repeating: 3, count: 12)] {
                    let room = RingGeometry.rowRoom(in: screen, windows: windows)
                    let row = try #require(AppRow(count: apps, available: room.width, height: room.height))
                    for x in [screen.minX, screen.midX, screen.maxX] {
                        for y in [screen.minY, screen.midY, screen.maxY] {
                            let place = try #require(RingGeometry.placement(
                                near: CGPoint(x: x, y: y), in: screen, diameter: RingGeometry.preferred,
                                windows: windows, row: row.size))
                            let frame = try #require(place.row)
                            #expect(screen.contains(frame) && screen.contains(place.ring) && place.panel.contains(frame))
                            let fans = RingGeometry.panel(around: place.ring, windows: windows, row: nil)
                            #expect(screen.contains(fans.insetBy(dx: 8, dy: 8)) && !fans.insetBy(dx: 8, dy: 8).intersects(frame))
                            #expect(place.ring.width >= RingGeometry.smallest)
                        }
                    }
                }
            }
        }
    }

    @Test func aScreenWithoutRoomShowsNoRow() throws {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 640), size = CGSize(width: 400, height: 100)
        let with = try #require(RingGeometry.placement(near: .zero, in: screen, diameter: 440, windows: [3, 3], row: size))
        let without = try #require(RingGeometry.placement(near: .zero, in: screen, diameter: 440, windows: [3, 3]))
        #expect(with.row == nil && with.ring == without.ring && with.panel == without.panel)
    }
}

struct DialDragTests {
    private let ids = (0..<4).map { _ in UUID() }
    /// Four sectors: up, right, down and left.
    private func dial(_ windows: [Int] = [2, 2, 0, 1]) -> Krans {
        Krans(ids: ids, active: ids[0], diameter: 400, opening: CGPoint(x: 200, y: 200), windows: windows)
    }
    private let centre = CGPoint(x: 200, y: 200), up = CGPoint(x: 200, y: 60), right = CGPoint(x: 340, y: 200)
    private let down = CGPoint(x: 200, y: 340), upFan = CGPoint(x: 200, y: -60), rightFan = CGPoint(x: 460, y: 200)
    private let outside = CGPoint(x: 200, y: 700)

    @Test func anAppIsLinkedToTheWorkspaceUnderIt() {
        var state = dial()
        let steps = [outside, up, centre, right, rightFan, outside, down].map { state.drag($0, .app) }
        #expect(steps == [.nothing, .link(0), .nothing, .link(1), .link(1), .nothing, .link(2)])
        #expect(state.candidate == 2 && state.open == 2 && !state.finished)
    }

    @Test func aWindowLeavesOnlyOutsideRingAndFans() {
        var state = dial()
        state.point(up, at: .zero)
        let own = [upFan, up, centre].map { state.drag($0, .window(of: 0)) }
        #expect(own == [.nothing, .nothing, .nothing])
        let out = state.drag(outside, .window(of: 0))
        #expect(out == .unlink(0) && state.open == 0 && state.candidate == nil)
        // Over another workspace it is linked there as well.
        let other = [right, rightFan, outside].map { state.drag($0, .window(of: 0)) }
        #expect(other == [.link(1), .link(1), .unlink(0)])
        let back = state.drag(upFan, .window(of: 0))
        #expect(back == .nothing && state.open == 0)
        _ = state.drag(right, .window(of: 0))
        let direct = state.drag(upFan, .window(of: 0))
        #expect(direct == .nothing && state.open == 0)
    }

    @Test func theHighlightStaysAfterADropUntilThePointerMoves() {
        var state = dial()
        _ = state.drag(down, .app)
        state.endDrag()
        state.update(windows: [2, 2, 1, 1])
        state.point(CGPoint(x: 202, y: 341), at: .zero)
        #expect(state.candidate == 2 && state.open == 2 && state.fan(of: 2).count == 1)
        state.point(right, at: .seconds(1))
        #expect(state.candidate == 1)
        // Close to the border of two workspaces.
        _ = state.drag(CGPoint(x: 102, y: 300), .app)
        state.endDrag()
        state.point(CGPoint(x: 99, y: 300), at: .seconds(2))
        #expect(state.candidate == 2)
    }

    @Test func aHighlightedAppThatIsUnlinkedIsNoLongerHighlighted() {
        var state = dial()
        state.step(backwards: false)
        state.enterFan()
        _ = state.stepWindow(backwards: false)
        #expect(state.window == 1)
        state.update(windows: [1, 2, 0, 1])
        #expect(state.window == nil && state.candidate == 0)
        let choice = state.confirm()
        #expect(choice == .init(id: ids[0]))
        let late = state.drag(up, .app)
        #expect(late == .nothing)
    }

    @Test func everyWorkspaceOnThePageCanBeReached() {
        let many = (0..<12).map { _ in UUID() }
        var state = Krans(ids: many, active: many[7], diameter: 400, opening: centre, windows: Array(repeating: 1, count: 12))
        let first = state.drag(up, .app)
        state.nextPage()
        let second = state.drag(up, .app)
        #expect(first == .link(6) && second == .link(0))
        // A window's own fan is on the other page, so leaving still means leaving.
        let out = state.drag(outside, .window(of: 7))
        #expect(out == .unlink(7))
    }
}
