import AppKit
import RepriseCore
import Testing
@testable import RepriseMac

/// Exercise the same geometry with opposing orders of shortcut and mouse callbacks.
@MainActor
struct AnchorOrderAuditTests {
    @Test(arguments: [false, true])
    func shortcutAndFirstDragOrder(shortcutFirst: Bool) throws {
        let start = CGRect(x: 114, y: 100, width: 800, height: 600)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let press = CGPoint(x: 400, y: 670)
        let seed = CGPoint(x: 414, y: 670)
        let initial = CGPoint(x: 408, y: 670)
        let clock = ContinuousClock.now
        var button = try #require(DragPress(clickCount: 1, input: 5, number: 42, timestamp: 0,
                                            now: 0.001, anchor: press))
        var anchor = DragBaseline(press: press, start: start, before: initial, after: seed,
                                  held: true, elapsed: 0.04)
        var retry = DragBaseline.Retry(press: press, start: start, before: initial, after: seed,
                                       held: true, elapsed: 0.04)
        try #require(anchor == nil && retry != nil)
        var shortcut = DragShortcut()
        var trace: [DragActivation.Result] = []
        var focusCalls = 0

        func strict(_ frame: CGRect, _ point: CGPoint) -> Bool {
            DragSafety.translated(from: start, to: frame, anchor: press, point: point) ||
                DragSafety.edgeLimited(from: start, to: frame, anchor: press, point: point, visible: visible)
        }

        func probe(_ ms: Int, at point: CGPoint, frame: CGRect) {
            if shortcut.pending != nil, !shortcut.probeDue(at: clock + .milliseconds(ms)) { return }
            let captured = shortcut
            let candidate = retry
            let result = DragActivation.evaluate(
                verified: false, active: captured.pending == nil, latched: false, pending: captured.pending != nil,
                live: { true }, held: { true },
                moving: {
                    retry = nil // Consumed before the read.
                    return strict(frame, point) || anchor?.translated(to: frame, point: point) == true
                        || DragSafety.lagging(from: start, to: frame, anchor: press, point: point)
                        || DragSafety.edgeLagging(from: start, to: frame, anchor: press,
                                                  point: point, visible: visible)
                },
                focused: { focusCalls += 1; return true },
                retryBaseline: {
                    if let candidate, shortcut.allowsBaseline(from: captured, direct: captured.pending == nil,
                                                              stableKeys: true) {
                        anchor = candidate.baseline(frame: frame, before: point, after: point, held: true,
                                                    elapsed: Double(ms + 1) / 1000)
                    }
                })
            trace.append(result)
            if result == .show { _ = shortcut.promote() }
        }

        try #require(button.canRequest(at: seed))
        if shortcutFirst { shortcut.request(.preset(.halves)) }
        let moved = button.moved(event: seed, live: seed)
        try #require(moved)
        // Pending shortcut suppresses the immediate probe at the first monitor event.
        if shortcut.pending == nil {
            probe(45, at: seed, frame: start)
            shortcut.request(.preset(.halves))
            probe(50, at: seed, frame: start)
        }
        probe(60, at: seed, frame: start)
        let end = start.offsetBy(dx: 100, dy: 0)
        let point = CGPoint(x: 514, y: 670)
        probe(100, at: point, frame: end)
        try #require(trace.last == .show && shortcut.active == .preset(.halves) && focusCalls == 1)
        try #require(shortcut.pending == nil && button.canRelease(number: 42, time: 0.11, current: 5))
        try #require(DragSafety.completion(flags: [], latched: true, excluded: true) == .snap)
        var drag = ZoneDrag(originalFrame: start)
        drag.latch(try #require(shortcut.active))
        let placement = drag.drop(at: point, in: visible, modifierOnly: false)
        try #require(placement?.undoFrame == start)
        var previous: CGRect?
        let steps = (0...DragSafety.settleAttempts).map { attempt in
            DragRelease.check(
                attempt: attempt, expectedSize: start.size, previous: &previous, live: { true },
                frame: { end }, focused: { true }, proven: { frame, prior in
                    strict(frame, point) ||
                        anchor?.confirmed(to: frame, point: point, previous: prior, attempt: attempt) == true
                })
        }
        #expect(trace == (shortcutFirst ? [.wait, .show] : [.wait, .wait, .show]))
        #expect(steps == [.wait, .wait, .wait, .drop])
    }

    @Test func anotherRequestOrChangedKeysInvalidateTheProbe() {
        let direct = DragShortcut()
        var shortcut = direct
        shortcut.request(.preset(.halves))
        let first = shortcut
        #expect(first.allowsBaseline(from: first, direct: false, stableKeys: true))
        #expect(!first.allowsBaseline(from: first, direct: false, stableKeys: false))
        #expect(!direct.allowsBaseline(from: direct, direct: true, stableKeys: false))
        #expect(!first.allowsBaseline(from: direct, direct: true, stableKeys: true))
        shortcut.request(.preset(.halves))
        #expect(!shortcut.sameRequest(as: first))
        #expect(!shortcut.allowsBaseline(from: first, direct: false, stableKeys: true))
        let second = shortcut
        shortcut.request(.preset(.thirds))
        #expect(!shortcut.allowsBaseline(from: second, direct: false, stableKeys: true))
        let pending = shortcut
        _ = shortcut.promote()
        #expect(!shortcut.sameRequest(as: pending))
        #expect(!shortcut.allowsBaseline(from: shortcut, direct: true, stableKeys: true))
    }

    @Test(arguments: [false, true])
    func pendingOnlyRetriesTheAnchor(active: Bool) {
        var retries = 0
        let result = DragActivation.evaluate(
            verified: false, active: active, latched: false, pending: true,
            live: { true }, held: { true }, moving: { false },
            focused: { Issue.record("No focus check without motion"); return true },
            retryBaseline: { retries += 1 },
            hint: { Issue.record("No shortcut hint"); return true })
        #expect(result == .wait && retries == 1)
    }

    @Test func noActivationOnInterruptionOrUnverifiedShortcut() {
        var live = true
        var retried = false
        let decision = DragActivation.evaluate(
            verified: false, active: true, latched: false, pending: false,
            live: { live }, held: { true }, moving: { live = false; return false },
            focused: { true }, retryBaseline: { retried = true })
        #expect(decision == .cancel && !retried)
        #expect(DragSafety.completion(flags: [], latched: false, excluded: true) == .ignore)
        #expect(!DragSafety.canFinish(escape: true, leftDown: false, press: 5, current: 5))
        #expect(!DragSafety.canFinish(escape: false, leftDown: false, press: 5, current: 6))
    }
}
