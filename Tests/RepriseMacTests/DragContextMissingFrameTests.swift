import Foundation
import Testing
@testable import RepriseMac

/// A verified window can briefly lack geometry just as a late modifier is pressed.
/// Uses production evidence and decisions with synthetic reads only.
@MainActor
@Suite struct DragContextMissingFrameTests {
    private enum Reading { case frame(CGVector), missing, failed }

    private struct Tick {
        let time: TimeInterval
        var shift = true
        let point: CGPoint
        let reading: Reading
    }

    private let start = CGRect(x: 100, y: 100, width: 800, height: 600)
    private let anchor = CGPoint(x: 400, y: 670)
    private let curve = CGPoint(x: 436, y: 654)
    private let moved = Reading.frame(CGVector(dx: 20, dy: 0))
    private var plain: Tick {
        Tick(time: 0, shift: false, point: CGPoint(x: 420, y: 670), reading: .missing)
    }

    /// Mirrors the evidence bookkeeping in `ShiftDrag.refreshPreview`.
    private func run(_ ticks: [Tick]) -> [DragActivation.Result] {
        var evidence = DragPreviewEvidence()
        return ticks.map { tick in
            var prior = evidence
            evidence = .init()
            let sample = DragPreviewPoint(point: tick.point, time: tick.time)
            var frame: CGRect?
            var missing = false
            switch tick.reading {
            case .frame(let move): frame = start.offsetBy(dx: move.dx, dy: move.dy)
            case .missing: missing = true
            case .failed: break
            }
            let result = DragActivation.evaluate(
                verified: false, active: tick.shift, latched: false, pending: false,
                live: { true }, held: { true },
                moving: {
                    guard let frame else { return false }
                    return DragSafety.translated(from: start, to: frame, anchor: anchor, point: tick.point)
                        || DragSafety.lagging(from: start, to: frame, anchor: anchor, point: tick.point)
                },
                focused: { true },
                hint: {
                    guard let frame else { return false }
                    return prior.supportsPreview(from: start, to: frame, anchor: anchor, probe: sample,
                                                 current: tick.point, now: tick.time + 0.001)
                })
            if result == .hide || frame != nil {
                evidence = .init(after: result, sample: sample, matched: prior.matched)
            } else if missing {
                evidence = prior.afterMissingFrame(result)
            }
            return result
        }
    }

    @Test func missingFirstReadKeepsTheLateModifierSample() {
        #expect(run([plain, Tick(time: 0.016, point: curve, reading: .missing),
                     Tick(time: 0.033, point: curve, reading: moved)]) == [.hide, .wait, .hint])
    }

    @Test func hintResumesAfterOneMissingRead() {
        #expect(run([plain, Tick(time: 0.016, point: curve, reading: moved),
                     Tick(time: 0.030, point: curve, reading: .missing),
                     Tick(time: 0.045, point: CGPoint(x: 444, y: 630),
                          reading: .frame(CGVector(dx: 28, dy: -8)))])
            == [.hide, .hint, .wait, .hint])
    }

    @Test func missingReadsNeverExtendTheDeadline() {
        #expect(run([plain, Tick(time: 0.016, point: curve, reading: .missing),
                     Tick(time: 0.033, point: curve, reading: .missing),
                     Tick(time: 0.060, point: curve, reading: moved)]) == [.hide, .wait, .wait, .wait])
    }

    @Test func failedReadStillDropsTheSample() {
        #expect(run([plain, Tick(time: 0.016, point: curve, reading: .failed),
                     Tick(time: 0.033, point: curve, reading: moved)]) == [.hide, .wait, .wait])
    }

    @Test func missingReadAloneCannotStartAHint() {
        #expect(run([plain, Tick(time: 0.016, point: curve, reading: .missing),
                     Tick(time: 0.033, point: curve, reading: .frame(.zero))]) == [.hide, .wait, .wait])
    }

    @Test(arguments: [DragActivation.Result.hide, .cancel, .hint, .show])
    func onlyWaitingKeepsEvidence(_ result: DragActivation.Result) {
        let sample = DragPreviewPoint(point: curve, time: 0)
        let kept = DragPreviewEvidence(after: .hint, sample: sample, matched: 0).afterMissingFrame(result)
        #expect(kept.prior == nil && kept.matched == nil && !kept.hinted)
    }
}
