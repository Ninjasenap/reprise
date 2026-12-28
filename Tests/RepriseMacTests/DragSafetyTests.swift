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

    @Test func escapeOrAnotherPressCancelsEvenAfterSlowWindowChecks() {
        #expect(DragSafety.canFinish(escape: false, leftDown: false, press: 7, current: 7))
        #expect(!DragSafety.canFinish(escape: true, leftDown: false, press: 7, current: 7))
        #expect(!DragSafety.canFinish(escape: false, leftDown: true, press: 7, current: 7))
        #expect(!DragSafety.canFinish(escape: false, leftDown: false, press: 7, current: 8))
        #expect(!DragSafety.canFinish(escape: false, leftDown: false, press: .max, current: 0))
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

private struct FakeWindow: Equatable { let pid: Int, id: Int }

private func input(_ now: TimeInterval, x: CGFloat = 50, down: Bool = true,
                   escape: Bool = false) -> FocusRecovery.Input {
    .init(now: now, pointer: CGPoint(x: x, y: 50), leftDown: down, escape: escape)
}

private struct FocusRecoveryTests {
    let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
    let old = FakeWindow(pid: 1, id: 1)

    @Test(arguments: [FakeWindow(pid: 1, id: 2), FakeWindow(pid: 2, id: 1)])
    func switchesOnceAndPreservesFirstFrame(clicked: FakeWindow) {
        var recovery = FocusRecovery(anchor: CGPoint(x: 50, y: 50), startedAt: 0)
        var reads = 0
        func acquire(_ found: FakeWindow, over current: FakeWindow?) -> CGRect? {
            recovery.acquire(found, replacing: current, same: ==,
                             frame: { _ in reads += 1; return frame }, live: { input(0.04) })
        }
        #expect(acquire(old, over: nil) == frame)
        #expect(acquire(old, over: old) == nil)
        #expect(reads == 1) // The same handle never refreshes its original frame.
        #expect(acquire(clicked, over: old) == frame)
        #expect(!recovery.open)
        #expect(acquire(old, over: clicked) == nil)
    }

    @Test func rejectsInputThatWentStaleDuringFrameRead() {
        for stale in [input(0.04, x: 55), input(0.2), input(0.04, down: false), input(0.04, escape: true)] {
            var recovery = FocusRecovery(anchor: CGPoint(x: 50, y: 50), startedAt: 0)
            let first = recovery.due(input(0.03))
            #expect(first)
            let acquired = recovery.acquire(old, replacing: nil, same: ==, frame: { _ in frame }, live: { stale })
            #expect(acquired == nil)
            let reopened = recovery.due(input(0.07))
            #expect(!reopened) // Returning to the anchor cannot reopen it.
        }
    }

    @Test func throttlesProbesAndStopsAtDeadline() {
        var recovery = FocusRecovery(anchor: CGPoint(x: 50, y: 50), startedAt: 0)
        let probes = (1...12).filter { recovery.due(input(Double($0) / 60)) }
        #expect(probes.first == 1)
        #expect(probes.count <= 3)
        #expect(!recovery.open)
    }

    @Test func ignoresAnUnrelatedFocusedWindowBeforeFindingTheClickedOne() {
        var recovery = FocusRecovery(anchor: CGPoint(x: 50, y: 50), startedAt: 0)
        let unrelated = frame.offsetBy(dx: 250, dy: 0)
        let rejected = recovery.acquire(old, replacing: nil, same: ==, frame: { _ in unrelated },
                                        live: { input(0.02) })
        #expect(rejected == nil)
        let found = recovery.acquire(FakeWindow(pid: 2, id: 2), replacing: nil, same: ==,
                                     frame: { _ in frame }, live: { input(0.06) })
        #expect(found == frame)
    }
}

struct DragSafetyMotionTests {
    let start = CGRect(x: 100, y: 100, width: 400, height: 300)
    let anchor = CGPoint(x: 200, y: 390)
    let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func modifiers() {
        #expect(DragSafety.matches([.shift, .capsLock, .numericPad]))
        #expect(!DragSafety.matches(.capsLock))
        for extra: NSEvent.ModifierFlags in [.command, .option, .control, .function] {
            #expect(!DragSafety.matches([.shift, extra]))
        }
    }

    @Test func clampedAtTop() {
        let end = CGRect(x: 160, y: 500, width: 400, height: 300)
        let point = CGPoint(x: 260, y: 795)
        func limited(_ end: CGRect, _ point: CGPoint, _ visible: CGRect) -> Bool {
            DragSafety.edgeLimited(from: start, to: end, anchor: anchor, point: point, visible: visible)
        }
        #expect(!DragSafety.translated(from: start, to: end, anchor: anchor, point: point))
        #expect(limited(end, point, visible))
        #expect(!limited(end, point, CGRect(x: 0, y: 0, width: 1000, height: 820)))
        #expect(!limited(end, CGPoint(x: 260, y: 805), visible))
        #expect(!limited(CGRect(x: 160, y: 499, width: 400, height: 301), point, visible))
    }

    @Test func boundedLag() {
        func lagging(_ dx: CGFloat, _ pointerX: CGFloat) -> Bool {
            DragSafety.lagging(from: start, to: start.offsetBy(dx: dx, dy: 0),
                               anchor: anchor, point: CGPoint(x: pointerX, y: 390))
        }
        #expect(lagging(20, 240))
        #expect(!lagging(0, 240))   // Text or file drag: the window is still.
        #expect(!lagging(-20, 240)) // Moves against the pointer.
        #expect(!lagging(20, 290))  // Too far behind.
        let pointer = CGPoint(x: 240, y: 370)
        #expect(DragSafety.lagging(from: start, to: start.offsetBy(dx: 20, dy: -10),
                                   anchor: anchor, point: pointer))
        #expect(!DragSafety.lagging(from: start, to: start.offsetBy(dx: 20, dy: 0),
                                    anchor: anchor, point: pointer))
        var resized = start.offsetBy(dx: 20, dy: -10)
        resized.size.height += 1
        #expect(!DragSafety.lagging(from: start, to: resized, anchor: anchor, point: pointer))
    }

    @Test func lagCanPreviewButOnlyASettledFrameCanDrop() {
        let pointer = CGPoint(x: 240, y: 390)
        func step(_ frame: CGRect, _ attempt: Int) -> DragSafety.SettleStep {
            let moved = DragSafety.translated(from: start, to: frame, anchor: anchor, point: pointer)
                || DragSafety.edgeLimited(from: start, to: frame, anchor: anchor, point: pointer, visible: visible)
            return DragSafety.settle(attempt: attempt, moved: moved, live: true)
        }
        #expect(step(start.offsetBy(dx: 20, dy: 0), 0) == .wait)
        #expect(step(start.offsetBy(dx: 40, dy: 0), 1) == .drop)
        #expect(step(start, DragSafety.settleAttempts) == .abort)
    }

    @Test func settleIsBounded() {
        let last = DragSafety.settleAttempts
        #expect(DragSafety.settle(attempt: 1, moved: false, live: true) == .wait)
        #expect(DragSafety.settle(attempt: last, moved: true, live: true) == .drop)
        #expect(DragSafety.settle(attempt: last, moved: false, live: true) == .abort)
        #expect(DragSafety.settle(attempt: 1, moved: true, live: false) == .abort)
    }
}

