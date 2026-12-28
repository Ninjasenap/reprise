import AppKit
import Testing
@testable import RepriseMac

/// Mirror the direct drag geometry and decisions without live input or AX requests.
@MainActor
struct ActivationReviewTests {
    @Test(arguments: [false, true])
    func aTurnAfterTheInitialFrameReadShouldStillOfferAPreview(movingDuringRead: Bool) throws {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let actualAtDown = CGRect(x: 100, y: 100, width: 800, height: 600)
        let press = CGPoint(x: 400, y: 670)
        var down = try #require(DragPress(clickCount: 1, input: 5, number: 42, timestamp: 0,
                                         now: 0.001, anchor: press))
        let active = DragSafety.matches(.shift)
        try #require(active)

        // Focus lookup and frame acquisition end 30 ms after the down event.
        // The frame has moved 12 pt down. Only the pre-read pointer sample differs.
        let start = actualAtDown.offsetBy(dx: 0, dy: -12)
        let after = CGPoint(x: 400, y: 658)
        let before = movingDuringRead ? CGPoint(x: 400, y: 664) : after
        var baseline = DragBaseline(press: press, start: start, before: before, after: after,
                                    held: true, elapsed: 0.030)
        var pending = DragBaseline.Retry(press: press, start: start, before: before, after: after,
                                         held: true, elapsed: 0.030)
        #expect((baseline == nil) == movingDuringRead)
        #expect((pending != nil) == movingDuringRead)
        try #require(DragSafety.nearFrame(start, point: press))
        let dragged = down.moved(event: after, live: after)
        try #require(dragged)
        var prior: DragPreviewPoint?
        var results: [DragActivation.Result] = []
        var focusCalls = 0
        var probes = 0

        // Straight rightward motion from here, same press, same focused handle.
        // Both pointer and frame advance 20 pt on each tick, without lag.
        for tick in 0...4 {
            let time = 0.031 + Double(tick) / 60
            let dx = CGFloat(tick) * 20
            let point = CGPoint(x: after.x + dx, y: after.y)
            let frame = start.offsetBy(dx: dx, dy: 0)
            let sample = DragPreviewPoint(point: point, time: time)
            try #require(down.matches(time: time, current: 5))
            // Oracle only. The real app never receives this pre-AX frame.
            try #require(DragSafety.translated(from: actualAtDown, to: frame, anchor: press, point: point))
            if tick > 0 {
                try #require(DragSafety.translated(from: start, to: frame, anchor: after, point: point))
            }
            let retry = pending
            let result = DragActivation.evaluate(
                verified: false, active: active, latched: false, pending: false,
                live: { true }, held: { true },
                moving: {
                    pending = nil
                    probes += 1
                    return DragSafety.translated(from: start, to: frame, anchor: press, point: point)
                        || DragSafety.edgeLimited(from: start, to: frame, anchor: press, point: point, visible: visible)
                        || baseline?.translated(to: frame, point: point) == true
                        || DragSafety.lagging(from: start, to: frame, anchor: press, point: point)
                        || DragSafety.edgeLagging(from: start, to: frame, anchor: press, point: point, visible: visible)
                },
                focused: { focusCalls += 1; return true },
                retryBaseline: {
                    if let retry {
                        baseline = retry.baseline(frame: frame, before: point, after: point,
                                                  held: true, elapsed: time + 0.001)
                    }
                },
                hint: {
                    [prior, sample].compactMap { $0 }.contains {
                        $0.supportsPreview(from: start, to: frame, anchor: press, current: point, now: time + 0.001)
                    }
                })
            results.append(result)
            if result != .wait { break }
            prior = sample
        }
        #expect(results == [.wait, .show])
        #expect(probes == 2 && focusCalls == 1)
        let point = CGPoint(x: after.x + 80, y: after.y)
        let end = start.offsetBy(dx: 80, dy: 0)
        func release(with proof: DragBaseline?) -> [DragSafety.SettleStep] {
            var previous: CGRect?
            return (0...DragSafety.settleAttempts).map { attempt in
                DragRelease.check(
                    attempt: attempt, expectedSize: start.size, previous: &previous,
                    live: { DragSafety.canFinish(escape: false, leftDown: false, press: down.input, current: 5) },
                    frame: { end }, focused: { true },
                    proven: { frame, prior in
                        DragSafety.translated(from: start, to: frame, anchor: press, point: point)
                            || DragSafety.edgeLimited(from: start, to: frame, anchor: press, point: point, visible: visible)
                            || proof?.confirmed(to: frame, point: point, previous: prior, attempt: attempt) == true
                    })
            }
        }
        #expect(release(with: nil) == [.wait, .wait, .wait, .abort])
        #expect(release(with: baseline) == [.wait, .wait, .wait, .drop])
    }

    @Test func onlyAnUnstableButOtherwiseEligibleReadCanSeedARetry() {
        let start = CGRect(x: 100, y: 100, width: 800, height: 600)
        let press = CGPoint(x: 400, y: 670)
        func eligible(before: CGFloat = 664, after: CGFloat = 658, held: Bool = true, elapsed: TimeInterval = 0.03) -> Bool {
            DragBaseline.Retry(press: press, start: start, before: CGPoint(x: 400, y: before),
                               after: CGPoint(x: 400, y: after), held: held, elapsed: elapsed) != nil
        }
        #expect(eligible())
        #expect(!eligible(before: 659))
        #expect(!eligible(before: 701))
        #expect(!eligible(before: .nan))
        #expect(!eligible(after: 667))
        #expect(!eligible(after: 605))
        #expect(!eligible(held: false))
        #expect(!eligible(elapsed: -0.01))
        #expect(!eligible(elapsed: FocusRecovery.duration.nextUp))
    }

    @Test func retryNeedsTheOriginalFrameAndStableSamplesWithinTheOriginalDeadline() throws {
        let start = CGRect(x: 100, y: 100, width: 800, height: 600)
        let seed = CGPoint(x: 400, y: 658)
        let retry = try #require(DragBaseline.Retry(press: CGPoint(x: 400, y: 670), start: start,
                                                    before: CGPoint(x: 400, y: 664), after: seed,
                                                    held: true, elapsed: 0.03))
        func accepts(frame: CGRect? = nil, before: CGFloat = 658, after: CGFloat = 658, held: Bool = true,
                     elapsed: TimeInterval = 0.032) -> Bool {
            retry.baseline(frame: frame ?? start, before: CGPoint(x: 400, y: before),
                           after: CGPoint(x: 400, y: after), held: held, elapsed: elapsed) != nil
        }
        #expect(accepts(elapsed: FocusRecovery.duration))
        #expect(accepts(before: 659))
        #expect(!accepts(frame: start.offsetBy(dx: 0.5, dy: 0)))
        #expect(!accepts(frame: start.insetBy(dx: 0, dy: 1)))
        #expect(!accepts(frame: CGRect(x: 100, y: 100, width: 801, height: 600)))
        #expect(!accepts(before: 657.2, after: 658.8))
        #expect(!accepts(before: 660, after: 660))
        #expect(!accepts(before: 659.1, after: 659))
        #expect(!accepts(before: 659, after: 659.1))
        #expect(!accepts(held: false))
        #expect(!accepts(elapsed: 0.029))
        #expect(!accepts(elapsed: FocusRecovery.duration.nextUp))
        #expect(!accepts(elapsed: .nan))
    }

    @Test func callbackOnlyRunsForALiveHeldProbeWithoutMotionOrAHint() {
        func retries(active: Bool = true, pending: Bool = false, latched: Bool = false, moved: Bool = false,
                     hint: Bool = false, liveAfter: Bool = true, heldAfter: Bool = true, focus: Bool = true) -> Int {
            var count = 0
            var read = false
            _ = DragActivation.evaluate(
                verified: false, active: active, latched: latched, pending: pending,
                live: { !read || liveAfter }, held: { !read || heldAfter },
                moving: { read = true; return moved }, focused: { focus },
                retryBaseline: { count += 1 }, hint: { hint })
            return count
        }
        #expect(retries() == 1)
        #expect(retries(active: false) == 0)
        #expect(retries(pending: true) == 1)
        #expect(retries(active: false, pending: true) == 1)
        #expect(retries(pending: true, liveAfter: false) == 0)
        #expect(retries(pending: true, heldAfter: false) == 0)
        #expect(retries(latched: true) == 0)
        #expect(retries(moved: true) == 0)
        #expect(retries(hint: true) == 0)
        #expect(retries(liveAfter: false) == 0)
        #expect(retries(heldAfter: false) == 0)
        #expect(retries(moved: true, focus: false) == 0)
    }
}
