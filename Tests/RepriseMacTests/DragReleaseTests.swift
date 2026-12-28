import Foundation
import Testing
@testable import RepriseMac

@MainActor
@Suite struct DragReleaseTests {
    private let start = CGRect(x: 100, y: 100, width: 400, height: 300)
    private let moved = CGRect(x: 150, y: 140, width: 400, height: 300)

    private func step(
        _ frame: CGRect?, attempt: Int = 0, size: CGSize? = nil,
        live: () -> Bool = { true }, focused: Bool = true, proven: Bool = true
    ) -> DragSafety.SettleStep {
        var previous: CGRect?
        return DragRelease.check(
            attempt: attempt, expectedSize: size ?? start.size, previous: &previous,
            live: live, frame: { frame }, focused: { focused }, proven: { _, _ in proven })
    }

    /// Runs consecutive attempts until one of them stops waiting.
    private func run(
        _ frames: [CGRect?], proven: (CGRect, CGRect?, Int) -> Bool
    ) -> [DragSafety.SettleStep] {
        var previous: CGRect?
        var steps: [DragSafety.SettleStep] = []
        for (attempt, frame) in frames.enumerated() {
            let result = DragRelease.check(
                attempt: attempt, expectedSize: start.size, previous: &previous,
                live: { true }, frame: { frame }, focused: { true },
                proven: { proven($0, $1, attempt) })
            steps.append(result)
            if result != .wait { break }
        }
        return steps
    }

    @Test func missingFrameThenProvenFrameDrops() {
        let anchor = CGPoint(x: 200, y: 390)
        let release = CGPoint(x: 250, y: 430)
        let proof = { (frame: CGRect, _: CGRect?, _: Int) in
            DragSafety.translated(from: start, to: frame, anchor: anchor, point: release)
        }
        #expect(run([nil, moved], proven: proof) == [.wait, .drop])
        #expect(run([nil, nil, nil, moved], proven: proof) == [.wait, .wait, .wait, .drop])
        #expect(run([nil, start, start, start], proven: proof) == [.wait, .wait, .wait, .abort])
    }

    @Test func missingFinalFrameAborts() {
        #expect(run([nil, nil, nil, nil]) { _, _, _ in true } == [.wait, .wait, .wait, .abort])
        #expect(run([start, start, start, nil]) { _, _, _ in false } == [.wait, .wait, .wait, .abort])
    }

    @Test func hardFrameFailureIsNeverRetried() {
        struct InvalidResponse: Error {}
        var previous: CGRect? = moved
        let result = DragRelease.check(
            attempt: 0, expectedSize: start.size, previous: &previous, live: { true },
            frame: { throw InvalidResponse() },
            focused: { Issue.record("Unexpected focus check"); return true },
            proven: { _, _ in Issue.record("Unexpected proof"); return true })
        #expect(result == .abort)
    }

    @Test func unprovenFrameNeverDrops() {
        #expect(step(start, proven: false) == .wait)
        #expect(step(start, attempt: DragSafety.settleAttempts, proven: false) == .abort)
    }

    @Test func missingFrameBreaksSecondaryBaseline() throws {
        let anchor = CGPoint(x: 210, y: 110)
        let point = CGPoint(x: 260, y: 150)
        let baseline = try #require(DragBaseline(
            press: CGPoint(x: 200, y: 110), start: start,
            before: anchor, after: anchor, held: true, elapsed: 0))
        let proven = { (frame: CGRect, previous: CGRect?, attempt: Int) in
            baseline.confirmed(to: frame, point: point, previous: previous, attempt: attempt)
        }
        #expect(run([moved, moved, moved, moved], proven: proven) == [.wait, .wait, .wait, .drop])
        #expect(run([nil, moved, moved, moved], proven: proven) == [.wait, .wait, .wait, .drop])
        #expect(run([moved, moved, nil, moved], proven: proven) == [.wait, .wait, .wait, .abort])
    }

    @Test func deadlineAtAnyLiveCheckAborts() {
        for frame in [moved, nil] {
            for expiry in 1...3 {
                var calls = 0
                let result = step(frame, live: { calls += 1; return calls < expiry })
                #expect(result == .abort)
                #expect(calls == expiry)
            }
        }
    }

    @Test func aMissingFrameRequiresFocusAndNeverCallsProof() {
        var trace: [String] = []
        var previous: CGRect? = moved
        let result = DragRelease.check(
            attempt: 1, expectedSize: start.size, previous: &previous,
            live: { trace.append("live"); return true },
            frame: { trace.append("frame"); return nil },
            focused: { trace.append("focus"); return true },
            proven: { _, _ in Issue.record("Missing frame cannot prove movement"); return true })
        #expect(result == .wait)
        #expect(previous == nil)
        #expect(trace == ["live", "frame", "live", "focus", "live"])
    }

    @Test func newInputDuringReadAborts() {
        for frame in [moved, nil] {
            var input = 7
            var previous: CGRect?
            let result = DragRelease.check(
                attempt: 0, expectedSize: start.size, previous: &previous,
                live: { input == 7 }, frame: { input += 1; return frame },
                focused: { true }, proven: { _, _ in true })
            #expect(result == .abort)
        }
    }

    @Test func lostFocusAborts() {
        #expect(step(moved, focused: false) == .abort)
        #expect(step(nil, focused: false) == .abort)
    }

    @Test func malformedOrResizedFrameAborts() {
        let size = start.size
        let frames: [CGRect] = [
            .null, .infinite, .zero,
            CGRect(origin: CGPoint(x: CGFloat.nan, y: 0), size: size),
            CGRect(origin: CGPoint(x: 0, y: CGFloat.infinity), size: size),
            CGRect(origin: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0), size: size),
            CGRect(x: 500, y: 400, width: -400, height: -300),
            CGRect(x: 150, y: 140, width: 401, height: 300)
        ]
        for frame in frames { #expect(step(frame) == .abort) }

        let huge = CGFloat.greatestFiniteMagnitude
        let overflow = CGRect(x: huge, y: 0, width: huge, height: 300)
        #expect(step(overflow, size: overflow.size) == .abort)
    }

    @Test func invalidExpectedSizeAborts() {
        for value in [0, -400, CGFloat.nan, .infinity] {
            for size in [CGSize(width: value, height: 300), CGSize(width: 400, height: value)] {
                #expect(step(CGRect(origin: start.origin, size: size), size: size) == .abort)
                #expect(step(nil, size: size) == .abort)
            }
        }
    }

    @Test func attemptOutsideBudgetAborts() {
        for attempt in [Int.min, -1, DragSafety.settleAttempts + 1, Int.max] {
            #expect(step(moved, attempt: attempt) == .abort)
            #expect(step(nil, attempt: attempt) == .abort)
        }
    }
}
