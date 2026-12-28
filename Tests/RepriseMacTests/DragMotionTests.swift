import CoreGraphics
import Foundation
import Testing
@testable import RepriseMac

struct DragMotionTests {
    private let start = CGRect(x: 100, y: 100, width: 400, height: 300)
    private let anchor = CGPoint(x: 200, y: 390)

    /// Replays pointer movement and frames at 60 Hz.
    private func run(anchor: CGPoint? = nil, ticks: Int = 30, pointer: (Double) -> CGVector,
                     frame: (Double) -> CGRect) -> DragMotion {
        let anchor = anchor ?? self.anchor
        var motion = DragMotion(anchor: anchor, start: start, time: 0)
        for tick in 1...ticks {
            let time = Double(tick) / 60, move = pointer(time)
            motion.point(CGPoint(x: anchor.x + move.dx, y: anchor.y + move.dy), at: time)
            motion.frame(frame(time), at: time)
        }
        return motion
    }

    private func right(_ time: Double) -> CGVector { CGVector(dx: 400 * time, dy: 0) }

    @Test func aStillWindowNeverMoves() {
        #expect(!run(pointer: right, frame: { _ in start }).proven)
        // One or two points of jitter are not a drag either.
        #expect(!run(pointer: right, frame: { start.offsetBy(dx: Int($0 * 60) % 2 == 0 ? 2 : 0, dy: 0) }).proven)
    }

    @Test func aStillPointerNeverMovesAWindow() {
        #expect(!run(pointer: { _ in .zero }, frame: { start.offsetBy(dx: 400 * $0, dy: 0) }).proven)
    }

    @Test func movementAgainstOrAcrossThePointerIsRejected() {
        #expect(!run(pointer: right, frame: { start.offsetBy(dx: -400 * $0, dy: 0) }).proven)
        #expect(!run(pointer: right, frame: { start.offsetBy(dx: 0, dy: 400 * $0) }).proven)
        #expect(!run(pointer: right, frame: { start.offsetBy(dx: 1200 * $0, dy: 0) }).proven)
    }

    @Test(arguments: [200.0, 1000, 4000]) func aWindowMovingAtItsOwnPaceIsRejected(speed: Double) {
        for factor in [-1.0, 4] {
            #expect(!run(pointer: { CGVector(dx: speed * $0, dy: 0) },
                         frame: { start.offsetBy(dx: factor * speed * $0, dy: 0) }).proven, "factor \(factor)")
        }
    }

    @Test func everyResizeIsRejected() {
        // Left, right, bottom and top edge, and a corner. The origin follows the pointer in some of them.
        let resizes: [(Double) -> CGRect] = [
            { CGRect(x: 100 + 400 * $0, y: 100, width: 400 - 400 * $0, height: 300) },
            { CGRect(x: 100, y: 100, width: 400 + 400 * $0, height: 300) },
            { CGRect(x: 100, y: 100 - 400 * $0, width: 400, height: 300 + 400 * $0) },
            { CGRect(x: 100, y: 100, width: 400, height: 300 + 400 * $0) },
            { CGRect(x: 100 + 400 * $0, y: 100 + 400 * $0, width: 400 - 400 * $0, height: 300 - 400 * $0) }
        ]
        for frame in resizes {
            #expect(!run(ticks: 20, pointer: right, frame: frame).proven)
            #expect(!run(ticks: 20, pointer: { CGVector(dx: 400 * $0, dy: 400 * $0) }, frame: frame).proven)
            #expect(!run(ticks: 20, pointer: { CGVector(dx: 0, dy: -400 * $0) }, frame: frame).proven)
        }
        // Terminal windows change size in steps, with equal sizes between them.
        #expect(!run(ticks: 20, pointer: right, frame: {
            let step = (400 * $0 / 28).rounded(.down) * 28
            return CGRect(x: 100 + step, y: 100, width: 400 - step, height: 300)
        }).proven)
    }

    @Test func aPressOutsideTheFrameIsAGrip() {
        let grip = CGPoint(x: 505, y: 250)
        #expect(!run(anchor: grip, pointer: right, frame: { start.offsetBy(dx: 400 * $0, dy: 0) }).proven)
    }

    @Test func proofNeedsTenPoints() {
        func moved(_ distance: CGFloat) -> Bool {
            run(pointer: { _ in CGVector(dx: distance, dy: 0) }, frame: { _ in start.offsetBy(dx: distance, dy: 0) }).proven
        }
        #expect(!moved(9.5))
        #expect(moved(10))
    }

    @Test func proofLastsForThePress() {
        var motion = run(pointer: right, frame: { start.offsetBy(dx: 400 * $0, dy: 0) })
        #expect(motion.proven)
        for tick in 31...90 { motion.frame(start.offsetBy(dx: 200, dy: 0), at: Double(tick) / 60) }
        #expect(motion.proven)
        #expect(motion.start == start)
    }

    @Test func releaseMustStillMatchTheDrag() {
        let motion = run(pointer: right, frame: { start.offsetBy(dx: 400 * $0, dy: 0) })
        let end = start.offsetBy(dx: 200, dy: 0)
        #expect(motion.settled(end, at: 0.52))
        #expect(!motion.settled(end.offsetBy(dx: 120, dy: 0), at: 0.52))
        #expect(!motion.settled(end.offsetBy(dx: 0, dy: 40), at: 0.52))
        #expect(!motion.settled(CGRect(origin: end.origin, size: CGSize(width: 500, height: 300)), at: 0.52))
        #expect(!motion.settled(.null, at: 0.52))
        let still = run(pointer: right, frame: { _ in start })
        #expect(!still.settled(start, at: 0.52))
    }

    @Test func invalidOrOlderSamplesAreIgnored() {
        var motion = DragMotion(anchor: anchor, start: start, time: 1)
        motion.point(CGPoint(x: 260, y: 390), at: 0.5)
        motion.point(CGPoint(x: CGFloat.nan, y: 390), at: 1.1)
        motion.point(CGPoint(x: 260, y: 390), at: .nan)
        for frame in [CGRect.null, .infinite, start.offsetBy(dx: .nan, dy: 0)] { motion.frame(frame, at: 1.1) }
        motion.frame(start.offsetBy(dx: 60, dy: 0), at: 0.9)
        #expect(!motion.proven)
        #expect(motion.frames == [start])
    }

    @Test func queuedEventsAreSortedByTheirOwnTime() {
        var motion = DragMotion(anchor: anchor, start: start, time: 0)
        motion.point(CGPoint(x: 240, y: 390), at: 0.064)
        motion.point(CGPoint(x: 220, y: 390), at: 0.032)
        motion.frame(start.offsetBy(dx: 20, dy: 0), at: 0.050)
        #expect(motion.proven)
    }
}

