import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
private final class PlacementStub: PlacementWindow {
    private struct WriteFailure: Error {}

    enum Step {
        case succeed
        /// Throws without changing the frame.
        case reject
        /// Applies only the target origin, then throws.
        case originOnly
        /// AX writes the top-left position before the size.
        case axPositionOnly
        /// Simulates an unrelated manual move during the write, then throws.
        case disturbed(CGRect)
    }

    let closed = false
    var current: CGRect
    /// Scripted outcomes, consumed one per write. Empty means success.
    var steps: [Step] = []
    private(set) var attempts: [CGRect] = []

    init(_ frame: CGRect) { current = frame }

    func frame() throws -> CGRect { current }

    func place(_ frame: CGRect, ifUnchanged expected: CGRect?) throws -> CGRect? {
        guard current == expected else { return nil }
        attempts.append(frame)
        switch steps.isEmpty ? .succeed : steps.removeFirst() {
        case .succeed:
            current = frame
            return current
        case .reject:
            break
        case .originOnly:
            current.origin = frame.origin
        case .axPositionOnly:
            current.origin = CGPoint(x: frame.minX, y: frame.maxY - current.height)
        case .disturbed(let manual):
            current = manual
        }
        throw WriteFailure()
    }
}

@MainActor
struct PlacementRollbackTests {
    // Every origin and size differs, so a partial restore cannot pass.
    private let aOld = CGRect(x: 10, y: 20, width: 300, height: 200)
    private let aNew = CGRect(x: 500, y: 40, width: 420, height: 310)
    private let bP = CGRect(x: 50, y: 60, width: 330, height: 220)
    private let bQ = CGRect(x: 610, y: 80, width: 440, height: 340)
    private let bNew = CGRect(x: 320, y: 360, width: 510, height: 260)
    private let cOld = CGRect(x: 200, y: 400, width: 350, height: 230)
    private let cNew = CGRect(x: 700, y: 420, width: 460, height: 280)
    private let manual = CGRect(x: 900, y: 510, width: 380, height: 290)

    private let history = PlacementHistory<PlacementStub>()
    private let a: PlacementStub
    private let b: PlacementStub
    private let c: PlacementStub

    init() {
        a = PlacementStub(aOld)
        b = PlacementStub(bP)
        c = PlacementStub(cOld)
    }

