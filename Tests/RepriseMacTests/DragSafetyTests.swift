import AppKit
@testable import RepriseMac
import Testing

struct DragSafetyTests {
    private let frame = CGRect(x: -520, y: 120, width: 400, height: 300)
    private let anchor = CGPoint(x: -420, y: 402)

    @Test func monitorIsMouseOnly() {
        let expected: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        #expect(DragSafety.events == expected)
    }

    @Test func shiftMustMatchExactly() {
        #expect(DragSafety.shiftOnly(.shift))
        #expect(!DragSafety.shiftOnly([]))
        #expect(!DragSafety.shiftOnly([.shift, .command]))
        #expect(!DragSafety.shiftOnly([.shift, .command, .option, .control]))
    }

    @Test func escapeOrAnotherPressCancelsEvenAfterSlowWindowChecks() {
        #expect(DragSafety.canFinish(escape: false, leftDown: false))
        #expect(!DragSafety.canFinish(escape: true, leftDown: false))
        #expect(!DragSafety.canFinish(escape: false, leftDown: true))
    }

    @Test func translationAcrossDisplaysAllowsSmallRoundingDifferences() {
        let moved = frame.offsetBy(dx: 720, dy: -180)
        #expect(DragSafety.translated(from: frame, to: moved, anchor: anchor, point: CGPoint(x: 301, y: 220)))
        #expect(!DragSafety.translated(from: frame, to: moved, anchor: anchor, point: CGPoint(x: 300, y: 217)))
    }

    @Test func stationaryWindowResizeAndJitterCannotSnap() {
        let point = CGPoint(x: -394, y: 402)
        #expect(!DragSafety.translated(from: frame, to: frame, anchor: anchor, point: point))
        var resized = frame.offsetBy(dx: 26, dy: 0)
        resized.size.width += 10
        #expect(!DragSafety.translated(from: frame, to: resized, anchor: anchor, point: point))
        let nudged = frame.offsetBy(dx: 5, dy: 0)
        #expect(!DragSafety.translated(from: frame, to: nudged, anchor: anchor, point: CGPoint(x: -418, y: 402)))
        #expect(DragSafety.translated(from: frame, to: nudged, anchor: anchor, point: CGPoint(x: -415, y: 402)))
    }

    @Test func pointerMustStayOnTheWindowAtBothEndpoints() {
        let moved = frame.offsetBy(dx: 26, dy: 0)
        let outside = CGPoint(x: -521, y: 402)
        #expect(!DragSafety.translated(from: frame, to: moved, anchor: outside, point: CGPoint(x: -493, y: 402)))
        let inside = CGPoint(x: -519, y: 402)
        #expect(!DragSafety.translated(from: frame, to: moved, anchor: inside, point: CGPoint(x: -495, y: 402)))
    }
}