extension DragSafetyMotionTests {
    private static let topStart = CGRect(x: 100, y: 500, width: 400, height: 300)
    private static let topAnchor = CGPoint(x: 200, y: 780)
    private static let topPoint = CGPoint(x: 340, y: 795)

    private func topLagging(_ end: CGRect, point: CGPoint = DragSafetyMotionTests.topPoint, visible: CGRect? = nil) -> Bool {
        DragSafety.edgeLagging(from: Self.topStart, to: end, anchor: Self.topAnchor,
                               point: point, visible: visible ?? self.visible)
    }

    @Test func delayedFrameAtTopPreviewsButCannotDrop() {
        func strict(_ end: CGRect) -> Bool {
            DragSafety.translated(from: Self.topStart, to: end, anchor: Self.topAnchor, point: Self.topPoint)
                || DragSafety.edgeLimited(from: Self.topStart, to: end, anchor: Self.topAnchor,
                                          point: Self.topPoint, visible: visible)
        }
        let delayed = Self.topStart.offsetBy(dx: 120, dy: 0)
        let settled = Self.topStart.offsetBy(dx: 140, dy: 0)

        #expect(!DragSafety.lagging(from: Self.topStart, to: delayed,
                                    anchor: Self.topAnchor, point: Self.topPoint))
        #expect(topLagging(delayed))
        #expect(!strict(delayed))
        #expect(DragSafety.settle(attempt: 0, moved: strict(delayed), live: true) == .wait)
        #expect(strict(settled))
        #expect(DragSafety.settle(attempt: 1, moved: strict(settled), live: true) == .drop)
    }

    @Test func edgeLagRequiresBoundedMotionBehindPointer() {
        #expect(topLagging(Self.topStart.offsetBy(dx: 76, dy: 0)))   // Exactly maxLag behind.
        #expect(!topLagging(Self.topStart.offsetBy(dx: 75, dy: 0)))  // Too far behind.
        #expect(!topLagging(Self.topStart.offsetBy(dx: 150, dy: 0))) // Ahead of the pointer.
        #expect(!topLagging(Self.topStart.offsetBy(dx: -20, dy: 0))) // Against the pointer.

        let near = CGPoint(x: 230, y: 795)
        #expect(!topLagging(Self.topStart, point: near)) // A text or file drag leaves the window still.
        #expect(!topLagging(Self.topStart.offsetBy(dx: 4, dy: 0), point: near))
        #expect(topLagging(Self.topStart.offsetBy(dx: 5, dy: 0), point: near))
    }

    @Test func edgeLagRequiresOneOutwardEdge() {
        let end = Self.topStart.offsetBy(dx: 120, dy: 0)
        // The top edge is elsewhere.
        #expect(!topLagging(end, visible: CGRect(x: 0, y: 0, width: 1000, height: 820)))
        // The pointer moves inward, away from the top edge.
        #expect(!topLagging(end, point: CGPoint(x: 340, y: 765)))
        #expect(!topLagging(end, point: CGPoint(x: 340, y: 805))) // Outside the window.
        // The frame is stopped in the top right corner.
        #expect(!topLagging(end, visible: CGRect(x: 0, y: 0, width: 620, height: 800)))
    }

    @Test func edgeLagRejectsResize() {
        #expect(!topLagging(CGRect(x: 220, y: 500, width: 401, height: 300)))
        #expect(!topLagging(CGRect(x: 220, y: 501, width: 400, height: 299)))
    }

    @Test func edgeLagWorksAtSideEdge() {
        let sideStart = CGRect(x: 0, y: 300, width: 400, height: 300)
        #expect(DragSafety.edgeLagging(from: sideStart, to: sideStart.offsetBy(dx: 0, dy: -80),
                                       anchor: CGPoint(x: 50, y: 580), point: CGPoint(x: 20, y: 480),
                                       visible: visible))
    }
}
