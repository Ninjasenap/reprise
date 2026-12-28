import Foundation
import Testing
@testable import RepriseMac

@MainActor
@Suite struct DragReleaseTests {
    private let moved = CGRect(x: 150, y: 140, width: 400, height: 300)

    private func step(_ frame: CGRect?, attempt: Int = 1, previous: CGRect?,
                      live: () -> Bool = { true }, settled: Bool = true) -> DragSafety.SettleStep {
        var previous = previous
        return DragRelease.check(attempt: attempt, previous: &previous, live: live,
                                 frame: { frame }, settled: { _ in settled })
    }

    /// Runs consecutive attempts until one of them stops waiting.
    private func run(_ frames: [CGRect?], settled: (CGRect) -> Bool = { _ in true }) -> [DragSafety.SettleStep] {
        var previous: CGRect?
        var steps: [DragSafety.SettleStep] = []
        for (attempt, frame) in frames.enumerated() {
            let result = DragRelease.check(attempt: attempt, previous: &previous, live: { true },
                                           frame: { frame }, settled: settled)
            steps.append(result)
            if result != .wait { break }
        }
        return steps
    }

    @Test func onlyARestingWindowDrops() {
        let trailing = moved.offsetBy(dx: -8, dy: 0)
        #expect(run([moved, moved]) == [.wait, .drop])
        #expect(run([trailing, moved, moved]) == [.wait, .wait, .drop])
        #expect(run([trailing, moved, trailing, moved]) == [.wait, .wait, .wait, .abort])
    }

    @Test func aFrameThatDoesNotMatchTheDragNeverDrops() {
        #expect(run([moved, moved, moved, moved]) { _ in false } == [.wait, .wait, .wait, .abort])
    }

    @Test func aMissingOrMalformedFrameAborts() {
        #expect(step(nil, previous: moved) == .abort)
        let size = moved.size
        let frames: [CGRect] = [
            .null, .infinite, .zero,
            CGRect(origin: CGPoint(x: CGFloat.nan, y: 0), size: size),
            CGRect(origin: CGPoint(x: 0, y: CGFloat.infinity), size: size),
            CGRect(origin: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0), size: size),
            CGRect(x: 500, y: 400, width: -400, height: -300)
        ]
        for frame in frames { #expect(step(frame, previous: frame) == .abort) }
    }

    @Test func deadlineOrNewInputAtAnyCheckAborts() {
        for expiry in 1...3 {
            var calls = 0
            #expect(step(moved, previous: moved, live: { calls += 1; return calls < expiry }) == .abort)
            #expect(calls == expiry)
        }
    }

    @Test func attemptOutsideBudgetAborts() {
        for attempt in [Int.min, -1, DragSafety.settleAttempts + 1, Int.max] {
            #expect(step(moved, attempt: attempt, previous: moved) == .abort)
        }
    }
}
