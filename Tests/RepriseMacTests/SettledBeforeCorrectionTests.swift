import Foundation
@testable import RepriseMac
import Testing

@MainActor
struct SettledBeforeCorrectionTests {
    private let original = CGRect(x: 100, y: 500, width: 400, height: 300)
    private let target = CGRect(x: 100, y: 300, width: 400, height: 500)

    @Test(arguments: [0, 1])
    func resizeCompletesDuringCorrectionPreflight(_ rounding: Int) throws {
        let receipt = target.offsetBy(dx: CGFloat(rounding), dy: 0)
        let proof = try #require(FrameConfirmation.ResizeCorrection(
            from: original, to: target, focused: { true }
        ))
        var current = proof.displaced
        var attempts = 0, writes = 0, rechecks = 0, reads = 0, focusChecks = 0
        var pauses: [TimeInterval] = []
        defer {
            #expect(attempts == 1)
            #expect(rechecks == 1)
            #expect(writes == 0)
            #expect(pauses == [0.005])
            #expect(reads == 3)
            #expect(focusChecks == 2)
        }
        let actual = try FrameConfirmation.settle(target: target, read: {
            reads += 1
            return current
        }, reposition: {
            attempts += 1
            // While the writability check was pending, the app finished the original resize.
            try proof.verify(writable: { current = receipt }, focused: { true }, read: {
                rechecks += 1
                return current
            })
            writes += 1
        }, resizeOnly: proof, focused: {
            focusChecks += 1
            #expect(reads == focusChecks + 1)
            return true
        }, pause: { pauses.append($0) })
        #expect(actual == receipt)
    }

    enum Fault: Error, CaseIterable {
        case unrelated, preflightFocus, beforeRead, afterRead, missing, malformed, drift, owner, input
    }

    @Test(arguments: Fault.allCases)
    func interruptedOrUnstableResizeNeverWritesOrRetries(_ fault: Fault) throws {
        let proof = try #require(FrameConfirmation.ResizeCorrection(
            from: original, to: target, focused: { true }
        ))
        var reads = 0, attempts = 0, preflightFocus = 0, focus = 0
        var pauses: [TimeInterval] = []
        do {
            _ = try FrameConfirmation.settle(target: target, read: {
                reads += 1
                if reads <= 2 { return proof.displaced }
                switch fault {
                case .owner, .input: throw fault
                case .missing: return nil
                case .malformed: return .zero
                case .drift: return target.offsetBy(dx: 1, dy: 0)
                default: return target
                }
            }, reposition: {
                attempts += 1
                try proof.verify(writable: {}, focused: {
                    preflightFocus += 1
                    return fault != .preflightFocus || preflightFocus != 2
                }, read: { fault == .unrelated ? self.target.offsetBy(dx: 3, dy: 0) : self.target })
                Issue.record("A changed frame must never authorize the origin write")
            }, resizeOnly: proof, focused: {
                focus += 1
                return fault != .beforeRead && (fault != .afterRead || focus != 2)
            }, pause: { pauses.append($0) })
            Issue.record("An unconfirmed receipt must not succeed")
        } catch {
            if fault == .owner || fault == .input {
                #expect(error as? Fault == fault)
            } else {
                #expect(error as? FrameConfirmation.Failure == .unconfirmed)
            }
        }
        #expect(attempts == 1)
        #expect(pauses == [0.005])
        #expect(reads == ([.unrelated, .preflightFocus, .beforeRead].contains(fault) ? 2 : 3))
    }
}
