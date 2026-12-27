import Foundation
import RepriseCore
import Testing

struct KransTests {
    private let ids = (0..<12).map { _ in UUID() }
    private let top = CGPoint(x: 200, y: 58)
    private let centre = CGPoint(x: 200, y: 200)

    @Test func pauseOnlyPreviewsAndMovingResetsDeadline() {
        var ring = Krans(ids: ids, active: ids[1], diameter: 400, opening: centre)
        ring.point(top, at: .zero)
        #expect(ring.candidate == 0)
        #expect(ring.preview(at: .milliseconds(419)) == nil)
        #expect(ring.preview(at: .milliseconds(420)) == 0)
        ring.point(CGPoint(x: 210, y: 62), at: .milliseconds(450))
        #expect(ring.preview(at: .milliseconds(869)) == nil)
        #expect(ring.preview(at: .milliseconds(870)) == 0)
        ring.point(CGPoint(x: 202, y: 335), at: .milliseconds(880))
        #expect(ring.preview(at: .milliseconds(900)) == nil)
        #expect(ring.confirm() == ids[3])
        #expect(ring.confirm() == nil)
        #expect(ring.preview(at: .seconds(2)) == nil)
    }

    @Test func noSelectionOnClampedOpenOrNeutralRelease() {
        var ring = Krans(ids: ids, active: ids[0], diameter: 400, opening: top)
        ring.point(top, at: .zero)
        #expect(ring.confirm() == nil)
        ring = Krans(ids: ids, active: ids[0], diameter: 400, opening: centre)
        ring.point(top, at: .zero)
        ring.point(centre, at: .seconds(1))
        #expect(ring.confirm() == nil)
    }

    @Test(arguments: 1...12) func keyboardAndOverflow(count: Int) {
        let list = Array(ids.prefix(count))
        var ring = Krans(ids: list, active: list[0], diameter: 400, opening: centre)
        for i in list.indices {
            ring.step(backwards: false, at: .zero)
            #expect(ring.indices.contains(i))
            #expect(ring.candidate == i)
        }
        ring.step(backwards: false, at: .zero)
        #expect(ring.candidate == 0)
        ring.step(backwards: true, at: .zero)
        #expect(ring.confirm() == list.last)
    }

    @Test func keyboardIgnoresJitterUntilDeliberatePointerMovement() {
        var ring = Krans(ids: ids, active: ids[0], diameter: 400, opening: top)
        ring.point(CGPoint(x: top.x + 1, y: top.y), at: .zero)
        #expect(ring.candidate == nil)
        ring.step(backwards: false, at: .zero)
        ring.step(backwards: false, at: .zero)
        ring.point(CGPoint(x: top.x - 1, y: top.y), at: .seconds(1))
        #expect(ring.candidate == 1)
        ring.point(CGPoint(x: top.x + 15, y: top.y), at: .seconds(2))
        #expect(ring.candidate == 0)
    }

    @Test func overflowAndCancel() {
        var ring = Krans(ids: ids, active: ids[7], diameter: 400, opening: centre)
        #expect(ring.page == 1)
        ring.step(backwards: false, at: .zero)
        ring.nextPage()
        #expect(ring.candidate == nil)
        #expect(ring.click(8) == nil)
        ring.cancel()
        #expect(ring.click(0) == nil)
    }
}
