import CoreGraphics
import Foundation
import Testing
@testable import RepriseMac

private let backoff: [TimeInterval] = [0.005, 0.010, 0.015, 0.025, 0.040, 0.060]
private let target = CGRect(x: 100, y: 80, width: 640, height: 480)
private let rounded = CGRect(x: 101, y: 79, width: 641, height: 479)
private let clamped = CGRect(x: 100, y: 25, width: 640, height: 480)
private let moving = CGRect(x: 40, y: 30, width: 500, height: 400)
private let malformed: [CGRect] = [
    CGRect(x: 100, y: 80, width: 0, height: 480),
    CGRect(x: 100, y: 80, width: 640, height: -480),
    CGRect(x: CGFloat.nan, y: 80, width: 640, height: 480),
    CGRect(x: 100, y: 80, width: CGFloat.infinity, height: 480),
    // At this origin even a positive width can round back to the origin or overflow.
    CGRect(x: CGFloat.greatestFiniteMagnitude, y: 80, width: 640, height: 480),
    CGRect(x: CGFloat.greatestFiniteMagnitude, y: 80,
           width: CGFloat.greatestFiniteMagnitude, height: 480),
]

private func missing(_ count: Int) -> [CGRect?] { Array(repeating: nil, count: count) }

private enum OwnerError: Error, Equatable { case read, reposition, scriptExhausted }

/// Replays scripted frames and records every interaction with the owner.
@MainActor
private final class PlacementProbe {
    private let script: [CGRect?]
    var failingRead: Int?
    var repositionFails = false
    private var reads = 0
    private var corrections: [Int] = [] // Read count at each correction.
    private var pauses: [TimeInterval] = []
    private var pausedAfter: [Int] = []

    init(_ script: [CGRect?]) { self.script = script }

    func settle(correcting: Bool = true) throws -> CGRect {
        let reposition: () throws -> Void = {
            self.corrections.append(self.reads)
            if self.repositionFails { throw OwnerError.reposition }
        }
        return try FrameConfirmation.settle(
            target: target,
            read: { try self.next() },
            reposition: correcting ? reposition : nil,
            pause: {
                self.pausedAfter.append(self.reads)
                self.pauses.append($0)
            }
        )
    }

    private func next() throws -> CGRect? {
        reads += 1
        if reads == failingRead { throw OwnerError.read }
        guard reads <= script.count else { throw OwnerError.scriptExhausted }
        return script[reads - 1]
    }

    func verify(reads: Int, corrections: [Int] = [], pauses: [TimeInterval],
                at location: SourceLocation = #_sourceLocation) {
        #expect(self.reads == reads, sourceLocation: location)
        #expect(self.corrections == corrections, sourceLocation: location)
        #expect(self.pauses == pauses, sourceLocation: location)
        // The first read and the first read after a correction must both be immediate.
        let delayed = (1..<reads).filter { !corrections.contains($0) }
        #expect(pausedAfter == delayed, sourceLocation: location)
    }
}

@MainActor
@Suite struct TransientPlacementTests {
    @Test(arguments: [[nil, moving, rounded, target], [moving, nil, rounded, target]] as [[CGRect?]])
    func firstMatchIsPreserved(script: [CGRect?]) throws {
        let probe = PlacementProbe(script)
        #expect(try probe.settle() == rounded)
        probe.verify(reads: 3, pauses: Array(backoff.prefix(2)))
    }

    @Test func finalAttemptCanMatch() throws {
        let probe = PlacementProbe(missing(6) + [target])
        #expect(try probe.settle() == target)
        probe.verify(reads: 7, pauses: backoff)
    }

    @Test func lateMatchIsNeverRead() {
        let probe = PlacementProbe(missing(7) + [target])
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        probe.verify(reads: 7, pauses: backoff)
    }

    @Test func missingReadingsNeverBridgeClampProof() {
        let probe = PlacementProbe([clamped, nil, clamped, nil, clamped, nil, clamped])
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        probe.verify(reads: 7, pauses: backoff)
    }

    @Test func freshPairAfterMissingTriggersCorrection() throws {
        let probe = PlacementProbe([clamped, nil, clamped, clamped, target])
        #expect(try probe.settle() == target)
        probe.verify(reads: 5, corrections: [4], pauses: Array(backoff.prefix(3)))
    }

    @Test func absentCorrectionKeepsPollingOnTheSameBudget() throws {
        let probe = PlacementProbe([nil, clamped, clamped, nil, clamped, target])
        #expect(try probe.settle(correcting: false) == target)
        probe.verify(reads: 6, pauses: Array(backoff.prefix(5)))
    }

    @Test func persistentClampIsCorrectedOnlyOnce() {
        let afterCorrection: [CGRect?] = [nil, clamped, clamped, nil, clamped, clamped, clamped]
        let probe = PlacementProbe([nil, clamped, clamped] + afterCorrection)
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        probe.verify(reads: 10, corrections: [3], pauses: Array(backoff.prefix(2)) + backoff)
    }

    @Test func lastPossibleCorrectionRestoresFullBudget() throws {
        let probe = PlacementProbe(missing(5) + [clamped, clamped] + missing(6) + [rounded, target])
        #expect(try probe.settle() == rounded)
        probe.verify(reads: 14, corrections: [7], pauses: backoff + backoff)
    }

    @Test func restoredBudgetStillTimesOut() {
        let probe = PlacementProbe(missing(5) + [clamped, clamped] + missing(7) + [target])
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        probe.verify(reads: 14, corrections: [7], pauses: backoff + backoff)
    }

    @Test(arguments: malformed)
    func malformedFrameAfterMissingAborts(frame: CGRect) {
        let probe = PlacementProbe([nil, frame, target])
        #expect(throws: FrameConfirmation.Failure.invalidReading) { try probe.settle() }
        probe.verify(reads: 2, pauses: [backoff[0]])
    }

    @Test func readErrorAfterMissingPropagates() {
        let probe = PlacementProbe([nil, target, target])
        probe.failingRead = 2
        #expect(throws: OwnerError.read) { try probe.settle() }
        probe.verify(reads: 2, pauses: [backoff[0]])
    }

    @Test func readErrorAfterCorrectionAndGapPropagates() {
        let probe = PlacementProbe([clamped, clamped, nil, target])
        probe.failingRead = 4
        #expect(throws: OwnerError.read) { try probe.settle() }
        probe.verify(reads: 4, corrections: [2], pauses: [backoff[0], backoff[0]])
    }

    @Test func repositionErrorAfterMissingPropagates() {
        let probe = PlacementProbe([nil, clamped, clamped, target])
        probe.repositionFails = true
        #expect(throws: OwnerError.reposition) { try probe.settle() }
        probe.verify(reads: 3, corrections: [3], pauses: Array(backoff.prefix(2)))
    }
}