struct DragSurfaceTests {
    private let front = DragSurface(number: 1, pid: 10, frame: CGRect(x: 100, y: 100, width: 400, height: 300))
    private let behind = DragSurface(number: 2, pid: 20, frame: CGRect(x: 300, y: 50, width: 600, height: 500))

    private func row(layer: Int = 0, alpha: Double = 1, onscreen: Bool = true, width: CGFloat = 400) -> [String: Any] {
        [kCGWindowNumber as String: CGWindowID(7), kCGWindowOwnerPID as String: pid_t(10),
         kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha, kCGWindowIsOnscreen as String: onscreen,
         kCGWindowBounds as String: CGRect(x: 100, y: 40, width: width, height: 300).dictionaryRepresentation]
    }

    @Test func onlyVisibleOrdinaryWindowsQualify() {
        #expect(DragSurface(row(), primaryTop: 1000)
            == DragSurface(number: 7, pid: 10, frame: CGRect(x: 100, y: 660, width: 400, height: 300)))
        #expect(DragSurface(row(layer: 3), primaryTop: 1000) == nil)
        #expect(DragSurface(row(layer: -1), primaryTop: 1000) == nil)
        #expect(DragSurface(row(alpha: 0), primaryTop: 1000) == nil)
        #expect(DragSurface(row(onscreen: false), primaryTop: 1000) == nil)
        #expect(DragSurface(row(width: 0), primaryTop: 1000) == nil)
        #expect(DragSurface([:], primaryTop: 1000) == nil)
    }

    @Test func thePressSelectsTheTopmostWindowEvenInABackgroundApp() {
        let both = [front, behind]
        #expect(DragSurface.pressed(at: CGPoint(x: 350, y: 200), in: both, own: 1) == front)
        #expect(DragSurface.pressed(at: CGPoint(x: 700, y: 200), in: both, own: 1) == behind)
        #expect(DragSurface.pressed(at: CGPoint(x: 10, y: 10), in: both, own: 1) == nil)
        // Never look through one of our own windows.
        #expect(DragSurface.pressed(at: CGPoint(x: 350, y: 200), in: both, own: 10) == nil)
    }

    @Test func aGripReachesOutsideTheFrontWindow() {
        let point = CGPoint(x: 505, y: 200)
        #expect(DragSurface.pressed(at: point, in: [front, behind], own: 1) == behind)
        #expect(DragSurface.gripped(at: point, in: [front, behind], own: 1) == front)
    }

    @Test func oneFrameMustFitOneWindow() {
        let moved = front.frame.offsetBy(dx: 40, dy: 0)
        let samples = [front.frame, moved]
        #expect(front.matches(front.frame.offsetBy(dx: 20, dy: 1), between: samples, among: [front, behind]))
        #expect(!front.matches(front.frame.offsetBy(dx: 43, dy: 0), between: samples, among: [front]))
        #expect(!front.matches(front.frame.offsetBy(dx: 20, dy: 5), between: samples, among: [front]))
        #expect(!front.matches(front.frame.insetBy(dx: 3, dy: 0), between: samples, among: [front]))
        #expect(!front.matches(.null, between: samples, among: [front]))
        #expect(!front.matches(front.frame, between: [], among: [front]))
    }

    @Test func aSiblingAtTheSamePlaceIsAmbiguous() {
        let sibling = DragSurface(number: 3, pid: 10, frame: front.frame.offsetBy(dx: 1, dy: 0))
        #expect(!front.matches(front.frame, between: [front.frame], among: [front, sibling]))
        let elsewhere = DragSurface(number: 3, pid: 10, frame: front.frame.offsetBy(dx: 24, dy: -24))
        #expect(front.matches(front.frame, between: [front.frame], among: [front, elsewhere]))
        let otherApp = DragSurface(number: 3, pid: 11, frame: front.frame)
        #expect(front.matches(front.frame, between: [front.frame], among: [front, otherApp]))
    }
}
