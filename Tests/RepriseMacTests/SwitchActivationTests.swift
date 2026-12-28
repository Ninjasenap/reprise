import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
struct SwitchActivationTests {
    private struct Failure: Error {}
    private enum Step { case owner, input, sample, raise, activate }
    private let steps: [Step] = [
        .owner, .input, .sample, .owner, .input, .raise,
        .owner, .input, .sample, .owner, .input, .activate,
        .owner, .input
    ]

    /// A failed sample can return an unsuitable window or throw a read error.
    private func run(stop: Int? = nil, unsuitable: VisibilitySample? = nil) throws {
        var log: [Step] = []
        func passes(_ step: Step) -> Bool {
            log.append(step)
            return log.count - 1 != stop
        }
        func require(_ step: Step) throws {
            guard passes(step) else { throw Failure() }
        }
        defer { #expect(log == (stop.map { Array(steps[...$0]) } ?? steps)) }
        try SwitchActivation.perform(
            verify: { try require(.owner) },
            unchanged: { passes(.input) },
            sample: {
                if passes(.sample) {
                    return VisibilitySample(standard: true, fullScreen: false, minimized: false)
                }
                guard let unsuitable else { throw Failure() }
                return unsuitable
            },
            raise: { try require(.raise) },
            activate: { try require(.activate) }
        )
    }

    @Test func stopsAtFirstProblemIncludingAfterActivation() throws {
        try run()
        for index in steps.indices {
            #expect(throws: (any Error).self) { try run(stop: index) }
        }
    }

    @Test func eachEffectRequiresFreshVisibility() {
        for index in steps.indices where steps[index] == .sample {
            for sample in [
                VisibilitySample(standard: false, fullScreen: false, minimized: false),
                VisibilitySample(standard: true, fullScreen: true, minimized: false),
                VisibilitySample(standard: true, fullScreen: false, minimized: true)
            ] {
                #expect(throws: (any Error).self) { try run(stop: index, unsuitable: sample) }
            }
        }
    }

    @Test func requiresRetainedWindowIdentityInTheSecondSlot() {
        #expect(SwitchActivation.attributes == [kAXFrontmostAttribute, kAXFocusedWindowAttribute])
        let expected = NSObject()
        for window in [expected, NSObject()] {
            var calls = 0
            let slots: [CFTypeRef] = [kCFBooleanTrue!, window]
            let result = SwitchActivation.matches(status: .success, values: slots as CFArray) { raw in
                calls += 1
                let receivedSecondSlot = raw === window
                #expect(receivedSecondSlot)
                return raw === expected
            }
            let shouldMatch = window === expected
            #expect(result == shouldMatch)
            #expect(calls == 1)
        }
    }

    @Test func malformedBatchesNeverReachTheIdentityCheck() {
        func reject(_ values: CFArray?, status: AXError = .success) {
            let result = SwitchActivation.matches(status: status, values: values) { _ in
                Issue.record("Unexpected window lookup")
                return true
            }
            #expect(!result)
        }
        let yes: CFTypeRef = kCFBooleanTrue!
        let window = NSObject()
        let invalid: [[CFTypeRef]] = [
            [], [yes], [yes, window, yes], [window, yes], [kCFBooleanFalse!, window],
            [NSNumber(value: Int32(1)), window], [kCFNull!, window], [yes, kCFNull!]
        ]
        reject(nil)
        for slots in invalid { reject(slots as CFArray) }
        for status in [AXError.invalidUIElement, .cannotComplete, .notImplemented] {
            reject([yes, window] as CFArray, status: status)
        }
        // No callbacks. The non-null slot references the process-wide CFBoolean singleton.
        for missing in 0...1 {
            let raw = CFArrayCreateMutable(nil, 2, nil)!
            for i in 0...1 {
                CFArrayAppendValue(raw, i == missing ? nil : Unmanaged.passUnretained(yes).toOpaque())
            }
            reject(raw)
        }
    }
}
