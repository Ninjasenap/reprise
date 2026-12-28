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
        #expect(DragSafety.matches(.shift))
        #expect(!DragSafety.matches([]))
        #expect(!DragSafety.matches([.shift, .command]))
        #expect(!DragSafety.matches([.shift, .command, .option, .control]))
    }

    @Test func escapeOrAHeldButtonCancels() {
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

extension DragSafetyTests {
    private var adjustmentStart: CGRect { CGRect(x: 100, y: 100, width: 400, height: 300) }

    private func isAdjustment(to end: CGRect, anchor: CGPoint, point: CGPoint) -> Bool {
        DragSafety.manuallyAdjusted(from: adjustmentStart, to: end, anchor: anchor, point: point)
    }

    @Test func adjustmentAcceptsTranslation() {
        #expect(isAdjustment(to: adjustmentStart.offsetBy(dx: 40, dy: -20),
                             anchor: CGPoint(x: 300, y: 390), point: CGPoint(x: 340, y: 370)))
    }

    @Test func adjustmentAcceptsEveryEdge() {
        let cases: [(end: CGRect, anchor: CGPoint, point: CGPoint)] = [
            // Left, right, bottom, top. Drift along the edge is allowed.
            (CGRect(x: 60, y: 100, width: 440, height: 300), CGPoint(x: 100, y: 250), CGPoint(x: 60, y: 258)),
            (CGRect(x: 100, y: 100, width: 440, height: 300), CGPoint(x: 500, y: 250), CGPoint(x: 540, y: 242)),
            (CGRect(x: 100, y: 70, width: 400, height: 330), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 70)),
            (CGRect(x: 100, y: 100, width: 400, height: 330), CGPoint(x: 300, y: 400), CGPoint(x: 300, y: 430))
        ]
        for item in cases {
            #expect(isAdjustment(to: item.end, anchor: item.anchor, point: item.point))
        }
    }

    @Test func adjustmentAcceptsEveryCornerJustOutsideFrame() {
        let cases: [(end: CGRect, anchor: CGPoint, point: CGPoint)] = [
            // Bottom-left, bottom-right, top-left, top-right.
            (CGRect(x: 70, y: 80, width: 430, height: 320), CGPoint(x: 97, y: 97), CGPoint(x: 67, y: 77)),
            (CGRect(x: 100, y: 80, width: 430, height: 320), CGPoint(x: 503, y: 97), CGPoint(x: 533, y: 77)),
            (CGRect(x: 70, y: 100, width: 430, height: 320), CGPoint(x: 97, y: 403), CGPoint(x: 67, y: 423)),
            (CGRect(x: 100, y: 100, width: 430, height: 320), CGPoint(x: 503, y: 403), CGPoint(x: 533, y: 423))
        ]
        for item in cases {
            #expect(isAdjustment(to: item.end, anchor: item.anchor, point: item.point))
        }
    }

    @Test func adjustmentAcceptsShrinking() {
        #expect(isAdjustment(to: CGRect(x: 100, y: 100, width: 350, height: 300),
                             anchor: CGPoint(x: 498, y: 250), point: CGPoint(x: 448, y: 250)))
    }

    @Test func adjustmentRejectsClickAndContentDrag() {
        let anchor = CGPoint(x: 300, y: 250)
        #expect(!isAdjustment(to: adjustmentStart, anchor: anchor, point: anchor))
        #expect(!isAdjustment(to: adjustmentStart, anchor: anchor, point: CGPoint(x: 380, y: 280)))
        // Dragging along an edge without changing the frame.
        #expect(!isAdjustment(to: adjustmentStart, anchor: CGPoint(x: 498, y: 250),
                              point: CGPoint(x: 498, y: 330)))
    }

    @Test func adjustmentRejectsJitter() {
        #expect(!isAdjustment(to: adjustmentStart.offsetBy(dx: 2, dy: 2),
                              anchor: CGPoint(x: 300, y: 390), point: CGPoint(x: 302, y: 392)))
        #expect(!isAdjustment(to: CGRect(x: 100, y: 100, width: 403, height: 300),
                              anchor: CGPoint(x: 500, y: 250), point: CGPoint(x: 503, y: 250)))
    }

    @Test func adjustmentRejectsUnrelatedFrameChanges() {
        let wider = CGRect(x: 100, y: 100, width: 440, height: 300)
        // Anchor far from the moved edge.
        #expect(!isAdjustment(to: wider, anchor: CGPoint(x: 300, y: 250), point: CGPoint(x: 340, y: 250)))
        // Opposite edge moved.
        #expect(!isAdjustment(to: wider, anchor: CGPoint(x: 100, y: 250), point: CGPoint(x: 140, y: 250)))
        // Pointer distance or direction does not match.
        #expect(!isAdjustment(to: wider, anchor: CGPoint(x: 500, y: 250), point: CGPoint(x: 580, y: 250)))
        #expect(!isAdjustment(to: wider, anchor: CGPoint(x: 500, y: 250), point: CGPoint(x: 460, y: 250)))
        // Both horizontal edges moved.
        #expect(!isAdjustment(to: CGRect(x: 60, y: 100, width: 480, height: 300),
                              anchor: CGPoint(x: 500, y: 250), point: CGPoint(x: 540, y: 250)))
        // The window moved without the pointer following.
        #expect(!isAdjustment(to: adjustmentStart.offsetBy(dx: 40, dy: 0),
                              anchor: CGPoint(x: 300, y: 250), point: CGPoint(x: 300, y: 280)))
    }

    @Test func resizeNeverCountsAsSnapTranslation() {
        let end = CGRect(x: 100, y: 100, width: 440, height: 300)
        let anchor = CGPoint(x: 498, y: 250), point = CGPoint(x: 538, y: 250)
        #expect(DragSafety.resized(from: adjustmentStart, to: end, anchor: anchor, point: point))
        #expect(!DragSafety.translated(from: adjustmentStart, to: end, anchor: anchor, point: point))
    }

    @Test func outerGripAnchorCannotSnap() {
        let anchor = CGPoint(x: 505, y: 250), point = CGPoint(x: 545, y: 250)
        #expect(DragSafety.nearFrame(adjustmentStart, point: anchor))
        #expect(!DragSafety.translated(from: adjustmentStart, to: adjustmentStart.offsetBy(dx: 40, dy: 0),
                                       anchor: anchor, point: point))
    }

    @Test func gestureCandidatesStayNearFrame() {
        #expect(DragSafety.nearFrame(adjustmentStart, point: CGPoint(x: 300, y: 250)))
        #expect(DragSafety.nearFrame(adjustmentStart, point: CGPoint(x: 95, y: 95)))
        #expect(!DragSafety.nearFrame(adjustmentStart, point: CGPoint(x: 80, y: 250)))
        #expect(!DragSafety.nearFrame(adjustmentStart, point: CGPoint(x: 300, y: 420)))
    }

    @Test func shiftAndEscapeExcludeAdjustment() {
        #expect(DragSafety.excludesAdjustment(.shift, escape: false))
        #expect(DragSafety.excludesAdjustment([.shift, .command], escape: false))
        #expect(DragSafety.excludesAdjustment([], escape: true))
        #expect(!DragSafety.excludesAdjustment([], escape: false))
        #expect(!DragSafety.excludesAdjustment([.command, .capsLock], escape: false))
    }

    @Test func resizeRequiresAValidEndFrameAndPointerNearTheResult() {
        let start = adjustmentStart
        let anchor = CGPoint(x: start.maxX, y: start.midY)
        let wider = CGRect(x: 100, y: 100, width: 440, height: 300)
        #expect(!isAdjustment(to: wider, anchor: anchor, point: CGPoint(x: wider.maxX, y: 1300)))
        let invalid = CGRect(x: 540, y: 100, width: -440, height: 300)
        #expect(!isAdjustment(to: invalid, anchor: anchor, point: CGPoint(x: 540, y: start.midY)))
    }

    @Test func aFailedLatchOrReleasedShiftCanNeverBecomeAManualObservation() {
        #expect(DragSafety.completion(flags: [], latched: false, excluded: false) == .adjustment)
        #expect(DragSafety.completion(flags: [], latched: false, excluded: true) == .ignore)
        #expect(DragSafety.completion(flags: [], latched: true, excluded: true) == .snap)
        #expect(DragSafety.completion(flags: .shift, latched: false, excluded: true) == .snap)
        #expect(DragSafety.completion(flags: [.shift, .command], latched: false, excluded: false) == .ignore)
    }
}

struct DragSafetyMotionTests {
    @Test func modifiers() {
        #expect(DragSafety.matches([.shift, .capsLock, .numericPad]))
        #expect(!DragSafety.matches(.capsLock))
        for extra: NSEvent.ModifierFlags in [.command, .option, .control, .function] {
            #expect(!DragSafety.matches([.shift, extra]))
        }
    }

    @Test func settleIsBounded() {
        let last = DragSafety.settleAttempts
        #expect(DragSafety.settle(attempt: 1, moved: false, live: true) == .wait)
        #expect(DragSafety.settle(attempt: last, moved: true, live: true) == .drop)
        #expect(DragSafety.settle(attempt: last, moved: false, live: true) == .abort)
        #expect(DragSafety.settle(attempt: 1, moved: true, live: false) == .abort)
    }
}
