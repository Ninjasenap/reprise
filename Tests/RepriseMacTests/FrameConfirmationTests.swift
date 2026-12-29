import CoreGraphics
import Foundation
@testable import RepriseMac
import Testing

private let target = CGRect(x: 100, y: 80, width: 1200, height: 800)
private let smaller = CGRect(x: 100, y: 80, width: 700, height: 500)
private let clamped = CGRect(x: 100, y: 280, width: 1200, height: 800)

private struct OwnerChanged: Error, Equatable {}

/// Replays scripted frames, repeating the last one, and records every side effect.
@MainActor
private final class Probe {
    private var frames: [CGRect]
    private let correctionError: (any Error)?
    private(set) var reads = 0
    private(set) var corrections = 0
    private(set) var pauses: [TimeInterval] = []

    init(_ frames: [CGRect], correctionError: (any Error)? = nil) {
        self.frames = frames
        self.correctionError = correctionError
    }

    func settle() throws -> CGRect {
        try FrameConfirmation.settle(
            target: target,
            read: { self.nextFrame() },
            reposition: {
                self.corrections += 1
                if let error = self.correctionError { throw error }
            },
            pause: { self.pauses.append($0) }
        )
    }

    private func nextFrame() -> CGRect {
        reads += 1
        return frames.count > 1 ? frames.removeFirst() : frames[0]
    }
}

@MainActor
struct FrameConfirmationTests {
    @Test func roundedReceiptExcludesLaterMovementOrReadFailure() throws {
        let confirmed = target.offsetBy(dx: 1, dy: 0)
        for subsequent in [target.offsetBy(dx: 50, dy: 0), CGRect.zero] {
            let probe = Probe([smaller, confirmed, subsequent])
            let receipt = try probe.settle()
            #expect(receipt == confirmed)
            #expect(receipt != target && receipt != subsequent)
            #expect(probe.reads == 2)
        }
    }

    @Test func firstMatchReturnsWithoutPausing() throws {
        let probe = Probe([target])
        #expect(try probe.settle() == target)
        #expect(probe.reads == 1)
        #expect(probe.pauses.isEmpty)
        #expect(probe.corrections == 0)
    }

    @Test func delayedSizeSettlesWithoutCorrection() throws {
        let probe = Probe([smaller, smaller, target])
        #expect(try probe.settle() == target)
        #expect(probe.reads == 3)
        #expect(probe.pauses.count == 2)
        #expect(probe.corrections == 0)
    }

    @Test func clampedPositionIsCorrectedOnce() throws {
        let probe = Probe([clamped, clamped, target])
        #expect(try probe.settle() == target)
        #expect(probe.reads == 3)
        #expect(probe.pauses.count == 1)
        #expect(probe.corrections == 1)
    }

    @Test func refusedCorrectionIsNeverRepeated() {
        let probe = Probe([clamped])
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        #expect(probe.corrections == 1)
        #expect(probe.pauses.reduce(0, +) < 0.311)
    }

    @Test func persistentSmallerSizeIsRefusedWithinBudget() {
        let probe = Probe([smaller])
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        #expect(probe.corrections == 0)
        #expect(!probe.pauses.isEmpty)
        #expect(probe.pauses.reduce(0, +) < 0.156)
    }

    @Test func invalidReadingFailsImmediately() {
        for (frames, pauses) in [([CGRect.zero], 0), ([smaller, CGRect.zero], 1)] {
            let probe = Probe(frames)
            #expect(throws: FrameConfirmation.Failure.invalidReading) { try probe.settle() }
            #expect(probe.pauses.count == pauses)
            #expect(probe.corrections == 0)
        }
    }

    @Test func ownerErrorAtCorrectionPropagates() {
        let probe = Probe([clamped, clamped, target], correctionError: OwnerChanged())
        #expect(throws: OwnerChanged()) { try probe.settle() }
        #expect(probe.corrections == 1)
        #expect(probe.reads == 2)
    }

    /// AppKit coordinates, with the top left corner of the target kept.
    private func stepped(_ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: target.minX, y: target.maxY - height, width: width, height: height)
    }

    @Test(arguments: [CGSize(width: 1197, height: 786), CGSize(width: 1200, height: 807), CGSize(width: 1176, height: 752)])
    func wholeRowsAndColumnsCountOnceAllTheTimeHasPassed(size: CGSize) throws {
        let frame = stepped(size.width, size.height)
        let probe = Probe([smaller, frame])
        #expect(try probe.settle() == frame)
        #expect(probe.pauses.count == 6)
        #expect(probe.corrections == 0)
    }

    @Test func aSlowAppIsNotTakenForATerminal() throws {
        // Within a step of the target until the app gets there.
        let probe = Probe(Array(repeating: stepped(1190, 790), count: 6) + [target])
        #expect(try probe.settle() == target)
    }

    @Test func aWindowStillChangingSizeIsNotConfirmed() {
        let probe = Probe((0..<7).map { stepped(1190 - CGFloat($0), 790) })
        #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
    }

    @Test func otherMismatchesAreStillRefused() {
        let refused = [
            stepped(1197, 786).offsetBy(dx: 3, dy: 0), stepped(1197, 786).offsetBy(dx: 0, dy: 3),
            // The bottom corner is right, but not the top one.
            CGRect(x: target.minX, y: target.minY, width: 1197, height: 786),
            stepped(1225, 800), stepped(1175, 800), stepped(1200, 849), stepped(1200, 751)
        ]
        for frame in refused {
            let probe = Probe([frame])
            #expect(throws: FrameConfirmation.Failure.unconfirmed) { try probe.settle() }
        }
    }
}
