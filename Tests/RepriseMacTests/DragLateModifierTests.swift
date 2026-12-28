import Foundation
import Testing
@testable import RepriseMac

/// Drives the production preview evidence through synthetic ticks, without live input or AX.
@MainActor
@Suite struct DragLateModifierTests {
    private struct Tick {
        let time: TimeInterval
        let shift: Bool
        let point: CGPoint
        let move: CGVector
    }

    private let start = CGRect(x: 100, y: 100, width: 800, height: 600)
    private let anchor = CGPoint(x: 400, y: 670)
    private let plain = Tick(time: 0, shift: false, point: CGPoint(x: 420, y: 670),
                             move: CGVector(dx: 20, dy: 0))
    private let late = Tick(time: 0.016, shift: true, point: CGPoint(x: 436, y: 654),
                            move: CGVector(dx: 20, dy: 0))

    private func run(_ ticks: [Tick]) -> (results: [DragActivation.Result], reads: Int, focusChecks: Int) {
        var evidence = DragPreviewEvidence()
        var results: [DragActivation.Result] = []
        var reads = 0
        var focusChecks = 0
        for tick in ticks {
            var prior = evidence
            let frame = start.offsetBy(dx: tick.move.dx, dy: tick.move.dy)
            let sample = DragPreviewPoint(point: tick.point, time: tick.time)
            let result = DragActivation.evaluate(
                verified: false, active: tick.shift, latched: false, pending: false,
                live: { true }, held: { true },
                moving: {
                    reads += 1
                    return DragSafety.translated(from: start, to: frame, anchor: anchor, point: tick.point)
                        || DragSafety.lagging(from: start, to: frame, anchor: anchor, point: tick.point)
                },
                focused: { focusChecks += 1; return true },
                hint: {
                    prior.supportsPreview(from: start, to: frame, anchor: anchor, probe: sample,
                                          current: tick.point, now: tick.time + 0.001)
                })
            evidence = DragPreviewEvidence(after: result, sample: sample, matched: prior.matched)
            results.append(result)
        }
        return (results, reads, focusChecks)
    }

    @Test func lateShiftOnACurvePreviewsAtOnceAndStaysVisible() {
        let between = Tick(time: 0.033, shift: true, point: CGPoint(x: 444, y: 630),
                           move: CGVector(dx: 28, dy: -8))
        let settled = Tick(time: 0.050, shift: true, point: CGPoint(x: 444, y: 630),
                           move: CGVector(dx: 44, dy: -40))
        let trace = run([plain, late, between, settled])
        #expect(trace.results == [.hide, .hint, .hint, .show])
        #expect(trace.reads == 3) // Plain dragging never reads the frame.
        #expect(trace.focusChecks == 3)
    }

    @Test func previewNeedsFreshEvidenceAndActualMotion() {
        let still = Tick(time: 0.016, shift: true, point: late.point, move: .zero)
        #expect(run([plain, still]).results == [.hide, .wait])
        let expired = Tick(time: 0.060, shift: true, point: late.point, move: late.move)
        #expect(run([plain, expired]).results == [.hide, .wait])
        let returned = Tick(time: 0.033, shift: true, point: late.point, move: .zero)
        #expect(run([plain, late, returned]).results == [.hide, .hint, .wait])
    }

    @Test func releasingShiftDropsTheVisibleHint() {
        let released = Tick(time: 0.033, shift: false, point: CGPoint(x: 444, y: 630),
                            move: CGVector(dx: 28, dy: -8))
        let again = Tick(time: 0.050, shift: true, point: CGPoint(x: 450, y: 600),
                         move: CGVector(dx: 28, dy: -8))
        #expect(run([plain, late, released, again]).results == [.hide, .hint, .hide, .wait])
    }

    @Test func laggingReadsCannotChainAHintPastTheLastStrictMatch() {
        let stale = [0.033, 0.048, 0.066, 0.082].map {
            Tick(time: $0, shift: true, point: CGPoint(x: 444, y: 630), move: CGVector(dx: 28, dy: -8))
        }
        #expect(run([plain, late] + stale).results == [.hide, .hint, .hint, .hint, .wait, .wait])
    }

    @Test func frameMovingAgainstThePointerDropsTheHint() {
        let opposite = Tick(time: 0.033, shift: true, point: CGPoint(x: 444, y: 630),
                            move: CGVector(dx: -10, dy: -8))
        #expect(run([plain, late, opposite]).results == [.hide, .hint, .wait])
    }

    @Test func visibleHintStillRequiresAFreshUnresizedTrailingFrame() {
        let probe = DragPreviewPoint(point: CGPoint(x: 444, y: 630), time: 0)
        let hinted = DragPreviewEvidence(after: .hint, sample: probe, matched: 0)
        let moved = start.offsetBy(dx: 28, dy: -8)
        func holds(_ frame: CGRect, x: CGFloat = 444, read: TimeInterval = 0, now: TimeInterval = 0.05,
                   evidence: DragPreviewEvidence? = nil) -> Bool {
            var evidence = evidence ?? hinted
            return evidence.supportsPreview(from: start, to: frame, anchor: anchor,
                                            probe: DragPreviewPoint(point: probe.point, time: read),
                                            current: CGPoint(x: x, y: 630), now: now)
        }
        #expect(holds(moved))
        #expect(!holds(moved, now: 0.05.nextUp))
        #expect(!holds(moved, read: 0.04, now: 0.05.nextUp)) // A fresh read cannot renew the match.
        #expect(!holds(moved, x: 500))
        #expect(!holds(CGRect(x: 128, y: 92, width: 801, height: 600)))
        #expect(holds(start.offsetBy(dx: 28, dy: 3)))
        #expect(!holds(start.offsetBy(dx: 28, dy: 4)))
        #expect(!holds(moved, evidence: DragPreviewEvidence()))
    }
}