    private func apply(_ targets: [(PlacementStub, CGRect)]) throws {
        try history.apply(
            targets, allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
    }

    private func applyBatch() throws {
        try apply([(a, aNew), (b, bNew), (c, cNew)])
    }

    private func undo() throws {
        try history.undo(allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
    }

    private func seedPriorUndo() throws {
        try apply([(b, bQ)])
        #expect(b.current == bQ)
        #expect(b.attempts == [bQ])
        #expect(history.canUndo)
    }

    private func expectThirdUntouched() {
        #expect(c.current == cOld)
        #expect(c.attempts.isEmpty)
    }

    /// B rejects its write, then the rollback of A fails once.
    private func failBatchWithStrandedA() throws {
        try seedPriorUndo()
        a.steps = [.succeed, .reject]
        b.steps = [.reject]
        #expect(throws: Desktop.Problem.incomplete) { try applyBatch() }
        #expect(a.current == aNew)
        #expect(a.attempts == [aNew, aOld])
        #expect(b.current == bQ)
        #expect(b.attempts == [bQ, bNew])
        #expect(history.canUndo)
        expectThirdUntouched()
    }

    @Test func clickBetweenWindowsStopsFurtherWritesAndPreservesOnlyExplicitUndo() throws {
        var count: UInt32 = 17
        let input = PlacementInput(press: count, leftDown: false)
        #expect(throws: Desktop.Problem.incomplete) {
            try history.apply([(a, aNew), (b, bNew), (c, cNew)], allowed: { _ in true },
                              reachable: { _ in true },
                              canWrite: { input.uninterrupted(leftDown: false, current: count) },
                              verify: { window, _ in
                                  if window === b { count += 1 }
                              })
        }
        #expect(a.current == aNew)
        #expect(a.attempts == [aNew])
        #expect(b.attempts.isEmpty)
        expectThirdUntouched()
        #expect(history.canUndo)
        try undo()
        #expect(a.current == aOld)
        #expect(a.attempts == [aNew, aOld])
        #expect(!history.canUndo)
    }

    @Test func buttonAndCounterMustBothStayIdle() {
        for initial in [false, true] {
            for down in [false, true] {
                let input = PlacementInput(press: .max, leftDown: initial)
                #expect(input.uninterrupted(leftDown: down, current: .max) == (!initial && !down))
                #expect(!input.uninterrupted(leftDown: down, current: 0))
            }
        }
    }

    @Test func incompleteRollbackLeavesOnlyStrandedWindowRetryable() throws {
        try failBatchWithStrandedA()

        try undo()
        #expect(a.current == aOld)
        #expect(a.attempts == [aNew, aOld, aOld])
        #expect(b.current == bQ)
        #expect(b.attempts == [bQ, bNew])
        #expect(!history.canUndo)
        expectThirdUntouched()
    }

    @Test func manuallyMovedStrandedWindowIsSkippedForever() throws {
        try failBatchWithStrandedA()
        a.current = manual

        #expect(throws: Desktop.Problem.incomplete) { try undo() }
        #expect(a.current == manual)
        #expect(!history.canUndo)

        // Returning to the batch frame must not make A eligible again.
        a.current = aNew
        try undo()
        #expect(a.current == aNew)
        #expect(a.attempts == [aNew, aOld])
        #expect(b.current == bQ)
        #expect(b.attempts == [bQ, bNew])
        #expect(!history.canUndo)
        expectThirdUntouched()
    }

    @Test func completeRollbackPreservesPriorUndo() throws {
        try seedPriorUndo()
        b.steps = [.reject]

        #expect(throws: Desktop.Problem.unsupported) { try applyBatch() }
        #expect(a.current == aOld)
        #expect(a.attempts == [aNew, aOld])
        #expect(b.current == bQ)
        #expect(b.attempts == [bQ, bNew])
        #expect(history.canUndo)

        try undo()
        #expect(b.current == bP)
        #expect(b.attempts == [bQ, bNew, bP])
        #expect(a.attempts == [aNew, aOld])
        #expect(!history.canUndo)
        expectThirdUntouched()
    }

    private func expectPartialWriteRecovered(_ step: PlacementStub.Step) throws {
        try seedPriorUndo()
        b.steps = [step]

        #expect(throws: Desktop.Problem.unsupported) { try applyBatch() }
        #expect(a.current == aOld)
        #expect(a.attempts == [aNew, aOld])
        #expect(b.current == bQ)
        #expect(b.attempts == [bQ, bNew, bQ])
        #expect(history.canUndo)

        try undo()
        #expect(b.current == bP)
        #expect(b.attempts == [bQ, bNew, bQ, bP])
        #expect(!history.canUndo)
        expectThirdUntouched()
    }

    @Test func partialWriteIsRecoveredToPriorFrame() throws {
        try expectPartialWriteRecovered(.originOnly)
    }

    @Test func axPositionWriteBeforeFailedResizeIsRecovered() throws {
        try expectPartialWriteRecovered(.axPositionOnly)
    }

    private func expectUnrelatedMovePreserved(_ manual: CGRect) {
        b.steps = [.disturbed(manual)]

        #expect(throws: Desktop.Problem.incomplete) { try applyBatch() }
        #expect(a.current == aOld)
        #expect(a.attempts == [aNew, aOld])
        #expect(b.current == manual)
        #expect(b.attempts == [bNew])
        #expect(!history.canUndo)
        expectThirdUntouched()
    }

    @Test func unrelatedMutationDuringFailureIsNotOverwritten() {
        expectUnrelatedMovePreserved(manual)
    }

    @Test func onePointManualNudgeIsNotMistakenForPartialPlacement() {
        expectUnrelatedMovePreserved(bP.offsetBy(dx: 1, dy: 0))
    }

    @Test func laterWindowMovesBetweenPlanAndWrite() {
        let adjusted = bP.offsetBy(dx: 1, dy: 0)
        #expect(throws: Desktop.Problem.changed) {
            try history.apply([(a, aNew), (b, bNew), (c, cNew)],
                              allowed: { _ in true }, reachable: { _ in true }, canWrite: { true }) { window, _ in
                if window === b { b.current = adjusted }
            }
        }
        #expect(a.current == aOld)
        #expect(a.attempts == [aNew, aOld])
        #expect(b.attempts.isEmpty)
        #expect(b.current == adjusted)
        #expect(!history.canUndo)
        expectThirdUntouched()
    }

    @Test func duplicateTargetAndMultiWindowDragNeverStart() {
        #expect(throws: Desktop.Problem.changed) { try apply([(a, aNew), (a, aOld)]) }
        #expect(throws: Desktop.Problem.changed) {
            try history.apply([(a, aNew), (b, bNew)], dragStart: manual,
                              allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
        }
        #expect(a.attempts.isEmpty)
        #expect(b.attempts.isEmpty)
        #expect(!history.canUndo)
    }
}
