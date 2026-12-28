import Foundation
@testable import RepriseMac
import Testing

@MainActor
struct ResizeCorrectionTests {
    private let original = CGRect(x: 100, y: 500, width: 400, height: 300)
    private let target = CGRect(x: 100, y: 300, width: 400, height: 500)
    private let displaced = CGRect(x: 100, y: 500, width: 400, height: 500)

    private typealias Correction = FrameConfirmation.ResizeCorrection

    @Test func onlyFocusedHeightChangesAtTheSameAXOriginQualify() throws {
        #expect(ManagedWindow.flipped(original, primaryTop: 1200).origin ==
                ManagedWindow.flipped(target, primaryTop: 1200).origin)
        let proof = try #require(Correction(from: original, to: target, focused: { true }))
        #expect(proof.displaced == displaced)
        #expect(Correction(from: original, to: target, focused: { false }) == nil)
        for other in [original, original.insetBy(dx: 10, dy: 0), .zero,
                      CGRect(x: 100, y: 500, width: 480, height: 300),
                      target.offsetBy(dx: 1, dy: 0), target.offsetBy(dx: 0, dy: 1)] {
            #expect(Correction(from: original, to: other, focused: {
                Issue.record("An unrelated change should not require a focus check")
                return true
            }) == nil)
        }
    }

    @Test func twoExactSamplesAndFreshCheckPermitOneOriginWrite() throws {
        let proof = try #require(Correction(from: original, to: target, focused: { true }))
        var trace: [String] = []
        var frame = displaced
        let actual = try FrameConfirmation.settle(target: target, read: {
            trace.append("sample")
            return frame
        }, reposition: {
            try proof.verify(writable: { trace.append("writable") }, focused: {
                trace.append("focus")
                return true
            }, read: {
                trace.append("fresh")
                return frame
            })
            trace.append("origin")
            frame = self.target
        }, resizeOnly: proof, pause: { _ in })
        #expect(actual == target)
        #expect(trace == ["sample", "sample", "writable", "focus", "fresh", "focus", "origin", "sample"])
    }

    @Test func anyOtherInitialSamplePermanentlyDisablesCorrectionButAllowsConfirmation() throws {
        let proof = try #require(Correction(from: original, to: target, focused: { true }))
        let other: [CGRect?] = [nil, original, displaced.offsetBy(dx: 1, dy: 0),
                                displaced.offsetBy(dx: 0, dy: 1), CGRect(x: 100, y: 500, width: 401, height: 500)]
        for fault in other {
            for prefix in [[fault], [displaced, fault]] {
                var samples = prefix + [displaced, displaced, target]
                let actual = try FrameConfirmation.settle(target: target, read: { samples.removeFirst() },
                    reposition: { Issue.record("Inconclusive movement triggered a write") },
                    resizeOnly: proof, pause: { _ in })
                #expect(actual == target)
                #expect(samples.isEmpty)
            }
        }
    }

    enum Interruption: Error, CaseIterable {
        case notWritable, lostFocus, missing, malformed, moved, ownerLost, lateFocus, writeFailed, ignored
    }

    @Test(arguments: Interruption.allCases)
    func refusalNeverRearmsTheCorrection(_ fault: Interruption) throws {
        let proof = try #require(Correction(from: original, to: target, focused: { true }))
        var attempts = 0, writes = 0, focusChecks = 0
        #expect(throws: (any Error).self) {
            try FrameConfirmation.settle(target: target, read: { displaced }, reposition: {
                attempts += 1
                try proof.verify(writable: {
                    if fault == .notWritable { throw fault }
                }, focused: {
                    focusChecks += 1
                    return fault != .lostFocus && !(fault == .lateFocus && focusChecks == 2)
                }, read: {
                    if fault == .ownerLost { throw fault }
                    if fault == .missing { return nil }
                    if fault == .malformed { return CGRect(x: 500, y: 500, width: -400, height: 500) }
                    if fault == .moved { return self.displaced.offsetBy(dx: 1, dy: 0) }
                    return self.displaced
                })
                writes += 1
                if fault == .writeFailed { throw fault }
            }, resizeOnly: proof, pause: { _ in })
        }
        #expect(attempts == 1)
        #expect(writes == (fault == .writeFailed || fault == .ignored ? 1 : 0))
    }
}
